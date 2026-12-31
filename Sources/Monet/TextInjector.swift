import AppKit
import ApplicationServices

@MainActor
final class TextInjector {
    private static let plainKeys: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5,
        "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        " ": 49, "`": 50
    ]
    private static let shiftedPunctuation: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5",
        "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\",
        ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`"
    ]

    private var targetPID: pid_t?
    private var targetElement: AXUIElement?
    private var insertionLocation: CFIndex?
    private var replacementLength: CFIndex = 0
    private var didAttemptDeferredCapture = false
    private var lastExternalPID: pid_t?
    private var targetIsTerminal = false
    private var partial = ""
    private var activationObserver: NSObjectProtocol?

    init() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                application.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            Task { @MainActor in self?.lastExternalPID = application.processIdentifier }
        }
    }

    func begin() {
        partial = ""
        targetElement = nil
        insertionLocation = nil
        replacementLength = 0
        didAttemptDeferredCapture = false
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        targetPID = (frontmost != nil && frontmost != ownPID) ? frontmost : lastExternalPID
        targetIsTerminal = false
        if let targetPID, let application = NSRunningApplication(processIdentifier: targetPID) {
            let bundle = application.bundleIdentifier?.lowercased() ?? ""
            let name = application.localizedName?.lowercased() ?? ""
            let terminalIdentifiers = [
                "com.apple.terminal",
                "com.googlecode.iterm2",
                "dev.warp.warp-stable",
                "com.mitchellh.ghostty",
                "org.alacritty",
                "com.github.wez.wezterm",
                "net.kovidgoyal.kitty"
            ]
            targetIsTerminal = terminalIdentifiers.contains(bundle)
                || name.contains("terminal")
                || name.contains("iterm")
                || name.contains("warp")
                || name.contains("ghostty")
                || name.contains("wezterm")
                || name.contains("alacritty")
                || name.contains("kitty")
            AppLogger.log(
                "input target captured; pid=\(targetPID) app=\(application.localizedName ?? "unknown") bundle=\(bundle) terminal=\(targetIsTerminal)"
            )
        }
    }

    func updatePartial(_ newValue: String) {
        let cleaned = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned != partial else { return }

        // Capture after the first ASR result, when Control + Fn has been released.
        // During flagsChanged handling, some apps temporarily report no focused AX element.
        if targetElement == nil && !didAttemptDeferredCapture {
            didAttemptDeferredCapture = true
            captureFocusedTextElement()
        }

        if !targetIsTerminal && replaceUsingAccessibility(with: cleaned) {
            partial = cleaned
            AppLogger.log("live text inserted via Accessibility; chars=\(cleaned.count)")
            return
        }

        let oldCharacters = Array(partial)
        let newCharacters = Array(cleaned)
        var prefixCount = 0
        while prefixCount < min(oldCharacters.count, newCharacters.count),
              oldCharacters[prefixCount] == newCharacters[prefixCount] {
            prefixCount += 1
        }

        let removedCount = oldCharacters.count - prefixCount
        let addedText = String(newCharacters.dropFirst(prefixCount))
        if targetIsTerminal {
            sendBackspaces(removedCount, to: targetPID)
            pasteIntoTerminal(addedText)
            AppLogger.log("live text inserted via terminal paste; chars=\(cleaned.count)")
        } else {
            sendBackspaces(removedCount)
            sendText(addedText)
            AppLogger.log("live text inserted via keyboard fallback; chars=\(cleaned.count)")
        }
        partial = cleaned
    }

    func complete(_ finalValue: String) {
        updatePartial(finalValue)
        if !partial.isEmpty {
            appendSpace()
        }
        partial = ""
    }

    func finish() {
        if !partial.isEmpty {
            appendSpace()
        }
        partial = ""
        targetPID = nil
        targetElement = nil
        insertionLocation = nil
        replacementLength = 0
        targetIsTerminal = false
    }

    private func captureFocusedTextElement() {
        guard let targetPID else {
            AppLogger.log("no target process available; using active keyboard fallback")
            return
        }
        let roots = [
            AXUIElementCreateApplication(targetPID),
            AXUIElementCreateSystemWide()
        ]
        var focusedValue: CFTypeRef?
        var focusedResult: AXError = .noValue
        for root in roots {
            focusedValue = nil
            focusedResult = AXUIElementCopyAttributeValue(
                root,
                kAXFocusedUIElementAttribute as CFString,
                &focusedValue
            )
            if focusedResult == .success, focusedValue != nil { break }
        }
        guard focusedResult == .success, let focusedValue else {
            AppLogger.log(
                "focused text element unavailable after key release for pid=\(targetPID), axError=\(focusedResult.rawValue); using active keyboard fallback"
            )
            return
        }

        let element = focusedValue as! AXUIElement
        var rangeValue: CFTypeRef?
        let rangeResult = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeValue
        )
        guard rangeResult == .success,
              let rangeValue,
              CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else {
            AppLogger.log("focused element has no editable text range; using keyboard fallback")
            return
        }

        let axRange = unsafeDowncast(rangeValue, to: AXValue.self)
        var range = CFRange()
        guard AXValueGetValue(axRange, .cfRange, &range) else {
            AppLogger.log("focused text range could not be read; using keyboard fallback")
            return
        }

        targetElement = element
        insertionLocation = range.location
        replacementLength = range.length
        AppLogger.log("focused text element captured; location=\(range.location) selection=\(range.length)")
    }

    private func replaceUsingAccessibility(with text: String) -> Bool {
        guard let targetElement, let insertionLocation else { return false }
        var range = CFRange(location: insertionLocation, length: replacementLength)
        guard let rangeValue = AXValueCreate(.cfRange, &range) else { return false }

        let selectResult = AXUIElementSetAttributeValue(
            targetElement,
            kAXSelectedTextRangeAttribute as CFString,
            rangeValue
        )
        guard selectResult == .success else {
            disableAccessibilityInsertion(reason: "set range failed: \(selectResult.rawValue)")
            return false
        }

        let insertResult = AXUIElementSetAttributeValue(
            targetElement,
            kAXSelectedTextAttribute as CFString,
            text as CFString
        )
        guard insertResult == .success else {
            disableAccessibilityInsertion(reason: "set selected text failed: \(insertResult.rawValue)")
            return false
        }

        replacementLength = text.utf16.count
        return true
    }

    private func appendSpace() {
        if let targetElement, let insertionLocation {
            let endLocation = insertionLocation + replacementLength
            var range = CFRange(location: endLocation, length: 0)
            if let rangeValue = AXValueCreate(.cfRange, &range),
               AXUIElementSetAttributeValue(
                   targetElement,
                   kAXSelectedTextRangeAttribute as CFString,
                   rangeValue
               ) == .success,
               AXUIElementSetAttributeValue(
                   targetElement,
                   kAXSelectedTextAttribute as CFString,
                   " " as CFString
               ) == .success {
                self.insertionLocation = endLocation + 1
                replacementLength = 0
                return
            }
            disableAccessibilityInsertion(reason: "append space failed")
        }
        if targetIsTerminal {
            pasteIntoTerminal(" ")
        } else {
            sendText(" ")
        }
    }

    private func disableAccessibilityInsertion(reason: String) {
        AppLogger.log("Accessibility insertion disabled: \(reason); using keyboard fallback")
        targetElement = nil
        insertionLocation = nil
        replacementLength = 0
    }

    private func sendBackspaces(_ count: Int, to destinationPID: pid_t? = nil) {
        guard count > 0 else { return }
        for _ in 0..<count {
            postKeyboardEvent(keyCode: 51, keyDown: true, destinationPID: destinationPID)
            postKeyboardEvent(keyCode: 51, keyDown: false, destinationPID: destinationPID)
        }
    }

    private func pasteIntoTerminal(_ text: String) {
        guard !text.isEmpty, let targetPID else { return }
        let pasteboard = NSPasteboard.general
        let snapshot: [NSPasteboardItem] = pasteboard.pasteboardItems?.map { original in
            let copy = NSPasteboardItem()
            for type in original.types {
                if let data = original.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        } ?? []

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let injectedChangeCount = pasteboard.changeCount
        postKeyboardEvent(
            keyCode: 9,
            keyDown: true,
            flags: .maskCommand,
            destinationPID: targetPID
        )
        postKeyboardEvent(
            keyCode: 9,
            keyDown: false,
            flags: .maskCommand,
            destinationPID: targetPID
        )

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            // Do not overwrite something the user copied after dictation pasted.
            guard pasteboard.changeCount == injectedChangeCount else { return }
            pasteboard.clearContents()
            if !snapshot.isEmpty {
                pasteboard.writeObjects(snapshot)
            }
        }
    }

    private func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        for character in text {
            if let key = physicalKey(for: character) {
                postKeyboardEvent(keyCode: key.code, keyDown: true, flags: key.flags)
                postKeyboardEvent(keyCode: key.code, keyDown: false, flags: key.flags)
            } else {
                // Retain Unicode support for an occasional character outside the
                // English keyboard map. Normal dictation uses physical events so
                // raw-mode terminal TUIs receive the same bytes as real typing.
                postUnicode(String(character))
            }
        }
    }

    private func physicalKey(for character: Character) -> (code: CGKeyCode, flags: CGEventFlags)? {
        if let code = Self.plainKeys[character] {
            return (code, [])
        }
        if let base = Self.shiftedPunctuation[character], let code = Self.plainKeys[base] {
            return (code, .maskShift)
        }

        let string = String(character)
        let lower = string.lowercased()
        if string != lower, let base = lower.first, let code = Self.plainKeys[base] {
            return (code, .maskShift)
        }
        return nil
    }

    private func postUnicode(_ text: String) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
        else { return }

        let units = Array(text.utf16)
        units.withUnsafeBufferPointer { buffer in
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
        }
        post(down)
        post(up)
    }

    private func postKeyboardEvent(
        keyCode: CGKeyCode,
        keyDown: Bool,
        flags: CGEventFlags = [],
        destinationPID: pid_t? = nil
    ) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else { return }
        event.flags = flags
        if let destinationPID {
            event.postToPid(destinationPID)
        } else {
            post(event)
        }
    }

    private func post(_ event: CGEvent) {
        // Post through the active HID stream so the focused control commits the
        // event immediately. postToPid can remain queued in Electron/WebKit apps
        // until their next native keyboard event.
        event.post(tap: .cghidEventTap)
    }
}
