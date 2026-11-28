# Changelog

User-visible changes for each release are listed here.

## Unreleased

- Simplify the menu bar interface: the right-click menu focuses on actions, the Settings window has a Plugins tab, and the left-click panel shows quota, copyable token totals, on-demand speed, and system metrics when available.

- Unify every name as GoodBar. The main executable, sensor executable, fan helper, icon file and Swift package are now `GoodBar`, `GoodBarSensors` and `GoodBarFanHelper`. The bundle ID is `io.github.yihuirui.goodbar` and the fan helper service ID is `io.github.yihuirui.goodbar.fan-helper`. Settings and logs live under `~/Library/Application Support/GoodBar` and `~/Library/Logs/GoodBar`, and the helper's system files under `/Library/.../GoodBar`. The layout preset schema is `goodbar-layout`; presets exported under `goodtouchbar-layout` still import. Existing installs migrate on their own: the first launch moves the old settings and log folders (files already present in the new folder are never overwritten) and copies the old preferences, including the menu bar item state, once. `scripts/install-autostart.sh` replaces an old login item and `scripts/uninstall-autostart.sh` removes either one. The Intel fan helper installer and uninstaller restore fans through, stop and remove an old `goodtouchbar` helper before or while they handle the new one; the old helper's logs under `/Library/Logs/GoodTouchBar` are left in place. macOS treats the new bundle ID as a new app, so permissions granted to the old build, such as notifications, may need to be granted again, and an old fan helper must be removed by installing or uninstalling the fan helper from the new build.
- Remove WorkBuddy monitoring and automatic retry: in most environments its background channel could not start, and it relied on an unauthenticated local debugging port. The `workbuddy.status` item, its Touch Bar button, the "WB状态" menu line, the "WB AI 重试" submenu (开始监控 / 更新会话 / 停止监控), the bundled Node.js scripts and the Node.js 22 requirement are gone. Existing configurations are migrated once (`workbuddyMonitorRemovalVersion` 1, backup `plugins.json.before-remove-workbuddy-monitor`): `workbuddy.status` is removed from every saved list; older exported presets that list it import without it. The status details panel drops the 活动状态 section (ChatGPT and WorkBuddy cards and the three monitor buttons), so AI 速度 now follows 今日 Token. The ChatGPT status item (`gpt.status`) and the WorkBuddy log source for AI speed are unchanged. If a monitor started by an older version is still running, stop it there before upgrading, or create `~/Library/Application Support/GoodTouchBar/WorkBuddyRetry/background-stop` to ask it to exit.
- AI speed is now on-demand instead of always-on. The 3-second scan of `~/.codex/sessions`, `~/.workbuddy-ai/projects` and `~/.workbuddy/projects` no longer starts at launch; it runs only while "AI 速度" (`agent.speed`) is ticked for the menu-bar summary, or for the Touch Bar while the Touch Bar is actually in use. The item is no longer part of the default layout but stays selectable under Settings → Display items. Existing configurations are migrated once (`agentSpeedVersion` 2): `agent.speed` is removed from the saved Touch Bar and menu-bar lists, and ticking it again afterwards is kept.
- The status details panel gains an "AI 速度" section between 活动状态 and 系统概览. Press "测速" to read the latest output speed of Codex and WorkBuddy once on a background queue (button shows "测速中…" meanwhile); each source with data shows its speed, otherwise the panel says "最近没有可测的 AI 输出记录", with a "测于 HH:mm:ss" stamp. Press again to re-measure; the last result is kept after the panel closes, and the Touch Bar speed button still refreshes manually.
- Add an opt-in "联网查询 Devin 额度" setting (off by default, confirmation dialog) for the Devin 7d item. When on, GoodBar reads the access token the Devin app stores locally and queries Devin's own `GetUserStatus` endpoint every 5 minutes for the live weekly quota instead of waiting for the Devin app to refresh its cache. The token is only sent to allow-listed https `windsurf.com` / `codeium.com` hosts (redirects refused), is never refreshed or logged, and any failure falls back to the local cache. See `docs/PRIVACY.md`.
- Add an optional "Devin 7d 额度" item (`devin.usage7d`) that shows the Devin weekly remaining quota and reset time, like the Codex 7d item. It reads the plan info cached by the Devin desktop app (read-only, no network or credentials), is off by default, and marks data stale after 12 hours or shows "待更新" once the cached weekly window has reset. Enable it under Settings → Display items for the Touch Bar and/or menu-bar summary.
- Menu-bar summary: the standalone Codex 7d value now shows only the remaining percentage (no "7d余" label) beside the Codex icon, and the Devin value shows the Devin icon followed by its percentage instead of the "Devin 7d余" text, which keeps the summary shorter. The Touch Bar items keep their text labels.

## 0.3.6 (build 9) — adaptive menu-bar width, quota split, Apple-grid icon

