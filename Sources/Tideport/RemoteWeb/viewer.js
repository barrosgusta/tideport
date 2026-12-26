// SPDX-License-Identifier: GPL-2.0-or-later
"use strict";
const byId = id => document.getElementById(id);
const state = byId("state");
const form = document.querySelector("form");
const code = byId("code");
if (/^#[0-9]{8}$/.test(location.hash)) code.value = location.hash.slice(1);
if (location.hash) history.replaceState(null, "", "/");

function rate(speed) {
  let unit = 0;
  while (speed >= 1000 && unit < 4) { speed /= 1000; unit++; }
  return speed.toLocaleString(undefined, {maximumFractionDigits: 1}) + " " + ["B","KB","MB","GB","TB"][unit] + "/s";
}

function element(tag, value, style) {
  const node = document.createElement(tag);
  if (value) node.textContent = value;
  if (style) node.className = style;
  return node;
}

const dialog = byId("confirm");
let pending = null;
let version = 0;
let busy = false;

function closeDialog() {
  pending = null;
  if (dialog.open) dialog.close();
}
dialog.oncancel = closeDialog;
byId("cancel").onclick = closeDialog;
byId("apply").onclick = () => {
  const button = pending;
  closeDialog();
  if (button) sendAction(button);
};

function confirmAll(button, pause) {
  pending = button;
  byId("question").textContent = button.label + "?";
  const count = button.count + (button.count === 1 ? " transfer" : " transfers");
  byId("scope").textContent = pause
    ? "Pause " + count + " across the whole library, including eligible transfers outside this list."
    : "Resume " + count + " paused remotely. Transfers stopped on the Mac stay stopped.";
  byId("apply").textContent = button.label;
  dialog.showModal();
}

function transfer(row) {
  const item = element("article");
  item.dataset.status = row.status;
  const heading = element("div", "", "line");
  heading.append(element("strong", row.name), element("b", row.progress + "%"));
  const bar = element("progress");
  bar.max = 100;
  bar.value = row.progress;
  bar.setAttribute("aria-label", row.name);
  const info = element("div", "", "line info");
  info.append(element("span", row.status));
  const details = [];
  if (row.down) details.push("↓ " + rate(row.down));
  if (row.up) details.push("↑ " + rate(row.up));
  if (row.eta) details.push(row.eta + " left");
  if (details.length) info.append(element("span", details.join(" · ")));
  if (row.reason) info.append(element("span", row.reason));
  const detailsView = element("div", "", "details");
  detailsView.append(heading, bar, info);
  item.append(detailsView);
  if (row.button) {
    const button = element("button", row.button.label, "action");
    button.dataset.token = row.button.token;
    button.setAttribute("aria-label", row.button.label + " " + row.name);
    button.onclick = () => sendAction(row.button);
    item.append(button);
  }
  return item;
}

function render(data) {
  byId("waiting").hidden = true;
  byId("dashboard").hidden = false;
  state.textContent = "Connected";
  state.className = "live";
  byId("down").textContent = rate(data.down);
  byId("up").textContent = rate(data.up);
  byId("role").textContent = data.controller ? "Controller" : "Viewer";
  byId("controls").hidden = !data.controller;
  if (pending && ![data.pauseAll, data.resumeAll].some(button => button?.token === pending.token)) {
    closeDialog();
    byId("feedback").textContent = "Transfers changed. Review the list and try again.";
  }
  for (const id of ["pauseAll", "resumeAll"]) {
    const button = data[id];
    byId(id).disabled = !button;
    byId(id).onclick = button ? () => confirmAll(button, id === "pauseAll") : null;
  }
  const speed = byId("speed");
  speed.setAttribute("aria-checked", String(data.limited));
  speed.disabled = !data.limits;
  speed.onclick = data.limits ? () => sendAction(data.limits) : null;
  const note = [data.network, data.controller && data.speedScheduled && "Speed limits follow the Mac schedule",
    !data.controller && data.limited && "Alternative speed limits"].filter(Boolean).join(" · ");
  byId("note").hidden = !note;
  byId("note").textContent = note;
  const count = data.total > data.rows.length ? "First " + data.rows.length + " of " + data.total : data.total + " total";
  byId("count").textContent = data.active + " active · " + count;
  const rows = data.rows.map(transfer);
  if (!rows.length) rows.push(element("p", "No transfers on this Mac."));
  const focus = document.activeElement?.dataset.token;
  byId("rows").replaceChildren(...rows);
  if (focus) {
    Array.from(byId("rows").querySelectorAll("button")).find(b => b.dataset.token === focus)?.focus({preventScroll:true});
  }
  byId("updated").textContent = "Updated " + new Date().toLocaleTimeString();
}

// Keys live only in this tab's memory. Ignore replies that race disconnect or a different pairing.
let key = "";
let timer;
function clearDashboard() {
  closeDialog();
  byId("controls").hidden = true;
  byId("dashboard").hidden = true;
  byId("rows").replaceChildren();
  for (const id of ["down","up","count","note","updated"]) byId(id).textContent = "";
  state.className = "";
}
function reset(message) {
  clearTimeout(timer);
  version++;
  busy = false;
  byId("feedback").textContent = "";
  key = "";
  clearDashboard();
  state.textContent = "Remote viewer";
  byId("notice").textContent = message;
  byId("match").textContent = "";
  byId("waiting").hidden = byId("leave").hidden = true;
  byId("pair").hidden = false;
  code.value = "";
}

function post(path, headers) {
  return fetch(path, {method: "POST", headers, credentials: "omit", redirect: "error",
    mode: "same-origin", cache: "no-store", signal: AbortSignal.timeout(6000)});
}

async function poll(session, current = version) {
  try {
    const result = await post("/status", {Authorization: "Bearer " + session});
    if (key !== session || current !== version) return;
    if (result.status === 403) return reset("Access ended. Request a new code on your Mac.");
    if (result.status === 202) {
      state.textContent = "Waiting for approval";
    } else {
      if (result.status !== 200) throw new Error();
      const data = await result.json();
      if (key !== session || current !== version) return;
      render(data);
    }
  } catch {
    if (key !== session || current !== version) return;
    clearDashboard();
    state.textContent = "Disconnected · Retrying…";
  }
  timer = setTimeout(() => poll(session), document.hidden ? 10000 : 2000);
}

async function sendAction(button) {
  if (!key || busy || !button) return;
  busy = true;
  const current = ++version;
  clearTimeout(timer);
  const feedback = byId("feedback");
  feedback.textContent = "Waiting for the Mac…";
  for (const control of byId("dashboard").querySelectorAll("button")) control.disabled = true;
  try {
    const result = await post("/control", {Authorization: "Bearer " + key, "X-Tideport-Action": button.token});
    const message = result.ok ? (await result.json()).message :
      result.status === 403 ? "Control access ended." : "Controls changed. Review the list and try again.";
    if (current === version) feedback.textContent = message;
  } catch {
    if (current === version) feedback.textContent = "Change unconfirmed. Check the current state before retrying.";
  } finally {
    if (current === version) {
      busy = false;
      poll(key, current);
    }
  }
}

form.onsubmit = async event => {
  event.preventDefault();
  const button = form.querySelector("button");
  button.disabled = true;
  byId("notice").textContent = "";
  try {
    const result = await post("/pair", {"X-Pair-Code": code.value, "X-Browser": byId("label").value});
    if (result.status === 403) return reset("Invalid or expired code. Check the code on your Mac.");
    if (result.status !== 200) throw new Error();
    const response = await result.json();
    code.value = "";
    key = response.key;
    byId("pair").hidden = true;
    byId("match").textContent = response.match;
    byId("waiting").hidden = byId("leave").hidden = false;
    poll(key);
  } catch {
    reset("Can’t reach Tideport. Check your connection and try again.");
  } finally {
    button.disabled = false;
  }
};

byId("leave").onclick = async () => {
  const session = key;
  reset("Disconnected.");
  try {
    const reply = await post("/leave", {Authorization: "Bearer " + session});
    if (reply.status !== 204 && reply.status !== 403) throw new Error();
  } catch {
    if (!key) byId("notice").textContent = "Tab disconnected. Revoke this browser on your Mac.";
  }
};
window.addEventListener("pagehide", () => reset(""));
