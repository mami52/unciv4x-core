// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import GameController

/// Unciv DevConsolePopup: input line between the autocomplete button and the history buttons, coloured response label.
struct DevConsoleView: View {
    @ObservedObject var controller: GameController
    let onClose: () -> Void
    @State private var input = ""
    @State private var response: DevConsole.Response? = nil
    @State private var historyIndex = UserSettings.consoleCommandHistory.count
    /// Unciv DevConsolePopup: the "Keep open" checkbox, bound to GameSettings.keepConsoleOpen.
    @State private var keepOpen = UserSettings.keepConsoleOpen
    /// Unciv `civ remove` with "Keep open": the annihilation ConfirmPopup shown over the console
    @State private var annihilation: GameController.IdentifiedAnnihilation? = nil
    @FocusState private var focused: Bool

    /// Unciv DevConsolePopup.showHistory: the history as a list over the console
    @State private var showingHistory = false
    @State private var console: DevConsole? = nil
    /// StoreShots' `console` scene: the text to type, then "+tab" / "+run" / "+history"
    static var shotScript: String? = nil
    /// Unciv `LIME.lerp(OLIVE, 0.5f)`: the "Matching completions" colour
    private static let completionsColor = Color(red: (50 + 107) / 510, green: (205 + 142) / 510, blue: (50 + 35) / 510)

