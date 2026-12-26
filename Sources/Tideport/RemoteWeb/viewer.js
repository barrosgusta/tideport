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
  item.append(heading, bar, info);
  return item;
}

function render(data) {
  byId("waiting").hidden = true;
  byId("dashboard").hidden = false;
  state.textContent = "Connected";
  state.className = "live";
  byId("down").textContent = rate(data.down);
  byId("up").textContent = rate(data.up);
  const note = [data.network, data.limited && "Alternative speed limits"].filter(Boolean).join(" · ");
  byId("note").hidden = !note;
  byId("note").textContent = note;
  const count = data.total > data.rows.length ? "First " + data.rows.length + " of " + data.total : data.total + " total";
  byId("count").textContent = data.active + " active · " + count;
  const rows = data.rows.map(transfer);
  if (!rows.length) rows.push(element("p", "No transfers on this Mac."));
  byId("rows").replaceChildren(...rows);
  byId("updated").textContent = "Updated " + new Date().toLocaleTimeString();
}

// Keys live only in this tab's memory. Ignore replies that race disconnect or a different pairing.
let key = "";
let timer;
function clearDashboard() {
  byId("dashboard").hidden = true;
  byId("rows").replaceChildren();
  for (const id of ["down","up","count","note","updated"]) byId(id).textContent = "";
  state.className = "";
}
function reset(message) {
  clearTimeout(timer);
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

async function poll(session) {
  try {
    const result = await post("/status", {Authorization: "Bearer " + session});
    if (key !== session) return;
    if (result.status === 403) return reset("Access ended. Request a new code on your Mac.");
    if (result.status === 202) {
      state.textContent = "Waiting for approval";
    } else {
      if (result.status !== 200) throw new Error();
      const data = await result.json();
      if (key !== session) return;
      render(data);
    }
  } catch {
    if (key !== session) return;
    clearDashboard();
    state.textContent = "Disconnected · Retrying…";
  }
  timer = setTimeout(() => poll(session), document.hidden ? 10000 : 2000);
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
