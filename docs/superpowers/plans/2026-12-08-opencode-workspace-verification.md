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
returns neither.

## Deployment and physical acceptance (2026-12-16)

Deployed on this Mac and the C152:

- Companion 0.1.5 build20 (source `5101d6e`) installed; the previous
  0.1.4 build19 app is kept as `CodexWatchCompanion.pre-opencode.app` for rollback.
- Notification release snapshot `releases/2d7c14a-opencode` installed; the OPEN
  relay agent repointed to it; the three SUPER collector agents unloaded and
  their plists moved to `backups/`; a new agent
  `io.github.codex-micro-stopwatch.notifications.opencode` runs the collector.
- Firmware `m5stack-stopwatch-home-imu` (3,381,168 bytes,
  `6bb70e12…`) written as an app-only update at `0x10000` after readback
  verification that the installed app matched the accepted `8308e353…` image.
  Bootloader and partition table byte-identical; protected-region differing
  bytes: 0.

Physically observed:

- Four-screen cycle Home → Codex → DSH → OpenCode → Home; the fourth screen
  shows `OPENCODE` with `PREV` / `PANEL` / `NEXT` / `CYCLE`.
- Center tap activates OpenCode from the waiting page.
- With OpenCode in front: up/down switch sessions and right toggles the side
  panel (after the Companion's Accessibility permission was re-granted for the
  new binary; until then the Companion logged the desktop as not ready and
  rejected the gestures locally).
- Foreground isolation: another app in front shows `TAP TO OPEN` and the
  gestures do not reach it.
- The Codex page is unchanged by design (A1–A6 shortcuts; native analog
  reports). The user unified its up/down behavior by binding ChatGPT's analog
  stick to `previousRecentThread` / `nextRecentThread` in ChatGPT settings —
  no code change. The sidebar-item variants of those commands had no visible
  effect and were not used.
- Quota sync, HID RPC, USB input and the IMU all pass on the new firmware.

## Notification pipeline capacity (pre-existing, exposed by the deployment)

The private runtime's two inventories were both exhausted in the real
installation: 256 route records (204 codex, 51 deepseek, 1 super) and 256
owner lock files, each bounded at 256 with no reclamation. Consequences:
publishing a new identity raised `adapter route inventory full`, and the OPEN
relay crashed on every pass (`owner lock inventory full`) — a pre-existing
condition. Remedied on 2026-12-09 by the documented maintenance: the agents
were stopped and the route records plus owner locks were archived under
`backups/20261209T135644Z-routes-archive/`. The pipeline has been healthy
since (94 routes / 256 after a week of use).

Follow-up needed: reclaim owner locks whose route record is gone, and evict
expired read-only routes at capacity (never a live request), with tests.

## DSH navigation plugin (regression found during this task's acceptance)

The watch's DSH page stopped switching sessions (up/down/right dead) during
OpenCode acceptance. Diagnosis, 2026-12-16: the plugin was never lost — 0.1.1
remained installed and enabled in `~/.dsh/profiles/desktop`, commands stayed
registered (visible in the DSH shortcut settings). The root cause was the DOM
contract: the DeepSeek app updated to 0.2.2-rc.5 on 2026-11-18 and its UI
rebuild changed every CSS-module hash, so `dom-adapter.js` found no frame and
every guard returned null — a silent no-op with registration intact.

Fix shipped as plugin 0.1.2 (`96fc8ff`, tooling adaptation in `99e4546`):
eleven hashes re-derived from the 0.2.2-rc.5 lib bundles, every data-*
attribute, role, element type and structural assumption re-verified against
the new host, 96 tests green including the real-registry regression. Installed
into the desktop profile with the runtime pnpm (Homebrew pnpm 10 store is
incompatible); profile backup `.agentbezel-backup-20261216T223357Z`.

Physically accepted on 2026-12-16: keyboard chords and watch swipes switch
sessions up/down, right swipe toggles Chat/Trajectory after
`developerTools` was re-enabled in the profile patch (it had been `false`
since the 2026-09-30 incident cleanup; backup `cordis.patch.yml.bak-developertools-*`).

