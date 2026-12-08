import XCTest
@testable import CodexWatchCompanion

@MainActor
private final class TogglerSpy: WorkspaceCycling {
    var toggleCount = 0
    var allowsNavigation = true
    var selectedProfile: WorkspaceAppProfile? = .codex
    var openCount = 0
    var homeCount = 0
    func showHome() { homeCount += 1; selectedProfile = nil }
    func openHermes() { openCount += 1 }
    func openSelectedWorkspace() { openCount += 1 }

    func cycle() {
        toggleCount += 1
    }
}

@MainActor
private final class EmitterSpy: ProcessTargetedKeyEmitting {
    struct Call: Equatable {
        let command: WorkspaceNavigationCommand
        let identity: ApplicationIdentity
    }

    var calls: [Call] = []
    var cancellations = 0
    func cancel() { cancellations += 1 }
    var result = true

    func emit(
        _ command: WorkspaceNavigationCommand,
        to identity: ApplicationIdentity
    ) -> Bool {
        calls.append(Call(command: command, identity: identity))
        return result
    }
}

private struct AccessibilityTrustStub: AccessibilityTrustChecking {
    let isTrusted: Bool
}

private final class RouterLogRecorder {
    var messages: [String] = []
}

@MainActor
final class WorkspaceCommandRouterTests: XCTestCase {
    func testGenericCenterOnlyRoutesWaitingSelectionsWithoutNavigationOrAX() {
        for profile in WorkspaceAppProfile.allCases {
            let f = makeFixture(frontmost: superApp, trusted: false)
            f.toggler.selectedProfile = profile
            f.router.handle(.openSelectedWorkspace)
            XCTAssertEqual(f.toggler.openCount, 0)
            f.toggler.allowsNavigation = false
            f.router.handle(.openSelectedWorkspace)
            XCTAssertEqual(f.toggler.openCount, 1)
            XCTAssertEqual(f.emitter.cancellations, 1)
            XCTAssertTrue(f.emitter.calls.isEmpty)
            f.toggler.selectedProfile = nil
            f.router.handle(.openSelectedWorkspace)
            XCTAssertEqual(f.toggler.openCount, 1)
        }
    }

    func testDedicatedCodexOnlyCyclesWaitingAndNeverEmitsAppActions() {
        let f = makeFixture(frontmost: chatGPT, trusted: false)
        f.toggler.selectedProfile = .codex
        f.router.handle(.navigation(.codex, .left))
        XCTAssertEqual(f.toggler.toggleCount, 0)
        f.toggler.allowsNavigation = false
        f.router.handle(.navigation(.codex, .left))
        f.router.handle(.left)
        XCTAssertEqual(f.toggler.toggleCount, 2)
        for direction: WorkspaceSwipeDirection in [.up, .down, .right] {
            f.router.handle(.navigation(.codex, direction))
        }
        XCTAssertTrue(f.emitter.calls.isEmpty)
        f.toggler.selectedProfile = .deepseek
        f.router.handle(.navigation(.codex, .left))
        XCTAssertEqual(f.toggler.toggleCount, 2)
    }

    func testDeepseekCyclesWithoutAccessibilityAndRejectsNativeOrWrongOriginInputs() {
        let deepseek = ApplicationIdentity(processIdentifier: 404, bundleIdentifier: "com.deepseek.dsh")
        for trusted in [false, true] {
            let f = makeFixture(frontmost: deepseek, trusted: trusted)
            for event: CompanionShortcutEvent in [
                .left, .up, .down, .right, .openHermes,
                .navigation(.opencode, .left), .navigation(.hermes, .down), .navigation(.home, .left)
            ] { f.router.handle(event) }
            XCTAssertEqual(f.toggler.toggleCount, 0)
            XCTAssertEqual(f.toggler.openCount, 0)
            XCTAssertTrue(f.emitter.calls.isEmpty)
            XCTAssertTrue(f.logs.messages.isEmpty)
            f.toggler.allowsNavigation = false
            f.router.handle(.navigation(.deepseek, .left))
            XCTAssertEqual(f.toggler.toggleCount, 1)
            XCTAssertEqual(f.emitter.cancellations, 1)
            f.toggler.selectedProfile = .opencode
            f.router.handle(.navigation(.deepseek, .left))
            XCTAssertEqual(f.toggler.toggleCount, 1)
        }
    }

    func testDeepseekDirectionsAndRepeatedRightUseOnlyExactTargetCommands() {
        let target = ApplicationIdentity(processIdentifier: 404, bundleIdentifier: "com.deepseek.dsh")
        let f = makeFixture(frontmost: target, trusted: true)
        for direction: WorkspaceSwipeDirection in [.up, .down, .right, .right] {
            f.router.handle(.navigation(.deepseek, direction))
        }
        XCTAssertEqual(f.emitter.calls, [
            .init(command: .previousDeepseekThread, identity: target),
            .init(command: .nextDeepseekThread, identity: target),
            .init(command: .toggleDeepseekView, identity: target),
            .init(command: .toggleDeepseekView, identity: target),
        ])
        XCTAssertEqual(f.toggler.toggleCount, 0)
        XCTAssertEqual(f.toggler.openCount, 0)
    }

