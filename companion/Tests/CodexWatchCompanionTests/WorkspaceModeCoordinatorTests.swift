import IOKit.hid
import XCTest
@testable import CodexWatchCompanion

@MainActor
private final class ForegroundObserverStub: ForegroundApplicationObserving {
    var frontmostBundleIdentifier: String?
    private var handler: (@MainActor (String?) -> Void)?
    var delayedHandler: (@MainActor (String?) -> Void)? { handler }
    private let trace: ((String) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    init(frontmostBundleIdentifier: String?, trace: ((String) -> Void)? = nil) {
        self.frontmostBundleIdentifier = frontmostBundleIdentifier
        self.trace = trace
    }

    func start(_ handler: @MainActor @escaping (String?) -> Void) {
        startCount += 1
        self.handler = handler
    }

    func stop() {
        stopCount += 1
        handler = nil
        trace?("observer:stop")
    }

    func activate(_ bundleIdentifier: String?) {
        frontmostBundleIdentifier = bundleIdentifier
        handler?(bundleIdentifier)
    }
}

@MainActor
private final class ScheduledTaskStub: WorkspaceModeScheduledTask {
    private let handler: @MainActor () -> Void
    private let trace: ((String) -> Void)?
    private(set) var cancelled = false

    init(handler: @MainActor @escaping () -> Void, trace: ((String) -> Void)? = nil) {
        self.handler = handler
        self.trace = trace
    }

    func cancel() {
        cancelled = true
        trace?("timer:cancel")
    }

    func fire() {
        guard !cancelled else { return }
        handler()
    }

    func fireDelayed() { handler() }
}

@MainActor
private final class SchedulerStub: WorkspaceModeScheduling {
    private let trace: ((String) -> Void)?
    private(set) var intervals: [TimeInterval] = []
    private(set) var tasks: [ScheduledTaskStub] = []

    init(trace: ((String) -> Void)? = nil) {
        self.trace = trace
    }

    func scheduleRepeating(
        every interval: TimeInterval,
        _ handler: @MainActor @escaping () -> Void
    ) -> WorkspaceModeScheduledTask {
        intervals.append(interval)
        let task = ScheduledTaskStub(handler: handler, trace: trace)
        tasks.append(task)
        return task
    }
}

@MainActor
private final class WorkspaceSenderStub: WorkspaceModeSending {
    let deviceKey: UInt
    var results: [Bool] = []
    private(set) var modes: [StopwatchWorkspaceMode] = []
    private let trace: ((String) -> Void)?

    init(deviceKey: UInt, trace: ((String) -> Void)? = nil) {
        self.deviceKey = deviceKey
        self.trace = trace
    }

