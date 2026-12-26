# Remote access

Watch downloads from a browser while the Mac is awake and Tideport is running. Remote access is off on every launch. **Settings → Remote** takes effect immediately. To close the Transfers window and keep serving, turn on **Settings → macOS → Continue transfers in the menu bar** first.

## Try on the same Mac

1. Leave **Private HTTPS address** blank and turn on **Enable remote access**.
2. Open the link in Settings. Choose **Pair Browser** on the Mac and enter the eight-digit code and a short browser name on the page.
3. Choose **Request access**. Compare the four digits in the browser with the number in Settings. Choose the access level and approve on the Mac only if both match and you initiated the request. A browser chooses its own name.
4. To check privacy, turn **Show transfer names to all browsers** on and off. Names are hidden initially. Anyone with a view of a paired screen can read titles while sharing is enabled.

## Roles and controls

**Viewer** is the default for a new pairing. Viewers can see the dashboard. Only the Mac can grant **Controller** access, either at approval or later under **Settings → Remote → Browsers**. Each browser tab has its own role. Use distinct browser names so you can recognize them later. The names are supplied by the browser.

| Controller action | What the Mac does |
| --- | --- |
| Pause or Resume | Changes one eligible transfer. **Resume on Mac** indicates a local stop that remote controls cannot undo. |
| Pause All or Resume All | Asks you to confirm a count across the entire library, including transfers beyond the first 100 rows. Only transfers in the confirmed group are considered. Transfers that became ineligible are skipped. |
| Alternative speed limits | Switches between the two presets configured on the Mac. An enabled speed schedule takes priority. |

Any approved Controller can resume a remote pause from this Tideport run. Stopping a transfer on the Mac cancels that permission. After quitting or restarting the engine, remote pauses remain stopped and require a local start. Disconnecting a browser does not reverse completed actions.

If the network interface is unavailable or awaiting confirmation, use the Mac to resolve the hold. Drive, disk space, battery and download schedule safeguards still apply. The Mac checks permissions and current transfer state before making changes. An expired or already used control requires a fresh dashboard update. If the connection drops during a command, check the result after reconnecting. The page never retries a command automatically.

To remove control access, change the role to **Viewer** or choose **Revoke**. Revocation cannot undo an action already applied. **Remote activity** in Settings shows the last 50 submitted actions accepted for processing, including blocked results. Each entry records the browser label, time, action and outcome. The history is kept in memory on the Mac until you clear it or quit. It excludes torrent titles and identifiers.

## Connect another computer

For an existing, trusted SSH connection to the Mac, leave the address blank. On the other computer, substitute your Mac account and host in this command.

```sh
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:8789:127.0.0.1:8789 user@your-mac
```

Open `http://127.0.0.1:8789` on that computer and pair as above. Keep the SSH session open. Disconnect the viewer, then stop the tunnel with Control-C. Opening the loopback address on a different device without a tunnel goes to that device.

## Connect a phone over private HTTPS

Use a dedicated, trusted HTTPS origin reachable only by your devices. Tideport listens only on `127.0.0.1:8789` and never configures a proxy, VPN, router or firewall. The proxy on your Mac handles TLS and can see the pairing and session headers. Use a valid certificate, keep header and response logging off, and restrict access to trusted devices. Never use a public tunnel, public port forwarding or Tailscale Funnel.

1. Point your private HTTPS reverse proxy at `http://127.0.0.1:8789`. Forward the root and all paths to this backend using HTTP/1.1. Preserve the original Host, Origin, Authorization, pairing and Tideport action headers. Disable caching. For an existing private tailnet, [Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) is one option. Check existing routes and permissions before using `tailscale serve http://127.0.0.1:8789` on a dedicated, unused origin.
2. With remote access off, enter the proxy’s exact HTTPS origin in **Private HTTPS address**, for example `https://mac.example.test`. Omit paths, credentials, query and fragment. Turn on remote access. Only this origin is accepted while configured.
3. Choose **Pair Browser** and scan the QR code with the phone, or open the private URL and enter the code manually. The QR carries a short-lived code in the URL fragment. Keep it private. Check the address before requesting access and match the four digits on the Mac.
4. When finished, turn off remote access and stop the proxy route you started. For a foreground Serve session use Control-C. Turning off Tideport cannot remove a separate proxy.

## Access and limits

- Each code lasts two minutes, allows five failed guesses and is consumed by the first valid request. The Mac has 90 seconds to approve it. Deny unexpected requests and generate a new code.
- Sessions live in tab memory. Up to eight tabs can pair. Reloading requires a new code. In Settings, **Revoke** ends one session and **Revoke All** also cancels outstanding requests. Turning off remote access, disconnecting the engine or quitting Tideport invalidates all access.
- Use **Disconnect** before closing the tab. An abandoned session expires after 15 minutes without a request. All sessions expire after 12 hours. A disconnected tab retries while open. After revocation the next request fails and clears the dashboard. Data already displayed or copied cannot be recalled.
- The page polls about every two seconds in front and every ten seconds in the background. It uses Tideport’s existing library updates. The Mac may update less often in the background. A disconnected screen clears the rows. An idle library stays connected.
- The first 100 transfers are shown with active ones first. Totals cover the whole library. The viewer shows speeds, percentage, estimated time when available and pause reasons. It excludes paths, magnets, hashes, trackers, peers, tags and raw errors.
- Neither role can import torrents, move or delete files, change network settings or edit speed presets. The viewer is independent of the peer network interface. It can show a network hold while peer traffic is paused. Use the Mac to resolve that hold.

If pairing fails, confirm that the Mac is awake, the listener started and the proxy preserves the exact origin. Recheck any custom HTTPS port. A busy local port stops setup. Tideport never falls back to another interface. For support, share only synthetic examples and redact addresses, codes, keys and titles.