    func testDeepseekRejectsPermissionWaitingSelectionAndForegroundMismatches() {
        let target = ApplicationIdentity(processIdentifier: 404, bundleIdentifier: "com.deepseek.dsh")
        for direction: WorkspaceSwipeDirection in [.up, .down, .right] {
            let denied = makeFixture(frontmost: target, trusted: false)
            denied.router.handle(.navigation(.deepseek, direction))
            XCTAssertTrue(denied.emitter.calls.isEmpty)
            XCTAssertEqual(denied.emitter.cancellations, 1)
            let waiting = makeFixture(frontmost: target, trusted: true)
            waiting.toggler.allowsNavigation = false
            waiting.router.handle(.navigation(.deepseek, direction))
            XCTAssertTrue(waiting.emitter.calls.isEmpty)
            XCTAssertEqual(waiting.emitter.cancellations, 1)
            for profile: WorkspaceAppProfile? in [nil, .codex, .opencode, .hermes] {
                let stale = makeFixture(frontmost: target, trusted: true)
                stale.toggler.selectedProfile = profile
                stale.router.handle(.navigation(.deepseek, direction))
                XCTAssertTrue(stale.emitter.calls.isEmpty)
            }
            for bundle in ["com.openai.codex", "com.deepseek.dsh.helper", "COM.DEEPSEEK.DSH", "ai.opencode.desktop", "com.nousresearch.hermes"] {
                let wrong = makeFixture(frontmost: ApplicationIdentity(processIdentifier: 404, bundleIdentifier: bundle), trusted: true)
                wrong.toggler.selectedProfile = .deepseek
                wrong.router.handle(.navigation(.deepseek, direction))
                XCTAssertTrue(wrong.emitter.calls.isEmpty)
                XCTAssertEqual(wrong.emitter.cancellations, 1)
            }
        }
    }

    func testHomeBlocksNativeAndAppDirectionsButAllowsLeftAndControlResync() {
        let f=makeFixture(frontmost:ApplicationIdentity(processIdentifier:1,bundleIdentifier:"ai.opencode.desktop"),trusted:false)
        f.toggler.selectedProfile=nil
        for event:CompanionShortcutEvent in [.left,.up,.down,.right,.navigation(.opencode,.right),.navigation(.hermes,.down)] {
            f.router.handle(event)
        }
        XCTAssertEqual(f.toggler.toggleCount,0)
        XCTAssertTrue(f.emitter.calls.isEmpty)
        f.router.handle(.navigation(.home,.left))
        XCTAssertEqual(f.toggler.toggleCount,1)
        f.router.handle(.showHome)
        XCTAssertEqual(f.toggler.homeCount,1)
        XCTAssertEqual(f.emitter.cancellations,2)
    }
    func testAcceptedCycleAndDeniedNavigationCancelOwnedKeys() {
        let f = makeFixture(frontmost: superApp, trusted: true)
        f.toggler.selectedProfile = .opencode
        f.router.handle(.navigation(.opencode,.left))
        XCTAssertEqual(f.emitter.cancellations,1)
        let denied = makeFixture(frontmost: superApp, trusted:false)
        denied.toggler.selectedProfile = .opencode
        denied.router.handle(.navigation(.opencode,.up))
        XCTAssertEqual(denied.emitter.cancellations,1)
    }
    func testStaleSourceAndMismatchedForegroundAreIgnoredIncludingNativeLeft() {
        let fixture = makeFixture(frontmost: superApp, trusted: true)
        fixture.router.handle(.navigation(.hermes, .up))
        fixture.router.handle(.navigation(.hermes, .left))
        fixture.router.handle(.left)
        XCTAssertEqual(fixture.toggler.toggleCount, 0)
        XCTAssertTrue(fixture.emitter.calls.isEmpty)
        fixture.toggler.selectedProfile = .hermes
        fixture.router.handle(.navigation(.hermes, .up))
        fixture.router.handle(.navigation(.opencode, .down))
        XCTAssertTrue(fixture.emitter.calls.isEmpty)
        XCTAssertTrue(fixture.logs.messages.isEmpty)
    }
    func testNativeDirectionsCannotBeForwardedToDedicatedApps() {
        let fixture = makeFixture(frontmost: superApp, trusted: true)
        fixture.router.handle(.up); fixture.router.handle(.down); fixture.router.handle(.right)
        XCTAssertTrue(fixture.emitter.calls.isEmpty)
    }
    func testWaitingSelectionSuppressesUnderlyingOpencodeAndRoutesCenterWithoutAX() {
        let fixture = makeFixture(frontmost: superApp, trusted: false)
        fixture.toggler.allowsNavigation = false
        fixture.toggler.selectedProfile = .hermes
        for direction: WorkspaceSwipeDirection in [.up, .down, .right] {
            fixture.router.handle(.navigation(.hermes, direction))
        }
        XCTAssertTrue(fixture.emitter.calls.isEmpty)
        XCTAssertTrue(fixture.logs.messages.isEmpty)
        fixture.router.handle(.openHermes); fixture.router.handle(.navigation(.hermes, .left))
        XCTAssertEqual(fixture.toggler.openCount, 1)
        XCTAssertEqual(fixture.toggler.toggleCount, 1)
    }
    private let chatGPT = ApplicationIdentity(processIdentifier: 101, bundleIdentifier: "com.openai.chat")
    private let superApp = ApplicationIdentity(
        processIdentifier: 202,
        bundleIdentifier: "ai.opencode.desktop"
    )

