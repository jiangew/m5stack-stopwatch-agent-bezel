import CoreGraphics
import Foundation

@MainActor
private final class WorkspaceFake: WorkspaceApplications {
    var frontmost: ApplicationIdentity?
    var running: [String: ApplicationIdentity] = [:]
    var activations: [ApplicationIdentity] = []
    var launchRequests: [String] = []

    func runningApplication(bundleIdentifier: String) -> ApplicationIdentity? {
        running[bundleIdentifier]
    }

    func activate(_ identity: ApplicationIdentity) -> Bool {
        activations.append(identity)
        return true
    }

    func windowPresence(_ identity: ApplicationIdentity) -> ApplicationWindowPresence { .available }

    func focusWindow(_ identity: ApplicationIdentity) -> Bool { true }

    func launchAndActivate(bundleIdentifier: String, completion: @MainActor @escaping (Bool) -> Void) {
        launchRequests.append(bundleIdentifier)
    }
}

@MainActor
private final class ForegroundFake: ForegroundApplicationObserving {
    var frontmostBundleIdentifier: String?
    private var handler: (@MainActor (String?) -> Void)?

    func start(_ handler: @MainActor @escaping (String?) -> Void) { self.handler = handler }
    func stop() { handler = nil }
    func change(to bundleIdentifier: String) {
        frontmostBundleIdentifier = bundleIdentifier
        handler?(bundleIdentifier)
    }
}

@MainActor
private final class ClockTask: WorkspaceModeScheduledTask {
    let action: @MainActor () -> Void
    var cancelled = false

    init(_ action: @MainActor @escaping () -> Void) { self.action = action }
    func cancel() { cancelled = true }
}

@MainActor
private final class ClockFake: WorkspaceModeScheduling {
    var now = 100.0
    var tasks: [ClockTask] = []

    func scheduleRepeating(every interval: TimeInterval, _ handler: @MainActor @escaping () -> Void) -> WorkspaceModeScheduledTask {
        let task = ClockTask(handler)
        tasks.append(task)
        return task
    }

    func drain() {
        for _ in 0..<12 {
            now += 0.031
            for task in tasks where !task.cancelled { task.action() }
        }
    }
}

@MainActor
private final class KeyPosterFake: ProcessKeySequencePosting {
    var strokes: [ProcessKeyStroke] = []
    func post(_ strokes: [ProcessKeyStroke], to processIdentifier: pid_t) -> Bool {
        self.strokes += strokes
        return true
    }
}

@MainActor
private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

@MainActor
private func checkActivation(_ bundleIdentifier: String) {
    let workspace = WorkspaceFake(), observer = ForegroundFake(), clock = ClockFake()
    let target = ApplicationIdentity(processIdentifier: 2, bundleIdentifier: bundleIdentifier)
    workspace.frontmost = ApplicationIdentity(processIdentifier: 1, bundleIdentifier: "com.openai.codex")
    workspace.running[bundleIdentifier] = target
    let controller = WorkspaceCycleController(workspace: workspace, observer: observer, scheduler: clock, log: { _ in })
    controller.start()
    controller.resetToForeground()
    while controller.selectedProfile != .opencode { controller.cycle() }
    check(workspace.launchRequests.isEmpty && workspace.activations.isEmpty, "selection opened an app before a central tap")
    controller.openSelectedWorkspace()
    check(workspace.launchRequests == [bundleIdentifier], "central reopen used the wrong bundle ID")
    check(workspace.activations.isEmpty, "central reopen merely activated a windowless process")
    workspace.frontmost = target
    observer.change(to: bundleIdentifier)
    check(controller.displayMode == .opencode, "foreground did not select OpenCode")
}

