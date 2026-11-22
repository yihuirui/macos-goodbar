# Privacy and data handling

## Network behavior

GoodBar has no project-owned telemetry service enabled by default and does not send data to a GoodBar server. The app is not fully offline: the AI clients whose local records it reads run separately and may contact their own services, and the optional OpenToken command-line tool has its own behavior and configuration. This project does not control or audit those clients' network traffic.

## Local information the app reads

Features that read local activity are opt-in or can be disabled in the app. To display status, GoodBar may inspect:

- recent Codex rollout JSONL files under `~/.codex/sessions` for quota windows and agent-speed information;
- if the optional "Devin 7d" item is enabled, the Devin desktop app's `~/Library/Application Support/Devin/User/globalStorage/state.vscdb`, opened read-only to read only the cached plan-info entry (`windsurf.reactSettings.cachedPlanInfoData:*`) for the weekly remaining percentage and reset time. By default GoodBar does not read the credential entries of that database and makes no network request for this item, so the value is only as fresh as the Devin app's own cache. Only if you turn on the separate, off-by-default "联网查询 Devin 额度" option (Settings → Display items, with a confirmation dialog) GoodBar additionally reads the access token and server URL from the `windsurfAuthStatus` entry of that database and, every 5 minutes, sends it in a `GetUserStatus` request to Devin's own https server (`windsurf.com` / `codeium.com` hosts only, redirects refused) to read the live weekly quota. The token is not refreshed, logged, stored elsewhere or sent to any other address; if the request fails GoodBar falls back to the local cache. Turning the option off stops all requests;
- WorkBuddy session logs under `~/.workbuddy-ai/projects` and `~/.workbuddy/projects`, read only for agent-speed estimates (output-token counts, model names, and timestamps);
- an OpenToken CLI result or its local cache for token totals, if OpenToken is installed.

Parsing session JSONL means the app reads local conversation/event records, not only a separate quota database. Its display purpose is to derive aggregate activity and quota information; this does not make those files non-sensitive. Do not share session files or logs publicly. Quota information can lag behind the service because the local rollout record may not be updated immediately.

## Local state and logs

Application settings and presets use `~/Library/Application Support/GoodTouchBar`. Local diagnostic logs may be written under `~/Library/Logs/GoodTouchBar` and by the optional system helper. Logs are intended for local troubleshooting and are not uploaded by GoodBar, but they may contain timestamps, event/error codes, process information, and paths. Inspect and redact them before sharing.

Fan control is a separate optional feature. The privileged helper is available only when the app confirms native Intel execution; it is not included or installed by the Apple silicon package. Its helper stores a restricted client policy and recovery state for its own operation. See [installation and removal](INSTALLATION.md); uninstall only through the app so the helper can attempt to restore automatic fan control.

## Permissions and private APIs

Global Touch Bar presentation and AppleSMC sensor access rely on private macOS interfaces. Behavior can change without notice. The fan helper requires administrator authorization only when you choose to install/update it. Do not grant unrelated permissions to make an unsupported machine work.

Sending play/pause requires macOS Accessibility permission to post a system-defined media event. GoodBar requests this permission only when you click the play/pause control. If permission is denied, it does not post the event and offers an Accessibility settings link in the controls panel. A successful event submission does not guarantee that a particular media player responds; playback has not been validated on a physical target Mac.

## Privacy choices

- Disable optional usage or speed items in the app if you do not want it to inspect local session records.
- Do not install the privileged fan helper unless you intend to test fan control.
- Review diagnostic material before attaching it to a public issue.