    func testHermesNavigationUsesOnlyExactForegroundTarget() {
        let hermes = ApplicationIdentity(processIdentifier: 303, bundleIdentifier: "com.nousresearch.hermes")
        let fixture = makeFixture(frontmost: hermes, trusted: true)
        fixture.router.handle(.navigation(.hermes, .up))
        fixture.router.handle(.navigation(.hermes, .down))
        fixture.router.handle(.navigation(.hermes, .right))
        XCTAssertEqual(fixture.emitter.calls, [
            .init(command: .previousHermesTab, identity: hermes),
            .init(command: .nextHermesTab, identity: hermes),
            .init(command: .confirmHermesSelection, identity: hermes),
        ])
    }

    func testLeftAlwaysReachesTogglerWithoutAccessibility() {
        let fixture = makeFixture(frontmost: chatGPT, trusted: false)

        fixture.router.handle(.left)

        XCTAssertEqual(fixture.toggler.toggleCount, 1)
        XCTAssertTrue(fixture.emitter.calls.isEmpty)
        XCTAssertTrue(fixture.logs.messages.isEmpty)
    }

    func testNavigationIsSilentOutsideForegroundOpenCode() {
        let fixture = makeFixture(frontmost: chatGPT, trusted: true)

        fixture.router.handle(.down)

        XCTAssertEqual(fixture.toggler.toggleCount, 0)
        XCTAssertTrue(fixture.emitter.calls.isEmpty)
        XCTAssertTrue(fixture.logs.messages.isEmpty)
    }

    func testNavigationUsesExactForegroundIdentityForEveryCommand() {
        let fixture = makeFixture(frontmost: superApp, trusted: true)

        fixture.router.handle(.navigation(.opencode, .up))
        fixture.router.handle(.navigation(.opencode, .down))
        fixture.router.handle(.navigation(.opencode, .right))

        XCTAssertEqual(fixture.emitter.calls, [
            .init(command: .previousOpencodeSession, identity: superApp),
            .init(command: .nextOpencodeSession, identity: superApp),
            .init(command: .toggleOpencodeSidePanel, identity: superApp),
        ])
        XCTAssertEqual(fixture.toggler.toggleCount, 0)
    }

    func testAccessibilityWarningOccursOnceAndLeftStillWorks() {
        let fixture = makeFixture(frontmost: superApp, trusted: false)

        fixture.router.handle(.navigation(.opencode, .up))
        fixture.router.handle(.navigation(.opencode, .down))
        fixture.router.handle(.navigation(.opencode, .left))

        XCTAssertTrue(fixture.emitter.calls.isEmpty)
        XCTAssertEqual(fixture.toggler.toggleCount, 1)
        XCTAssertEqual(fixture.logs.messages.filter { $0.contains("辅助功能") }.count, 1)
    }

    func testDeliveryFailureIsGenericAndDoesNotToggle() {
        let fixture = makeFixture(frontmost: superApp, trusted: true)
        fixture.emitter.result = false

        fixture.router.handle(.navigation(.opencode, .right))

        XCTAssertEqual(fixture.emitter.calls, [.init(command: .toggleOpencodeSidePanel, identity: superApp)])
        XCTAssertEqual(fixture.toggler.toggleCount, 0)
        XCTAssertEqual(fixture.logs.messages, ["工作区导航按键发送失败"])
    }

    private func makeFixture(
        frontmost: ApplicationIdentity,
        trusted: Bool
    ) -> (
        router: WorkspaceCommandRouter,
        toggler: TogglerSpy,
        emitter: EmitterSpy,
        logs: RouterLogRecorder
    ) {
        let workspace = WorkspaceStub()
        workspace.frontmost = frontmost
        let toggler = TogglerSpy()
        toggler.selectedProfile = WorkspaceAppProfile(bundleIdentifier: frontmost.bundleIdentifier) ?? .codex
        let emitter = EmitterSpy()
        let logs = RouterLogRecorder()
        let router = WorkspaceCommandRouter(
            workspace: workspace,
            toggler: toggler,
            emitter: emitter,
            accessibility: AccessibilityTrustStub(isTrusted: trusted),
            log: { logs.messages.append($0) }
        )
        return (router, toggler, emitter, logs)
    }
}
