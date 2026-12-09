# OpenCode Workspace Implementation Plan

> **For agentic workers:** implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Spec: `docs/superpowers/specs/2026-12-08-opencode-workspace-design.md`. Branch: `work/opencode-workspace`; never implement on `main`.

**Goal:** Replace the SUPER desktop with OpenCode on the fourth watch screen, renamed to `opencode` end to end, with OpenCode task notifications replacing the Super source.

**Architecture:** Keep the proven transport and navigation model. The watch keeps its dedicated directional page; the Companion launches or activates OpenCode and sends fixed shortcuts only to the validated foreground process. OpenCode Desktop 2.4.5 already ships the needed commands with default keybinds, so navigation needs no OpenCode plugin. Notifications come from a Python collector that subscribes to the OpenCode background service event stream and writes to the existing private bridge.

**Tech Stack:** Existing pinned Arduino-ESP32 / M5Unified toolchain, C++17 host tests, Ruby production-function harnesses, Swift Companion with standalone regressions, Python 3 notification adapters, OpenCode Desktop 2.4.5 (`ai.opencode.desktop`).

## Global Constraints

- Follow `AGENTS.md`: exact-port confirmation before any flash, app-only write, separate validation layers, no success claims from builds alone.
- 固件与 Companion 必须一起更新：协议令牌 `"super"` → `"opencode"`，两边都不再接受旧令牌。
- 只读取会话标题用于通知；不读取消息内容。`~/.local/state/opencode/service.json` 的密码只在本机内存中使用，不写日志、不进仓库。
- 按键只发给经 bundle 校验的前台 OpenCode 进程，不做全局注入。
- 事件流按契约为易失性：断线期间不补造事件，不把空闲当作完成。
- 历史 spec/plan 不改写；只更新描述现状的文档。
- 以 OpenCode Desktop 2.4.5 的命令 ID 和默认键位为准，并在文档中注明。

## File map

| Area | Files |
| --- | --- |
| Firmware protocol | `include/WorkspaceMode.h`, `include/WorkspaceNavigation.h`, `src/main.cpp` |
| Firmware UI | `include/SuperWorkspaceUi.h` → `include/DirectionalWorkspaceUi.h`, `include/RobotHomeUi.h`, `simulator/preview_main.cpp` |
| Firmware notifications | `include/TaskNotification.h`, `include/TaskNotificationUi.h` |
| Companion profile/navigation | `WorkspaceAppProfile.swift`, `HIDShortcutDecoder.swift`, `WorkspaceModeHIDWriter.swift`, `WorkspaceModeCoordinator.swift`, `WorkspaceKeySequence.swift`, `NavigationDiagnostics.swift`, `WorkspaceCycleController.swift`, `main.swift` |
| Companion files to rename | `SuperEngineeringKeyEmitter.swift` → `WorkspaceKeyEmitter.swift`, `SuperEngineeringCommandRouter.swift` → `WorkspaceCommandRouter.swift`, `SuperEngineeringToggler.swift` → named after its main type |
| Companion tests | `companion/StandaloneTests/*`, `companion/Tests/CodexWatchCompanionTests/*` |
| Notifications | `notifications/adapters/runtime.py`, `notifications/adapters/capabilities.json`, `notifications/adapters/super_collector.py` (delete), `notifications/adapters/opencode_collector.py` (new), `scripts/stopwatch_notify.py` |
| Docs | `README.md`, `README.zh-CN.md`, `companion/README.md`, `notifications/README.md`, current-state docs under `docs/` |

Verified keybinds (static read of the installed app, 2026-12-08):

| Watch swipe | OpenCode command | Keys |
| --- | --- | --- |
| Up | `session.previous` | ⌥↑ |
| Down | `session.next` | ⌥↓ |
| Right | side region `toggle` | ⌘⇧Y |

---

## Task 1: Firmware protocol and UI rename

- [x] RED: update the simulator tests that assert the fourth workspace (`workspace_mode_test.cpp`, `workspace_navigation_test.cpp`, `workspace_input_policy_test.cpp`, `task_notification*_test.cpp`, the Ruby harnesses) to expect `"opencode"`, the `Opencode` names and the new labels. Confirm they fail against the current source.
- [x] `WorkspaceMode.h`: rename `Mode::Super*` and `Command::Super*` to `Opencode*` in place (ordinals unchanged), `isSuper` → `isOpencode`, parse `"opencode"`, stop accepting `"super"`.
- [x] `WorkspaceNavigation.h`: `Workspace::Super` → `Workspace::Opencode`, wire token `"opencode"`.
- [x] UI: title `OPENCODE`, directional labels `PREV` / `NEXT` / `PANEL` / `CYCLE`, `Profile::Super` → `Profile::Opencode`. Confirm the eight-character title fits the title area in the native preview.
- [x] `TaskNotification.h`: accept source `"opencode"`, reject `"super"`. `TaskNotificationUi.h`: labels `OpenCode`, `OpenCode task`, `OpenCode needs input`; confirm each fits its drawn width.
- [x] `src/main.cpp` and `simulator/preview_main.cpp`: rename scenarios and the remaining `"super"` token.
- [x] Run `sh scripts/test_workspace_cycle.sh` and `sh scripts/test_task_notifications_firmware.sh` plus the individual simulator suites until green. Commit.