@MainActor
private func checkCurrentLaunch() {
    let workspace = WorkspaceFake(), observer = ForegroundFake(), clock = ClockFake()
    workspace.frontmost = ApplicationIdentity(processIdentifier: 1, bundleIdentifier: "com.openai.codex")
    let controller = WorkspaceCycleController(workspace: workspace, observer: observer, scheduler: clock, log: { _ in })
    controller.start()
    controller.resetToForeground()
    while controller.selectedProfile != .opencode { controller.cycle() }
    check(workspace.launchRequests.isEmpty && workspace.activations.isEmpty, "selection opened an app before a central tap")
    controller.openSelectedWorkspace()
    check(workspace.launchRequests == ["ai.opencode.desktop"], "missing OpenCode used the wrong bundle ID")
    workspace.frontmost = ApplicationIdentity(processIdentifier: 2, bundleIdentifier: "ai.opencode.desktop")
    observer.change(to: "ai.opencode.desktop")
    check(controller.displayMode == .opencode, "launched OpenCode did not become selected")
}

@MainActor
private func checkRetiredSuperIsNotAWorkspace() {
    // super.engineering is retired: neither of its identifiers selects a desktop.
    for retired in ["engineering.super.app", "com.zarifpour.superconductor"] {
        check(WorkspaceAppProfile(bundleIdentifier: retired) == nil,
              "retired SUPER bundle \(retired) still matched a profile")
    }
    check(WorkspaceAppProfile(bundleIdentifier: "ai.opencode.desktop") == .opencode,
          "OpenCode bundle did not select its profile")
}

@MainActor
private func checkKeySequence(
    _ command: WorkspaceNavigationCommand, expected: [ProcessKeyStroke], label: String
) {
    let target = ApplicationIdentity(processIdentifier: 202, bundleIdentifier: "ai.opencode.desktop")
    let clock = ClockFake(), poster = KeyPosterFake()
    let emitter = SystemProcessTargetedKeyEmitter(
        frontmostIdentity: { target }, identityForProcess: { _ in target },
        poster: poster, scheduler: clock, uptime: { clock.now }, trusted: { true }
    )
    check(emitter.emit(command, to: target), "OpenCode key sequence rejected for \(label)")
    check(poster.strokes.count == 1, "first key stroke was not sent")
    clock.drain()
    check(poster.strokes == expected, "incomplete OpenCode key sequence for \(label)")
    emitter.stop()
}

@main
private struct BundleIDRegression {
    static func main() async {
        await MainActor.run {
            checkActivation("ai.opencode.desktop")
            checkCurrentLaunch()
            checkRetiredSuperIsNotAWorkspace()
            // Option+Up / Option+Down: OpenCode session.previous / session.next.
            checkKeySequence(.previousOpencodeSession, expected: [
                ProcessKeyStroke(keyCode: 58, keyDown: true, flags: .maskAlternate),
                ProcessKeyStroke(keyCode: 126, keyDown: true, flags: .maskAlternate),
                ProcessKeyStroke(keyCode: 126, keyDown: false, flags: .maskAlternate),
                ProcessKeyStroke(keyCode: 58, keyDown: false, flags: [])
            ], label: "session.previous")
            checkKeySequence(.nextOpencodeSession, expected: [
                ProcessKeyStroke(keyCode: 58, keyDown: true, flags: .maskAlternate),
                ProcessKeyStroke(keyCode: 125, keyDown: true, flags: .maskAlternate),
                ProcessKeyStroke(keyCode: 125, keyDown: false, flags: .maskAlternate),
                ProcessKeyStroke(keyCode: 58, keyDown: false, flags: [])
            ], label: "session.next")
            // Command+Shift+Y: the OpenCode side-region toggle.
            checkKeySequence(.toggleOpencodeSidePanel, expected: [
                ProcessKeyStroke(keyCode: 55, keyDown: true, flags: .maskCommand),
                ProcessKeyStroke(keyCode: 56, keyDown: true, flags: [.maskCommand, .maskShift]),
                ProcessKeyStroke(keyCode: 16, keyDown: true, flags: [.maskCommand, .maskShift]),
                ProcessKeyStroke(keyCode: 16, keyDown: false, flags: [.maskCommand, .maskShift]),
                ProcessKeyStroke(keyCode: 56, keyDown: false, flags: .maskCommand),
                ProcessKeyStroke(keyCode: 55, keyDown: false, flags: [])
            ], label: "side panel toggle")
            print("PASS: OpenCode central reopen, cold launch, foreground, paced keys; retired SUPER has no profile")
        }
    }
}