    var body: some View {
        let console = self.console ?? DevConsole(controller: controller)
        // "Use untranslated text here! The entire console, including messages, should stay English."
        ThemedSheet("Developer Console", subtitle: nil, onClose: onClose) {
            Panel {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Keep open", isOn: $keepOpen).tint(Theme.gold).font(Theme.body)
                        .onChange(of: keepOpen) { _, v in UserSettings.keepConsoleOpen = v }
                    // Unciv inputWrapper: the autocomplete button, the text field, the history buttons (whose long press
                    // - onRightClick, Longpress being its equivalent - shows the history)
                    // `if (!GUI.keyboardAvailable)`: the two buttons only without a hardware keyboard (Tab, Up and Down then)
                    let keyboard = GCKeyboard.coalesced != nil
                    HStack(spacing: 5) {
                        if !keyboard { Button { autocomplete(console) } label: {
                            Image(systemName: "arrow.right").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 44, height: 44).background(Circle().fill(Color(white: 0.25)))
                        }.buttonStyle(.uncivPlain) }
                        // `textField.maxLength = 1000` (DevConsolePopup.kt:51): typing or pasting stops at 1000 characters -
                        // clamped on the state itself, so the field shows the very text the command runs
                        TextField("", text: $input).onChange(of: input) { _, v in if v.count > 1000 { input = String(v.prefix(1000)) } }.textFieldStyle(.roundedBorder).font(.system(size: 14, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never).focused($focused)
                            .onSubmit { run(console) }
                        // each half takes the tap for its arrow and the long press for the circle (`.onTapGesture` then
                        // `.onLongPressGesture` on the same view - a long press on a parent of tap targets never fires)
                        if !keyboard { VStack(spacing: 0) {
                            Image(systemName: "chevron.up").frame(width: 44, height: 22).contentShape(Rectangle())
                                .onTapGesture { navigate(-1) }.onLongPressGesture { showHistory() }
                            Image(systemName: "chevron.down").frame(width: 44, height: 22).contentShape(Rectangle())
                                .onTapGesture { navigate(1) }.onLongPressGesture { showHistory() }
                        }
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .background(Circle().fill(Color(white: 0.25))) }
                    }
                    if let r = response, !(r.kind == .ok && r.message.isEmpty) {
                        Text(r.message).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(r.kind == .ok ? Theme.good : r.kind == .error ? Theme.danger : r.kind == .completions ? DevConsoleView.completionsColor : Theme.gold)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .overlay { if showingHistory { historyList } }
        .onAppear {
            if self.console == nil { self.console = console }
            focused = DevConsoleView.shotScript == nil   // a store shot without the on-screen keyboard over it
            if let script = DevConsoleView.shotScript {
                DevConsoleView.shotScript = nil
                let parts = script.components(separatedBy: "+")
                input = parts[0]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    for step in parts.dropFirst() {
                        switch step {
                        case "tab": autocomplete(console)
                        case "run": run(console)
                        case "history": showHistory()
                        default: break
                        }
                    }
                }
            }
        }
        // Unciv DevConsolePopup's keyShortcuts (DevConsolePopup.kt:64-73): BACK closes the popup, the text field's ENTER runs
        // (onSubmit), TAB autocompletes, Alt+Backspace / Alt+← / Alt+→ work on words (the text field's), UP / DOWN walk the
        // history - KeyDispatcher takes them before the text field would use Tab and the arrows itself. While the history
        // list (a Popup of its own) or the annihilation ConfirmPopup is open, those have the keys.
        .background {
            ZStack {
                Color.clear.onKey(KeySpec("Esc")) { onClose() }   // `keyShortcuts.add(KeyCharAndCode.BACK) { close() }`: no sound
                Color.clear.onKey(KeySpec("Tab")) { autocomplete(console) }
                Color.clear.onKey(KeySpec("↑")) { navigate(-1) }
                Color.clear.onKey(KeySpec("↓")) { navigate(1) }
                Color.clear.onTextKey(KeySpec("Delete")) { altWordKey(.delete) }
                Color.clear.onTextKey(KeySpec("←")) { altWordKey(.left) }
                Color.clear.onTextKey(KeySpec("→")) { altWordKey(.right) }
            }
            .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
        .confirmPopup(annihilation?.message ?? "", isPresented: Binding(get: { annihilation != nil }, set: { if !$0 { annihilation = nil } })) {
            Button(L("Cancel"), role: .cancel) {}   // Unciv ConfirmPopup's "Cancel" (the system's stays in English)
            Button(L(annihilation?.confirmText ?? "Yes"), role: .destructive) { if let a = annihilation { controller.confirmConsoleAction(a) }; annihilation = nil }
        }
    }

    /// Unciv showHistory's Popup: every entry a label - a tap puts it in the field and closes the list - scrolled to the
    /// newest; a tap behind closes it (clickBehindToClose), or with forbidPopupClickBehindToClose its Close button.
    private var historyList: some View {
        let history = UserSettings.consoleCommandHistory
        return ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { if !UserSettings.neverCloseByTapOutside { showingHistory = false } }
            Panel(padding: 16) {
                VStack(spacing: 10) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(Array(history.enumerated()), id: \.offset) { index, entry in
                                    Text(entry).font(Theme.body).foregroundStyle(Theme.cream).frame(maxWidth: .infinity).contentShape(Rectangle())
                                        .onTapGesture { historyIndex = index; navigate(0); showingHistory = false }
                                        .id(index)
                                }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(height: min(420, CGFloat(history.count) * 27))   // as tall as its entries (a Popup packs), then scrolling
                        .onAppear { proxy.scrollTo(history.count - 1, anchor: .bottom) }
                    }
                    // forbidPopupClickBehindToClose: addCloseButton(), BACK mapped; without it the list has no key, and as the
                    // activePopup it leaves the console none either
                    if UserSettings.neverCloseByTapOutside {
                        Button(L("Close")) { showingHistory = false }.buttonStyle(ThemedButtonStyle())
                            .modifier(ActivationKey(key: .escape) { showingHistory = false })
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(24)
        }
        .keyPopup()
    }

    private enum WordKey { case delete, left, right }
    /// Unciv onAltDelete / onAltRight / onAltLeft: with Alt held (`Gdx.input.isAltKeyPressed()`), after the text field
    /// has handled the key itself (the action runs on the next GL frame) - Backspace has deleted a character, an arrow has
    /// moved the cursor one place - the word: back to the last space (kept), to the next space or to the previous one.
    /// Without Alt the key is the field's alone.
    private func altWordKey(_ k: WordKey) -> Bool {
        guard KeyDispatcher.currentFlags.contains(.alternate), let field = KeyDispatcher.focusedTextField(),
              let range = field.selectedTextRange else { return false }
        var text = (field.text ?? "") as NSString
        var cursor = field.offset(from: field.beginningOfDocument, to: range.start)
        // the text field's own handling of the key first
        switch k {
        case .delete:
            if !range.isEmpty {
                let end = field.offset(from: field.beginningOfDocument, to: range.end)
                text = text.replacingCharacters(in: NSRange(location: cursor, length: end - cursor), with: "") as NSString
            } else if cursor > 0 {
                text = text.replacingCharacters(in: NSRange(location: cursor - 1, length: 1), with: "") as NSString; cursor -= 1
            }
        case .left: cursor = max(0, cursor - 1)
        case .right: cursor = min(text.length, cursor + 1)
        }
        // Kotlin lastIndexOf(' ', from) / indexOf(' ', from)
        func lastSpace(from i: Int) -> Int {
            guard i >= 0 else { return -1 }
            let r = text.range(of: " ", options: .backwards, range: NSRange(location: 0, length: min(i + 1, text.length)))
            return r.location == NSNotFound ? -1 : r.location
        }
        switch k {
        case .delete:
            let space = lastSpace(from: cursor - 1)
            if space == -1 { text = text.replacingCharacters(in: NSRange(location: 0, length: cursor), with: "") as NSString; cursor = 0 }
            else { text = text.replacingCharacters(in: NSRange(location: space + 1, length: cursor - space - 1), with: "") as NSString; cursor = space + 1 }
        case .right:
            let r = cursor < text.length ? text.range(of: " ", range: NSRange(location: cursor, length: text.length - cursor)) : NSRange(location: NSNotFound, length: 0)
            cursor = r.location == NSNotFound ? text.length : r.location
        case .left:
            let space = lastSpace(from: cursor - 1)
            cursor = space == -1 ? 0 : space
        }
        let newText = text as String, place = cursor
        if newText != input { input = newText }
        field.text = newText
        DispatchQueue.main.async {
            if let p = field.position(from: field.beginningOfDocument, offset: min(place, (field.text ?? "").utf16.count)) {
                field.selectedTextRange = field.textRange(from: p, to: p)
            }
        }
        return true
    }
    /// Unciv showHistory: nothing with an empty history
    private func showHistory() { if !UserSettings.consoleCommandHistory.isEmpty { showingHistory = true } }

    /// Unciv onAutocomplete: the last parameter as typed replaced (or the response label showing the error); the label
    /// cleared or listing the matches as getAutocompleteString left it
    private func autocomplete(_ console: DevConsole) {
        if let (remove, add) = console.autocomplete(input) { input = String(input.dropLast(remove)) + add }
        if let shown = console.autocompleteLabel { response = shown }
    }
    /// Unciv DevConsolePopup.onEnter: the command runs first; only a command that answers OK goes into the history,
    /// then the console closes (or, kept open, clears the line) without touching the response label. An error or a
    /// hint stays on screen with the line.
    private func run(_ console: DevConsole) {
        // the world screen's game is not changed while the next turn is being played on its clone (Unciv canChangeState)
        guard !controller.isProcessing else { response = .error(L("Working...")); return }
        let result = console.handle(input)
        guard result.kind == .ok else {
            if let line = console.textFieldReplacement { input = line }   // a deprecated unique's replacement (ConsoleTriggerAction.kt:93-101)
            response = result
            if console.historyRequested { showHistory() }   // `history`: hint("") and the list
            return
        }
        addHistory(input)
        // Unciv `civ remove` / `game remove-spectator`: its ConfirmPopup opens on the world screen, over a console that stays open
        if let a = controller.pendingAnnihilation {
            controller.pendingAnnihilation = nil
            if UserSettings.keepConsoleOpen { annihilation = a } else { controller.afterSheetDismiss { [controller] in controller.confirmAnnihilation = a } }
        }
        if !UserSettings.keepConsoleOpen { controller.showDevConsole = false } else { input = "" }
    }
    /// Unciv DevConsolePopup.addHistory: no blank lines, no repeat of the last entry (ignoring case); at 42 entries the
    /// case-insensitive copies of the line go first, then the oldest entry.
    private func addHistory(_ text: String) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        var history = UserSettings.consoleCommandHistory
        if let last = history.last, last.caseInsensitiveCompare(text) == .orderedSame { return }
        if history.count >= 42 {
            history.removeAll { $0.caseInsensitiveCompare(text) == .orderedSame }
            if history.count >= 42 { history.remove(at: 0) }
        }
        history.append(text)
        UserSettings.consoleCommandHistory = history
        historyIndex = history.count
    }
    private func navigate(_ delta: Int) {
        let h = UserSettings.consoleCommandHistory
        guard !h.isEmpty else { return }
        // Unciv navigateHistory: `(currentHistoryEntry + delta).coerceIn(history.indices)` - never past either end
        historyIndex = min(h.count - 1, max(0, historyIndex + delta))
        input = h[historyIndex]
    }
}
