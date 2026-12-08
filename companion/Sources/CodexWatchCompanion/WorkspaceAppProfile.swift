import Foundation

enum WorkspaceAppProfile: CaseIterable {
    case codex, deepseek, `opencode`, hermes

    // Notification/profile compatibility still includes Hermes; the watch's
    // independently selectable desktops are deliberately narrower.
    static let selectableDesktops: [Self] = [.codex, .deepseek, .opencode]

    /// The bundle identifier used to launch a missing application.
    /// OpenCode Desktop; it has no legacy bundle identifier.
    var bundleIdentifier: String {
        switch self {
        case .codex: return "com.openai.codex"
        case .deepseek: return "com.deepseek.dsh"
        case .opencode: return "ai.opencode.desktop"
        case .hermes: return "com.nousresearch.hermes"
        }
    }

    var acceptedBundleIdentifiers: [String] {
        switch self {
        case .codex:
            return ["com.openai.codex"]
        case .deepseek:
            return ["com.deepseek.dsh"]
        case .opencode:
            return ["ai.opencode.desktop"]
        case .hermes:
            return ["com.nousresearch.hermes"]
        }
    }

    func matches(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return acceptedBundleIdentifiers.contains(bundleIdentifier)
    }

    init?(bundleIdentifier: String?) {
        guard let profile = Self.allCases.first(where: { $0.matches(bundleIdentifier) }) else { return nil }
        self = profile
    }

    var next: Self {
        switch self {
        case .codex: return .deepseek
        case .deepseek: return .opencode
        case .opencode: return .hermes
        case .hermes: return .codex
        }
    }

    func command(for event: CompanionShortcutEvent) -> WorkspaceNavigationCommand? {
        switch (self, event) {
        case (.deepseek, .up): return .previousDeepseekThread
        case (.deepseek, .down): return .nextDeepseekThread
        case (.deepseek, .right): return .toggleDeepseekView
        case (.opencode, .up): return .previousOpencodeSession
        case (.opencode, .down): return .nextOpencodeSession
        case (.opencode, .right): return .toggleOpencodeSidePanel
        case (.hermes, .up): return .previousHermesTab
        case (.hermes, .down): return .nextHermesTab
        case (.hermes, .right): return .confirmHermesSelection
        default: return nil
        }
    }
}

enum WorkspaceNavigationCommand: Equatable {
    case previousOpencodeSession, nextOpencodeSession, toggleOpencodeSidePanel
    case previousDeepseekThread, nextDeepseekThread, toggleDeepseekView
    case previousHermesTab, nextHermesTab, confirmHermesSelection

    var profile: WorkspaceAppProfile {
        switch self {
        case .previousOpencodeSession, .nextOpencodeSession, .toggleOpencodeSidePanel: return .opencode
        case .previousDeepseekThread, .nextDeepseekThread, .toggleDeepseekView: return .deepseek
        case .previousHermesTab, .nextHermesTab, .confirmHermesSelection: return .hermes
        }
    }
}