    func send(_ mode: StopwatchWorkspaceMode) -> Bool {
        modes.append(mode)
        trace?("send:\(mode == .opencode ? "opencode" : "codex")")
        return results.isEmpty ? true : results.removeFirst()
    }
}

@MainActor
final class WorkspaceModeCoordinatorTests: XCTestCase {
    func testDeepseekForegroundUsesOneHeartbeatAndRejectsLookalikeBundles() {
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: "com.deepseek.dsh")
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in })
        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        scheduler.tasks[0].fire()
        observer.activate("ai.opencode.desktop")
        observer.activate("com.deepseek.dsh")
        scheduler.tasks[0].fire()
        XCTAssertEqual(sender.modes, [.deepseek, .deepseek, .opencode, .deepseek, .deepseek])
        XCTAssertEqual(scheduler.intervals, [5])
        observer.activate("com.deepseek.dsh.helper")
        XCTAssertEqual(sender.modes.last, .codex)
        XCTAssertTrue(scheduler.tasks[0].cancelled)
        coordinator.stop()
    }

    func testDeepseekInteractionReconnectPinsHomeAndHeartbeatsNeverActivate() {
        let ws = WorkspaceStub()
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: nil)
        let scheduler = SchedulerStub()
        let interaction = WorkspaceCycleController(workspace: ws, observer: observer, scheduler: scheduler, log: { _ in })
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in }, interaction: interaction)
        interaction.start(); coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        ws.frontmost = ApplicationIdentity(processIdentifier: 4, bundleIdentifier: "com.deepseek.dsh")
        interaction.resetToForeground()
        XCTAssertEqual(sender.modes.last, .deepseek)
        for _ in 0..<10 { scheduler.tasks[0].fire() }
        XCTAssertEqual(sender.modes.last, .deepseek)
        XCTAssertTrue(ws.launchRequests.isEmpty)
        XCTAssertTrue(ws.activations.isEmpty)
        coordinator.detach(deviceKey: 1)
        coordinator.attach(sender)
        observer.activate("com.deepseek.dsh")
        XCTAssertEqual(sender.modes.last, .home)
        XCTAssertNil(interaction.selectedProfile)
        coordinator.stop(); interaction.stop()
        XCTAssertEqual(sender.modes.last, .home)
    }

    func testAllWaitingModeHeartbeatsNeverLaunchAndDetachCancelsPending() {
        let ws = WorkspaceStub(), observer = ForegroundObserverStub(frontmostBundleIdentifier: nil), scheduler = SchedulerStub()
        let interaction = WorkspaceCycleController(workspace: ws, observer: observer, scheduler: scheduler, log: { _ in })
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in }, interaction: interaction)
        interaction.start(); coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1); coordinator.attach(sender)
        for profile in WorkspaceAppProfile.allCases {
            interaction.cycle()
            for _ in 0..<3 { scheduler.tasks[0].fire() }
            XCTAssertEqual(sender.modes.last, .waiting(profile))
        }
        XCTAssertTrue(ws.launchRequests.isEmpty)
        interaction.openSelectedWorkspace()
        let completion = ws.launchCompletion
        coordinator.detach(deviceKey: 1); coordinator.attach(sender)
        completion?(false)
        XCTAssertEqual(sender.modes.last, .home)
        XCTAssertEqual(interaction.displayMode, .home)
        coordinator.stop(); interaction.stop()
    }

    func testCodexHeartbeatsAndRepeatedHomeRequestAreAcknowledged() {
        let ws=WorkspaceStub(), observer=ForegroundObserverStub(frontmostBundleIdentifier:nil), scheduler=SchedulerStub()
        let interaction=WorkspaceCycleController(workspace:ws,observer:observer,scheduler:scheduler,log:{_ in})
        let coordinator=WorkspaceModeCoordinator(foregroundObserver:observer,scheduler:scheduler,uptime:{0},log:{_ in},interaction:interaction)
        interaction.start();coordinator.start()
        let sender=WorkspaceSenderStub(deviceKey:1);coordinator.attach(sender)
        XCTAssertEqual(sender.modes.last,.home)
        let count=sender.modes.count;interaction.showHome()
        XCTAssertEqual(sender.modes.count,count+1)
        ws.frontmost=ApplicationIdentity(processIdentifier:1,bundleIdentifier:"com.openai.codex")
        interaction.resetToForeground()
        let before=sender.modes.count
        scheduler.tasks[0].fire()
        XCTAssertEqual(sender.modes.count,before+1)
        XCTAssertEqual(sender.modes.last,.codex)
        XCTAssertTrue(ws.launchRequests.isEmpty)
        coordinator.stop()
    }
    func testSharedInteractionHeartbeatsNeverLaunchAndReconnectDiscardsSelection() {
        let ws = WorkspaceStub()
        ws.frontmost = ApplicationIdentity(processIdentifier: 1, bundleIdentifier: "com.openai.codex")
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: ws.frontmost?.bundleIdentifier)
        let scheduler = SchedulerStub()
        let interaction = WorkspaceCycleController(workspace: ws, observer: observer, scheduler: scheduler, log: { _ in })
        let unusedObserver = ForegroundObserverStub(frontmostBundleIdentifier: nil)
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: unusedObserver, scheduler: scheduler,
            uptime: { 0 }, log: { _ in }, interaction: interaction)
        interaction.start(); coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        XCTAssertEqual(sender.modes.last, .home)
        interaction.resetToForeground()
        interaction.cycle()
        XCTAssertEqual(sender.modes.last, .deepseekIdle)
        for _ in 0..<100 { scheduler.tasks[0].fire() }
        XCTAssertEqual(sender.modes.last, .deepseekIdle)
        XCTAssertTrue(ws.launchRequests.isEmpty)
        XCTAssertTrue(ws.activations.isEmpty)
        XCTAssertEqual(unusedObserver.startCount, 0)
        interaction.openSelectedWorkspace()
        XCTAssertEqual(sender.modes.last, .deepseekOpening)
        ws.launchCompletion?(false)
        XCTAssertEqual(sender.modes.last, .deepseekError)
        scheduler.tasks[0].fire()
        XCTAssertEqual(ws.launchRequests.count, 1)
        coordinator.detach(deviceKey: 1)
        coordinator.attach(sender)
        XCTAssertEqual(sender.modes.last, .home)
        XCTAssertFalse(interaction.allowsNavigation)
        let oldHandler = observer.delayedHandler
        interaction.stop(); coordinator.stop()
        oldHandler?("com.nousresearch.hermes")
        XCTAssertEqual(sender.modes.last, .home)
        XCTAssertEqual(ws.launchRequests.count, 1)
    }
    func testOpencodeToHermesChangesHeartbeatWithoutDuplicateTimer() {
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: "ai.opencode.desktop")
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in })
        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        observer.activate("com.nousresearch.hermes")
        scheduler.tasks[0].fire()
        XCTAssertEqual(sender.modes, [.opencode, .hermes, .hermes])
        XCTAssertEqual(scheduler.tasks.count, 1)
        observer.activate("com.nousresearch.hermes.setup")
        XCTAssertEqual(sender.modes.last, .codex)
        XCTAssertTrue(scheduler.tasks[0].cancelled)
    }

    func testCodexFailuresRetryOnlyTwiceAndStopOnSuccessOrNewMode() {
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: "com.nousresearch.hermes")
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in })
        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        sender.results = [false, false, false, true]
        observer.activate("com.openai.codex")
        let retry = scheduler.tasks.last!
        retry.fire(); retry.fire(); retry.fireDelayed()
        XCTAssertEqual(sender.modes, [.hermes, .codex, .codex, .codex])
        XCTAssertTrue(retry.cancelled)
        observer.activate("ai.opencode.desktop")
        retry.fireDelayed()
        XCTAssertEqual(sender.modes.last, .opencode)
        XCTAssertEqual(sender.modes.count, 5)
    }

    func testCodexRetryTargetsFailedDevicesOnlyAndDetachCancels() {
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: nil)
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in })
        coordinator.start()
        let a = WorkspaceSenderStub(deviceKey: 1), b = WorkspaceSenderStub(deviceKey: 2)
        a.results = [false, true]; b.results = [false, false]
        coordinator.attach(a); coordinator.attach(b)
        XCTAssertEqual(scheduler.tasks.count, 1)
        scheduler.tasks[0].fire()
        XCTAssertEqual(a.modes.count, 2)
        coordinator.detach(deviceKey: 2)
        scheduler.tasks[0].fireDelayed()
        XCTAssertEqual(a.modes.count, 2)
        XCTAssertEqual(b.modes.count, 2)
        XCTAssertTrue(scheduler.tasks[0].cancelled)
    }

    func testOldObserverAndTimerAreNoOpsAfterStopRestart() {
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: "com.nousresearch.hermes")
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(foregroundObserver: observer, scheduler: scheduler, uptime: { 0 }, log: { _ in })
        coordinator.start()
        let oldObserver = observer.delayedHandler, oldTimer = scheduler.tasks[0]
        coordinator.stop(); coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        oldObserver?("com.openai.codex"); oldTimer.fireDelayed()
        XCTAssertEqual(sender.modes, [.hermes])
        scheduler.tasks.last?.fire()
        XCTAssertEqual(sender.modes, [.hermes, .hermes])
        coordinator.stop()
        let late = WorkspaceSenderStub(deviceKey: 2)
        coordinator.attach(late)
        XCTAssertTrue(late.modes.isEmpty)
    }
    func testStartReadsForegroundAttachSyncsImmediatelyAndOpencodeHeartbeatsEveryFiveSeconds() {
        let observer = ForegroundObserverStub(
            frontmostBundleIdentifier: WorkspaceModeCoordinator.targetBundleIdentifier
        )
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(
            foregroundObserver: observer,
            scheduler: scheduler,
            uptime: { 0 },
            log: { _ in }
        )

        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        scheduler.tasks.first?.fire()

        XCTAssertEqual(observer.startCount, 1)
        XCTAssertEqual(scheduler.intervals, [5])
        XCTAssertEqual(sender.modes, [.opencode, .opencode])
    }

    func testForegroundTransitionsSendImmediatelyAndCancelHeartbeatOnExit() {
        let observer = ForegroundObserverStub(frontmostBundleIdentifier: "com.openai.chat")
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(
            foregroundObserver: observer,
            scheduler: scheduler,
            uptime: { 0 },
            log: { _ in }
        )
        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)

        observer.activate(WorkspaceModeCoordinator.targetBundleIdentifier)
        observer.activate(WorkspaceModeCoordinator.targetBundleIdentifier)
        scheduler.tasks.first?.fire()
        observer.activate("com.openai.chat")
        scheduler.tasks.first?.fire()

        XCTAssertEqual(sender.modes, [.codex, .opencode, .opencode, .codex])
        XCTAssertEqual(scheduler.tasks.count, 1)
        XCTAssertTrue(scheduler.tasks[0].cancelled)
    }

    func testDeviceRemovalDoesNotAffectOtherDeviceAndReconnectResyncs() {
        let observer = ForegroundObserverStub(
            frontmostBundleIdentifier: WorkspaceModeCoordinator.targetBundleIdentifier
        )
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(
            foregroundObserver: observer,
            scheduler: scheduler,
            uptime: { 0 },
            log: { _ in }
        )
        coordinator.start()
        let first = WorkspaceSenderStub(deviceKey: 1)
        let second = WorkspaceSenderStub(deviceKey: 2)
        coordinator.attach(first)
        coordinator.attach(second)

        coordinator.detach(deviceKey: 1)
        scheduler.tasks[0].fire()
        let reconnected = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(reconnected)

        XCTAssertEqual(first.modes, [.opencode])
        XCTAssertEqual(second.modes, [.opencode, .opencode])
        XCTAssertEqual(reconnected.modes, [.opencode])
        XCTAssertEqual(coordinator.activeDeviceKeys, Set([1, 2]))
    }

    func testStopSendsCodexBeforeCancellingObserverAndTimer() {
        var trace: [String] = []
        let record: (String) -> Void = { trace.append($0) }
        let observer = ForegroundObserverStub(
            frontmostBundleIdentifier: WorkspaceModeCoordinator.targetBundleIdentifier,
            trace: record
        )
        let scheduler = SchedulerStub(trace: record)
        let coordinator = WorkspaceModeCoordinator(
            foregroundObserver: observer,
            scheduler: scheduler,
            uptime: { 0 },
            log: { _ in }
        )
        coordinator.start()
        coordinator.attach(WorkspaceSenderStub(deviceKey: 1, trace: record))
        trace.removeAll()

        coordinator.stop()

        XCTAssertEqual(trace, ["send:codex", "timer:cancel", "observer:stop"])
        XCTAssertTrue(coordinator.activeDeviceKeys.isEmpty)
        XCTAssertEqual(observer.stopCount, 1)
    }

    func testWriteFailureLogsAtMostOncePerSixtySecondsAndKeepsRetrying() {
        var now: TimeInterval = 0
        var logs: [String] = []
        let observer = ForegroundObserverStub(
            frontmostBundleIdentifier: WorkspaceModeCoordinator.targetBundleIdentifier
        )
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(
            foregroundObserver: observer,
            scheduler: scheduler,
            uptime: { now },
            log: { logs.append($0) }
        )
        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        sender.results = [false, false, false, false]

        coordinator.attach(sender)
        now = 10
        scheduler.tasks[0].fire()
        now = 59.9
        scheduler.tasks[0].fire()
        now = 60
        scheduler.tasks[0].fire()

        XCTAssertEqual(sender.modes, [.opencode, .opencode, .opencode, .opencode])
        XCTAssertEqual(logs.count, 2)
        XCTAssertTrue(logs.allSatisfy { !$0.contains("host.workspace_mode") && !$0.contains("deviceKey") })
    }

    func testOnlyExactBundleIdentifierEntersOpencodeMode() {
        let observer = ForegroundObserverStub(
            frontmostBundleIdentifier: "ai.opencode.desktop.beta"
        )
        let scheduler = SchedulerStub()
        let coordinator = WorkspaceModeCoordinator(
            foregroundObserver: observer,
            scheduler: scheduler,
            uptime: { 0 },
            log: { _ in }
        )
        coordinator.start()
        let sender = WorkspaceSenderStub(deviceKey: 1)
        coordinator.attach(sender)
        observer.activate(WorkspaceModeCoordinator.targetBundleIdentifier)

        XCTAssertEqual(sender.modes, [.codex, .opencode])
        XCTAssertEqual(scheduler.intervals, [5])
    }
}