## Task 2: Neutral name for the shared directional UI

- [x] `git mv include/SuperWorkspaceUi.h include/DirectionalWorkspaceUi.h`; rename namespace `super_workspace` → `directional_workspace` and the UI test file; update every include and use.
- [x] Rebuild the native preview and rerun the Task 1 suites. Commit separately from Task 1.

## Task 3: Companion profile and navigation

- [x] RED: update `BundleIDRegression.swift`, `HIDShortcutDecoderTests.swift`, `WorkspaceModeHIDWriterTests.swift`, `WorkspaceCycleControllerTests.swift`, `WorkspaceCycleRegression.swift` and the key-emitter tests to expect `opencode` and `ai.opencode.desktop`. — XCTest sources were updated and parse-checked only; XCTest is unavailable on this host, so they were not compiled or run.
- [x] `WorkspaceAppProfile`: replace `.super` with `.opencode` (`ai.opencode.desktop`, no legacy identifier); `selectableDesktops = [.codex, .deepseek, .opencode]`; cycle order Codex → DeepSeek → OpenCode.
- [x] `WorkspaceNavigationCommand`: `.previousOpencodeSession`, `.nextOpencodeSession`, `.toggleOpencodeSidePanel`. `WorkspaceKeySequence`: ⌥↑, ⌥↓, ⌘⇧Y as complete chords with matched modifier press/release, including Command.
- [x] `WorkspaceNavigationOrigin`, `StopwatchWorkspaceMode`, `WorkspaceModeHIDWriter`, `WorkspaceModeCoordinator.targetBundleIdentifier`, `NavigationDiagnostics`: tokens and cases renamed; the writer emits `"opencode"`.
- [ ] Launch logic: OpenCode is an Electron app; verify the running-window detection that was written for SUPER's helper windows does not misclassify it. — NOT verified; needs the physical acceptance run.
- [x] Rename the three Super-named source files and their tests. Bump the Companion version and build number (currently 0.1.4 build19).
- [x] `swift build -c release` and the standalone regressions pass. Full XCTest remains unavailable on this host; record that, do not claim it.

## Task 4: Notification runtime, remove the Super collector

- [x] RED: update the adapter tests so `super` is rejected as a source and `opencode` is accepted.
- [x] `runtime.py`: `BUNDLES` gains `opencode`, loses `super`; remove `SUPER_CLI` and the `sc chat select` route. OPEN for `opencode`: deep link when its format is verified, otherwise `open -b ai.opencode.desktop` reported as `application-activation-requested`.
- [x] Delete `super_collector.py`; update `capabilities.json` (remove super, add opencode with honest evidence fields), `scripts/stopwatch_notify.py` source validation, and `TaskNotificationModel.swift` supported sources.
- [x] Legacy durable queue records with source `super`: validate on load and remove, following the Hermes retirement path. Run `sh scripts/test_task_notifications.sh`. Commit.

## Task 5: OpenCode collector

- [ ] Observe real `session.idle` and `permission.asked` frames once, content-minimized (field names only), and pin the decoder to that envelope. Until then the tests use synthetic fixtures and the capability file says so. — PARTIAL (2026-12-09): execution events were observed live with `data.sessionID`; `session.idle` was not emitted at a turn boundary and is not used; `permission.*` frames remain unobserved, so that part of the decoder is provisional.
- [x] `opencode_collector.py`: read `~/.local/state/opencode/service.json` (path overridable), open `GET /api/event` with Basic auth and a `types` filter, parse SSE `data:` frames. Reconnect with backoff; never fabricate events missed while offline.
- [x] Mapping: `session.idle` → `done`; `permission.asked` → `approval` with `canDecide:false`; `permission.replied` → `resolved`. Title from `GET /api/session/{id}`; identity `(opencode, sessionId, runId, requestId)` per the bridge contract. Content-minimized `detail`.
- [x] Tests: fixture frames → published events; malformed or extended envelopes rejected; disconnect does not emit; resolved only after the native reply; OPEN route. Add the collector to the adapter test script.

## Task 6: Documentation

- [x] `README.md` / `README.zh-CN.md`: the fourth screen, the input table row, the OpenCode setup (no in-app configuration needed unless default keybinds were changed), the notification source table.
- [x] `companion/README.md`, `notifications/README.md`: profile, routes, capability table.
- [x] Add a verification record under `docs/superpowers/plans/` that separates host, build, preview and physical results.

## Task 7: Build and physical acceptance

- [ ] Build all four firmware environments and the native preview; package the Companion.
- [ ] Flash only after `AGENTS.md` gates: recovery path, backup, exact `/dev/cu.*` reported and confirmed. The USB-mic image needs the power-button cold start.
- [ ] Observe on hardware, one by one: Home → Codex → DSH → OpenCode → Home; center-tap cold launch; up/down move through the session list; right opens or closes the side panel; other apps in front are untouched; a real OpenCode completion and permission request reach the watch; BACK and OPEN behave; quota sync and Codex controls still work.
- [ ] Record results with their layers. Do not mark complete on builds alone.