Known designed limitation: when a session's right split preview is open, DSH
collapses the sidebar (the `[role=tree]` is not rendered at all) and the
preview renders in a visible iframe — the plugin's fail-inert guards (collapsed
sidebar, iframe) fire and swipes no-op. Closing the preview restores gestures.
One transient non-restore was observed and attributed to focus (DevTools) or
the plugin's pending-acknowledgment state; switching sessions clears it. This
is the documented safety contract, kept as-is.

## Notification auto-close and right-swipe retirement (2026-12-17 flash)

User-directed firmware changes, accepted physically on 2026-12-17:
- All notification popups auto-close after 3s (`kToastMs` 5000→3000); the
  read-only BACK/OPEN footer buttons and their press-target plumbing were
  removed — a tap only pins the notice into the browsable inbox, and approval
  decisions still flow through badge → inbox → detail inside the lease.
- The DSH and OpenCode desktops no longer send right-swipe navigation; the
  watch rejects the gesture before it reaches the host. Hermes/Codex unchanged.

Two flash-ops lessons recorded the hard way:
1. **The daily-driver image is the `m5stack-stopwatch-home-imu` env in
   `usb-mic/platformio.ini`, not the main `platformio.ini`.** The main env
   (`m5stack-stopwatch`, arduino core 2.0.17) builds without
   `CODEX_STOPWATCH_USB_MIC`, which gates the entire directional workspace and
   swipe navigation — flashing it silently strips four-screen page switching
   and DSH/OpenCode gestures while boot and BLE still look healthy. The
   home-imu env uses pioarduino 55.03.311 (core 3.3.11, Bluedroid variant,
   isolated `.pio-core`), which is also why its USB-mic-class image has **no
   CDC serial console**: verify via BLE probe + UAC/HID, not `serial_probe.py`.
2. **After a reflash (or any BLE identity hiccup), macOS GATT caches go
   stale**: notify subscription fails with ATT "The handle is invalid" even
   though connect/discover succeed. A Companion restart cannot fix it. The
   fix is System Settings → Bluetooth → forget the watch device, then restart
   the watch to re-pair; **ChatGPT Desktop then also needs a full restart**
   (⌘Q) — it holds the vendor HID handle opened at discovery and cannot see
   the re-paired watch until relaunched.

**Stable signing (2026-12-17, final fix for the permission cycle):** the
companion app is now signed with the self-signed `CodexWatchCompanion Local`
identity (10y cert, dedicated `codex-signing.keychain` beside the installed
app). TCC binds to the certificate, so Accessibility/Input-Monitoring grants
survive binary rebuilds — the recurring re-grant cycle after every flash is
over. `package_companion.sh` signs with this identity; recovery steps live in
`codex-signing-README.txt` beside the keychain. Accepted physically: DSH and
OpenCode navigation restored after remove+re-add of the TCC entry (one final
time), Codex inputs restored after the ChatGPT relaunch.

Deploy artifact: `outputs/notification-3s-20261216/` (correct image
`firmware-home-imu-96757ee.bin`, 3,327,328 bytes, `7e1285b0…`; rollback chain
and per-region readback comparisons included; bootloader and partition table
byte-identical, NVS differences are runtime-only).

## Notification queue reset (2026-12-16)

The durable queue (64-record bound) was reset at 21:54 together with the
runtime directories; the queue held 1 pending record afterwards and the
"通知事件无效或队列已满" rejections stopped (last one 21:31, before the reset).

## Open items

- Whether the OpenCode completion notification reaches the watch (the
  collector agent has been live since 2026-12-09) — awaiting the user's
  observation, then BACK/OPEN on the watch.
- The Companion logs Input Monitoring as not granted even after
  remove-and-re-add; navigation works regardless (vendor HID events are
  received). Investigate if any HID feature misbehaves.
- The launch-constraint kill loop after an in-place binary replacement:
  `kickstart -k` left launchd spawning against stale signature state for
  about two minutes (16 kills); `bootout` + `bootstrap` started the new
  binary immediately. Use that restart path after binary swaps.
- Physical acceptance of notifications (BACK/OPEN) and longer-term use.