- Menu-bar summary width now adapts to the display: on narrow screens (below 1600 pt logical width) the summary switches to a compact layout, mid-size displays use a standard width, and wide displays keep the previous full layout. A new "菜单栏宽度" setting (设置 → 显示项目) lets you pin 紧凑 / 标准 / 完整 per machine, overriding the automatic choice; the change takes effect immediately.
- The combined quota item ("7 天额度") is split into two independent items: "5h 额度" (five-hour window, keeps the `gpt.usage` key) and a new "7d 额度" (`gpt.usage7d`). Each can be toggled for the Touch Bar and the menu-bar summary separately, and each shows only its own window. Existing configurations are migrated once: `gpt.usage7d` is inserted right after `gpt.usage` so the visible content stays the same until you untick one of them.
- The Dock icon now follows the Apple macOS icon grid: an 824×824 continuous-corner squircle centred on a 1024×1024 canvas with transparent margins, instead of the previous full-bleed rounded square, so it matches neighbouring icons in size and corner shape.
- The app is renamed to "GoodBar": the bundle folder, display name, installer zip and user-facing copy now say GoodBar. The bundle identifier (`io.github.yihuirui.goodtouchbar`) and internal type names are unchanged, so settings and the fan helper keep working across the rename.

## 0.3.5 (build 8) — Codex status icon and reset clock

- Restore the original full-color Codex status icon when quota is selected; keep the black thumbs-up Dock icon unchanged.
- Show the five-hour quota's absolute local reset time, with tomorrow/date labels across calendar days. Unknown and expired times remain explicit, and stale data stays marked.
- Preserve 12 pt white status text and at least three selected summary items; widen the measured ceiling modestly for the longer time label.
- Bundle verification checks the copied Codex PNG byte-for-byte against the original resource.

## 0.3.4 (build 7) — experimental preview

- Render the status summary as a full-color image inside the native status button so menu-bar vibrancy cannot recolor the fixed white 12 pt text.
- Preserve the compact two-window Codex quota, readable three-item layout, accessibility value, and native left/right status actions.
- Verify real `NSStatusBarButton` raster output across Aqua, Dark Aqua, Vibrant Light and Vibrant Dark appearances on gray backgrounds.

## 0.3.3 (build 6) — experimental preview

- Render status values in fixed white 12 pt text and allow a roomy item width so at least three selected values remain readable.
- Give the selected Codex quota a compact five-hour and weekly percentage summary; keep reset details, stale state, and unavailable state available.
- Preserve quota visibility when it appears later in the saved selection order, while retaining relative order for other selected items and bounding long custom values with ellipses.

## 0.3.2 (build 5) — experimental preview

- Restore the original black thumbs-up bundle and Dock icon, and make menu-only launches available from the Dock.
- Show checkbox-selected menu values beside the status icon in saved order, cap the item width, and keep an icon-only state when no menu values are selected.
- Keep left-click status details and right-click full-menu actions, with display settings reachable from the Dock-opened window and app menu.

## 0.3.1 (build 4) — experimental preview

- Refine the native status details hierarchy using Hallmark and Impeccable design guidance: quieter grouping, clearer quota and token information, and more distinct WorkBuddy actions.
- Preserve existing data sources, refresh cadence, action confirmations, and hardware capability checks.
- Keep design-tool downloads outside the published source and application packages; no new runtime dependency is required.

## 0.3.0 (build 3) — experimental preview

- Replace the primary status-item text menu with a native details popover: separate five-hour and weekly quota cards, today's token usage, AI state, and a compact system overview.
- Keep the complete action menu accessible with a right click and the details panel's More entry; group diagnostics separately from everyday actions.
- Use existing monitoring snapshots for presentation; opening the panel does not start WorkBuddy retry or install a fan helper.
- Retain menu-only and Touch Bar modes, Apple silicon read-only fan policy, and separate native packages.

## 0.2.0 (build 2) — experimental preview

Released as an [experimental preview](https://github.com/yihuirui/macos-goodbar/releases/tag/v0.2.0), with native Apple silicon support alongside Intel.

- Add Auto, On, and Off Touch Bar modes with model allowlist detection and conservative menu-only behavior for unsupported or unknown models.
- Add Apple silicon CPU, memory, thermal-zone, AI activity, and menu-only support; keep fan readings read-only and omit the fan helper from arm64 packages.
- Add separate Touch Bar and menu layouts in `goodtouchbar-layout` schema v2 while retaining schema v1 import compatibility.
- Prepare separate native `x86_64` and `arm64` packages and CI jobs.

Automated checks do not establish physical Touch Bar presentation, player response, Apple silicon sensor coverage, or fan-write validation. See [README.md](README.md) for current release boundaries.

## 0.1.0 (build 1) — release preparation

This source package is being prepared for its first public release. No release artifact has been published.

- Prepare AI and System layout presets with the `goodtouchbar-layout` schema v1.
- Add a native system-controls panel for output volume, mute, play/pause, and app switching.
- Keep AI quota, optional token usage and output-speed estimates, WorkBuddy status/retry, system metrics, and experimental Intel fan control in clearly separated feature areas.
- Begin preparing an Intel `x86_64` macOS 13+ build and public contribution/security documentation.

This entry describes the 0.1.0 release target; automated checks do not establish real Touch Bar, OS-compatibility, or fan-write validation. See [README.md](README.md) for current release boundaries.
