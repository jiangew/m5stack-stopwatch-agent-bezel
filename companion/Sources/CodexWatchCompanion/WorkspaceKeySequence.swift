import Carbon
import CoreGraphics

enum WorkspaceKeySequence {
    static func strokes(for command: WorkspaceNavigationCommand, controlHeld: Bool) -> [ProcessKeyStroke] {
        func key(_ code: Int, _ down: Bool, _ flags: CGEventFlags) -> ProcessKeyStroke {
            ProcessKeyStroke(keyCode: CGKeyCode(code), keyDown: down, flags: flags)
        }
        switch command {
        case .confirmHermesSelection:
            return controlHeld ? [key(kVK_Control, false, [])] : []
        case .previousDeepseekThread, .nextDeepseekThread, .toggleDeepseekView:
            let code = command == .previousDeepseekThread ? kVK_UpArrow
                : command == .nextDeepseekThread ? kVK_DownArrow : kVK_RightArrow
            // Deepseek's plugin uses complete chords, never Hermes' held Control.
            let flags: CGEventFlags = [.maskControl, .maskAlternate]
            return [key(kVK_Control,true,.maskControl),key(kVK_Option,true,flags),
                    key(code,true,flags),key(code,false,flags),
                    key(kVK_Option,false,.maskControl),key(kVK_Control,false,[])]
        case .previousOpencodeSession, .nextOpencodeSession:
            // OpenCode Desktop 2.4.5 binds session.previous/next to Option+Up/Down.
            let code = command == .previousOpencodeSession ? kVK_UpArrow : kVK_DownArrow
            let flags: CGEventFlags = [.maskAlternate]
            return [key(kVK_Option,true,flags),key(code,true,flags),
                    key(code,false,flags),key(kVK_Option,false,[])]
        case .toggleOpencodeSidePanel:
            // OpenCode Desktop 2.4.5 binds the side-region toggle to Command+Shift+Y.
            let flags: CGEventFlags = [.maskCommand, .maskShift]
            return [key(kVK_Command,true,.maskCommand),key(kVK_Shift,true,flags),
                    key(kVK_ANSI_Y,true,flags),key(kVK_ANSI_Y,false,flags),
                    key(kVK_Shift,false,.maskCommand),key(kVK_Command,false,[])]
        case .previousHermesTab, .nextHermesTab:
            var result = controlHeld ? [] : [key(kVK_Control,true,.maskControl)]
            let previous = command == .previousHermesTab
            let flags: CGEventFlags = previous ? [.maskControl,.maskShift] : [.maskControl]
            if previous { result.append(key(kVK_Shift,true,flags)) }
            result += [key(kVK_Tab,true,flags),key(kVK_Tab,false,flags)]
            if previous { result.append(key(kVK_Shift,false,.maskControl)) }
            return result
        }
    }

    static func releases(held: [CGKeyCode]) -> [ProcessKeyStroke] {
        var flags: CGEventFlags = []
        let modifiers: [(CGKeyCode, CGEventFlags)] = [(CGKeyCode(kVK_Command),.maskCommand),
            (CGKeyCode(kVK_Control),.maskControl), (CGKeyCode(kVK_Option),.maskAlternate),
            (CGKeyCode(kVK_Shift),.maskShift)]
        for (key, flag) in modifiers where held.contains(key) { flags.insert(flag) }
        return held.reversed().map { key in
            if let flag = modifiers.first(where: { $0.0 == key })?.1 { flags.remove(flag) }
            return ProcessKeyStroke(keyCode:key,keyDown:false,flags:flags)
        }
    }
}
