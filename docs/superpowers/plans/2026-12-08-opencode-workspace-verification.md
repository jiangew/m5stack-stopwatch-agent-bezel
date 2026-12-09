# OpenCode workspace verification

Status: **host-verified candidate; not physically accepted.** Nothing has been
flashed or installed. The watch still runs the accepted 2026-10-24 image with
Companion 0.1.4 build19. Both use the retired `super` token, so the new firmware
and Companion must replace them together.

Source on `work/opencode-workspace`:

- Firmware rename `5a7bf0e`; shared directional UI takes a neutral name in `2ac63b3`.
- Companion 0.1.5 build20 in `f7b49b8`.
- Notification runtime without the Super collector in `f8ece05`.
- OpenCode event-stream collector in `0de6e5c`.

## Host evidence (2026-12-08 and 2026-12-09)

Firmware:

- After the rename, the workspace mode, navigation, input-policy, center-tap,
  host-RPC and lease C++ suites, the directional UI suite, the notification
  core/content/UI suites and the Ruby production harnesses pass.
- `OPENCODE` measures 224px in the shared 46px font and is drawn at 0.795 scale
  (176px) inside the 178px title interior. The title test allows that shrink for
  this name only.
- `m5stack-stopwatch`, `m5stack-stopwatch-usb-mic`,
  `m5stack-stopwatch-home-imu` and `native-preview` build.

Companion:

- `swift build -c release` passes.
- Standalone regressions pass: workspace cycle; bundle IDs and key sequences
  (the three OpenCode chords, and the retired SUPER identifiers selecting no
  profile); notifications.
- Retired-source migration went RED then GREEN. With `super` absent from the
  retired set, loading a queue that holds a `super` record fails. With it
  present, the record is removed on load, other records keep their IDs, and a
  new `super` event is rejected.
- **XCTest was not run.** This host has no XCTest module. The XCTest sources
  were updated and parse-checked with `swiftc -parse` only.

Notification adapters:

- 59 Python tests pass: 40 existing plus 19 for the collector. The collector
  tests use synthetic fixtures and the real Publisher without network access.
- One full run hit an empty read in the existing child-process test
  `test_expired_but_live_native_owner_keeps_open_and_never_accepts_expired_allow`.
  It is unrelated to this change; three repeated runs of the same 59 tests passed.
  The collector suite alone passed three times in a row.
- The Node DSH suite **fails on this host** under Node 26.7.0 inside an unchanged
  test double (read-only `AbortSignal` internals). It is unrelated to this change
  and was not fixed.

## OpenCode facts observed read-only (2.4.5)

- Desktop bundle `ai.opencode.desktop`. The shared background service lists a
  session run in the desktop app as active, so one collector covers both.
- Default keybinds were read from the installed app's command registration:
  `session.previous` Option-Up, `session.next` Option-Down, side-region toggle
  Command-Shift-Y, `tab.prev`/`tab.next` Control-Shift-Tab / Control-Tab.
- `/api/event` requires Basic auth taken from the local service registration.
  The type filter is repeated `types=` parameters; the comma form is rejected.
  A filtered subscriber received a live `session.step.started`.
- A structure-only capture recorded 27 event types. Execution lifecycle events
  carry `data.sessionID`. `session.idle` was not emitted at a turn boundary.
- `permission.asked` and `permission.replied` payloads were **not observed**.

## Not verified

- Any physical C152 behavior of this candidate.
- Whether the OpenCode keystrokes reach the foreground process and have the
  intended effect, and whether window detection suits the Electron app.
- The collector against a real completion and a real permission request. A live
  run against the real service is in progress; its result is recorded below.
- The `opencode://` deep link format. OPEN therefore activates the app only.
- The notification collector is not installed and the Companion is not packaged.

## Live collector run (2026-12-09)

A collector running against the real background service published one record
when this session's turn ended: source `opencode`, kind `done`, state
`pending`, `canDecide:false`, detail `Turn completed`, request `turn-complete`,
and the `session.execution.succeeded` event id as the run id. The record landed
in a 0700 directory with one route record.

That first run used the fallback title `OpenCode task` and no project. The
session lookup had read the title from the response envelope instead of its
`data` object. The fix is `10eed1f`. Run live against the same session, the corrected
lookup returned a title (24 characters) and the project name; an unknown session
returns neither. A second end-to-end run with the fix is in progress.

Still not observed live: a failed or interrupted execution, a permission
request, and OPEN activation on the watch.
