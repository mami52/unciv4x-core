// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

/// A key as Unciv's KeyShortcutListener reads it (KeyCharAndCode): the key itself, and Ctrl only on a letter -
/// `if (isControlKeyPressed) ctrlFromCode(code) else KeyCharAndCode(code)`, where ctrlFromCode keeps Ctrl for a letter
/// alone (KeyCharAndCode.kt:71-75). Shift, Alt and Cmd are not part of it. The key is named as KeySpec stores it.
struct KeyStroke: Hashable, CustomStringConvertible {
    let key: String
    let ctrl: Bool
    init(key: String, ctrl: Bool) {
        let k = key.count == 1 ? key.lowercased() : key
        self.key = k
        self.ctrl = ctrl && KeyStroke.isLetter(k)
    }
    init(_ spec: KeySpec) { self.init(key: spec.key, ctrl: spec.mods.contains(.control)) }
    static func isLetter(_ k: String) -> Bool { k.count == 1 && k.unicodeScalars.allSatisfy { ("a"..."z").contains($0) } }
    var description: String { (ctrl ? "ctrl:" : ":") + key }
    /// The KeySpec this stroke reads as (the form the Keys page stores)
    var spec: KeySpec { KeySpec(key, ctrl ? .control : []) }

    /// A SwiftUI KeyEquivalent named as KeySpec names keys
    static func name(_ k: KeyEquivalent) -> String {
        if let named = KeySpec.namedKeys.first(where: { $0.value == k })?.key { return named }
        return String(k.character).lowercased()
    }
}

/// Unciv's single KeyShortcutListener (BaseScreen: `stage.installShortcutDispatcher(globalShortcuts, ::createDispatcherVetoer)`):
/// every key a screen or a popup answers to is an entry here - put there by the view it belongs to (`onKey`, ActivationKey) -
/// and a key press is matched against all of them at once, in EpochsApplication.sendEvent, before UIKit sees it:
/// - only the entries on screen in the key window's topmost view controller take part: a sheet, cover or popup window
///   presented over a screen has the keys, the screen under it none (Unciv: a screen pushed over another has its own stage);
/// - while a popup is open (`keyPopup`, Unciv's activePopup - the last one opened) only the entries inside it take part
///   (KeyShortcutDispatcherVeto.createPopupBasedDispatcherVetoer: Skip for the globalShortcuts, SkipWithChildren for
///   every actor outside the popup);
/// - of the entries the key matches, only those of the highest priority run, all of them (KeyShortcutDispatcher.Resolver):
///   a binding the player changed has priority 1, one on its default key and a fixed key (ESC, RETURN, SPACE...) 0
///   (KeyShortcut.getRealPriority);
/// - nothing matches: the key's alternate - the character Shift makes ("+" for "="), as Unciv also matches a key by its
///   keycode and our bindings store characters (ESC and BACK, RETURN and NUMPAD_ENTER are one key here already).
/// Map panning is a listener of its own beside the dispatcher (Unciv KeyboardPanningListener): no popup vetoes it, a
/// text field and Ctrl do. A key a text field edits with (a character, Space, Backspace, the caret keys) still reaches
/// the field when an entry takes it - Unciv's TextField handles the key and the stage's listener sees it too.
@MainActor
enum KeyDispatcher {
    fileprivate static var entries: [KeyEntry] = []
    fileprivate static var scopes: [KeyPopupScope] = []
    fileprivate static var counter = 0
    /// The modifiers of the key being dispatched (the developer console's Alt word keys read Alt off it, as Unciv's
    /// `Gdx.input.isAltKeyPressed()`)
    static private(set) var currentFlags: UIKeyModifierFlags = []
    /// Unciv KeyCapturingButton: while a binding waits for its key every key goes to it and to nothing else
    /// (`event?.cancel()`); the Keys page sets it
    static var capture: ((KeyStroke) -> Void)?
    /// `KEYDISPATCH` lines for every key (the key probe's and the HID self-test's evidence)
    static var logging = false

    fileprivate static func nextOrder() -> Int { counter += 1; return counter }

    /// The key window's topmost presented view controller's view: the entries under it take part
    private static func liveRoot() -> UIView? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow), var vc = window.rootViewController else { return nil }
        while let p = vc.presentedViewController, !p.isBeingDismissed { vc = p }
        return vc.viewIfLoaded
    }
    fileprivate static func isLive(_ v: UIView?, under root: UIView) -> Bool {
        guard let v, v.window != nil, v.isDescendant(of: root) else { return false }
        var p: UIView? = v
        while let q = p, q !== root { if q.isHidden { return false }; p = q.superview }
        return true
    }

    /// The popup whose entries alone take part now (Unciv BaseScreen.activePopup: `popups.lastOrNull { it.isVisible }`)
    private static func activePopup(under root: UIView) -> KeyPopupScope? {
        scopes.filter { $0.active && isLive($0.anchor, under: root) }.max { $0.opened < $1.opened }
    }

    /// The entries that may answer a key now, in the order they were put on screen
    static func candidates() -> [KeyEntry] {
        guard let root = liveRoot() else { return [] }
        let popup = activePopup(under: root)
        return entries.filter { e in
            guard e.enabled, isLive(e.anchor, under: root) else { return false }
            if e.kind == .panning { return true }
            guard let popup else { return true }
            var s = e.scope
            while let c = s { if c === popup { return true }; s = c.parent }
            return false
        }.sorted { $0.order < $1.order }
    }

    /// Unciv KeyShortcutListener.activate: the matching entries of the highest priority, run in order. Returns how many
    /// ran and whether one of them owns a text-editing key (`textKey`, the developer console's word keys).
    @discardableResult
    static func activate(_ stroke: KeyStroke, textFocused: Bool = false) -> (ran: Int, textKeyTaken: Bool) {
        let all = candidates()
        var ran = 0, textKeyTaken = false
        // Unciv KeyboardPanningListener: `if (event.target is TextField) return false`, nor with Ctrl held
        if !textFocused && !stroke.ctrl {
            for e in all where e.kind == .panning && e.stroke() == stroke { e.run(); ran += 1 }
        }
        var best = Int.min
        var picked: [KeyEntry] = []
        for e in all where e.kind == .shortcut && e.stroke() == stroke {
            let p = e.priority
            if p < best { continue }
            if p > best { best = p; picked.removeAll() }
            picked.append(e)
        }
        for e in picked { if e.run() && e.textKey { textKeyTaken = true } }
        return (ran + picked.count, textKeyTaken)
    }

    /// A UIKit key name for the HID usage, as KeySpec stores it; nil for a modifier key or one only its character names
    static func name(of code: UIKeyboardHIDUsage) -> String? {
        switch code {
        case .keyboardEscape: return "Esc"
        case .keyboardReturnOrEnter, .keypadEnter, .keyboardReturn: return "Return"
        case .keyboardSpacebar: return "Space"
        case .keyboardTab: return "Tab"
        case .keyboardDeleteOrBackspace: return "Delete"
        case .keyboardDeleteForward: return "Del"
        case .keyboardHome: return "Home"
        case .keyboardEnd: return "End"
        case .keyboardPageUp: return "PgUp"
        case .keyboardPageDown: return "PgDn"
        case .keyboardLeftArrow: return "←"
        case .keyboardRightArrow: return "→"
        case .keyboardUpArrow: return "↑"
        case .keyboardDownArrow: return "↓"
        case .keypadPlus: return "+"
        case .keypadHyphen: return "-"
        default: return FunctionKeys.names[code]
        }
    }
    static func isModifier(_ code: UIKeyboardHIDUsage) -> Bool {
        [.keyboardLeftControl, .keyboardRightControl, .keyboardLeftShift, .keyboardRightShift, .keyboardLeftAlt,
         .keyboardRightAlt, .keyboardLeftGUI, .keyboardRightGUI, .keyboardCapsLock].contains(code)
    }
    /// Keys a focused text field edits with: what it types, and the caret and deletion keys
    private static func editsText(_ key: String, ctrl: Bool) -> Bool {
        if ctrl { return false }
        return key.count == 1 || ["Space", "Delete", "Del", "←", "→", "Home", "End"].contains(key)
    }
    private static var firstResponderFound: UIResponder?
    private static func textInputFocused() -> Bool {
        firstResponderFound = nil
        UIApplication.shared.sendAction(#selector(UIResponder.epochsReportFirstResponder), to: nil, from: nil, for: nil)
        defer { firstResponderFound = nil }
        guard let r = firstResponderFound else { return false }
        if let f = r as? UITextField { return f.isEnabled }
        if let t = r as? UITextView { return t.isEditable }
        return r is UIKeyInput
    }
    fileprivate static func reportFirstResponder(_ r: UIResponder) { firstResponderFound = r }
    /// The text field being edited, if one is (the developer console's word keys work on it)
    static func focusedTextField() -> UITextField? {
        firstResponderFound = nil
        UIApplication.shared.sendAction(#selector(UIResponder.epochsReportFirstResponder), to: nil, from: nil, for: nil)
        defer { firstResponderFound = nil }
        return firstResponderFound as? UITextField
    }

    /// A key pressed on the hardware keyboard (EpochsApplication.sendEvent): true when it is taken - UIKit then does not
    /// see it, nor its release.
    static func keyDown(code: UIKeyboardHIDUsage, characters: String, charactersIgnoringModifiers: String, flags: UIKeyModifierFlags) -> Bool {
        if isModifier(code) { return false }
        // Cmd is the system's (the app switcher, the iPad's own shortcuts); Unciv has no Cmd
        if flags.contains(.command) { return false }
        let ctrl = flags.contains(.control)
        let primary = name(of: code) ?? (charactersIgnoringModifiers.count == 1 ? charactersIgnoringModifiers : nil)
        guard let primary else { return false }
        let stroke = KeyStroke(key: primary, ctrl: ctrl)
        if let capture { capture(stroke); log("capture \(stroke)"); return true }
        currentFlags = flags
        defer { currentFlags = [] }
        let textFocused = textInputFocused()
        var result = activate(stroke, textFocused: textFocused)
        var used = stroke
        if result.ran == 0, name(of: code) == nil, characters.count == 1, characters.lowercased() != primary.lowercased() {
            used = KeyStroke(key: characters, ctrl: ctrl)
            result = activate(used, textFocused: textFocused)
        }
        let taken = result.ran > 0 && (!textFocused || !editsText(used.key, ctrl: used.ctrl) || result.textKeyTaken)
        log("\(used) ran=\(result.ran) taken=\(taken) text=\(textFocused)")
        return taken
    }
    private static func log(_ s: String) { if logging { print("KEYDISPATCH " + s); fflush(stdout) } }

    /// The key probe's press: the stroke dispatched as a hardware key would be, without UIKit
    static func press(_ stroke: KeyStroke) -> Int { activate(stroke).ran }
    /// The self-test's press: the stroke through keyDown as EpochsApplication.sendEvent hands it a key - the HID usage of a
    /// named key, the character of any other - so the naming, Cmd, capture and the focused text field take part as well
    @discardableResult
    static func simulateKeyDown(_ stroke: KeyStroke) -> Bool {
        let codes: [UIKeyboardHIDUsage] = [.keyboardEscape, .keyboardReturnOrEnter, .keyboardSpacebar, .keyboardTab,
            .keyboardDeleteOrBackspace, .keyboardDeleteForward, .keyboardHome, .keyboardEnd, .keyboardPageUp, .keyboardPageDown,
            .keyboardLeftArrow, .keyboardRightArrow, .keyboardUpArrow, .keyboardDownArrow] + FunctionKeys.names.keys
        let code = codes.first { name(of: $0) == stroke.key } ?? UIKeyboardHIDUsage(rawValue: 0)!
        let chars = name(of: code) == nil ? stroke.key : ""
        return keyDown(code: code, characters: chars, charactersIgnoringModifiers: chars, flags: stroke.ctrl ? .control : [])
    }
}

extension UIResponder {
    @objc fileprivate func epochsReportFirstResponder() { KeyDispatcher.reportFirstResponder(self) }
}

/// One key a view answers to (Unciv: an entry in an actor's keyShortcuts, or in the screen's globalShortcuts)
@MainActor
final class KeyEntry {
    enum Kind { case shortcut, panning }
    fileprivate weak var anchor: UIView?
    fileprivate weak var scope: KeyPopupScope?
    var kind = Kind.shortcut
    /// a KeyboardBinding by name: its key now, and the priority of a changed binding
    var binding: String?
    /// a fixed key no binding names (KeyCharAndCode.BACK, RETURN, SPACE, a letter)
    var fixed: KeySpec?
    var enabled = true
    var sound: ButtonSound = .silent
    /// true: the entry owns a text-editing key and says by its result whether it took it
    var textKey = false
    var action: () -> Bool = { true }
    fileprivate var order = 0

    fileprivate func stroke() -> KeyStroke? {
        if let binding {
            let spec = KeyBindings.spec(binding)
            return spec.isUnassigned ? nil : KeyStroke(spec)
        }
        return fixed.map(KeyStroke.init)
    }
    /// Unciv KeyShortcut.getRealPriority: 1, less one for a binding on its default key; a fixed key 0
    fileprivate var priority: Int {
        guard let binding else { return 0 }
        return KeyBindings.isChanged(binding) ? 1 : 0
    }
    /// The entry's sound, as ActivationActionMap.activate plays the actor's UncivSound before its action
    @discardableResult fileprivate func run() -> Bool {
        if sound != .silent { Audio.shared.playButton(sound) }
        return action()
    }
}

/// A popup (Unciv Popup): while it is the last one opened, only the entries inside it answer
@MainActor
final class KeyPopupScope {
    fileprivate weak var parent: KeyPopupScope?
    fileprivate weak var anchor: UIView?
    fileprivate var opened = 0
    var active = true
}

private struct KeyPopupScopeKey: EnvironmentKey {
    static let defaultValue: KeyPopupScope? = nil
}
extension EnvironmentValues {
    var keyPopupScope: KeyPopupScope? {
        get { self[KeyPopupScopeKey.self] }
        set { self[KeyPopupScopeKey.self] = newValue }
    }
}

/// The UIView that puts an entry or a popup on screen: it is in the hierarchy exactly as long as its SwiftUI view is
private final class KeyAnchorView: UIView {
    var entry: KeyEntry?
    var scope: KeyPopupScope?
    override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError() }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        MainActor.assumeIsolated {
            if let entry {
                KeyDispatcher.entries.removeAll { $0 === entry }
                if window != nil { entry.order = KeyDispatcher.nextOrder(); KeyDispatcher.entries.append(entry) }
            }
            if let scope {
                KeyDispatcher.scopes.removeAll { $0 === scope }
                if window != nil { scope.opened = KeyDispatcher.nextOrder(); KeyDispatcher.scopes.append(scope) }
            }
        }
    }
}

private struct KeyEntryAnchor: UIViewRepresentable {
    let configure: (KeyEntry) -> Void
    let scope: KeyPopupScope?
    func makeUIView(context: Context) -> KeyAnchorView {
        let v = KeyAnchorView(frame: .zero)
        let e = KeyEntry(); e.anchor = v; v.entry = e
        return v
    }
    func updateUIView(_ v: KeyAnchorView, context: Context) {
        guard let e = v.entry else { return }
        e.scope = scope
        configure(e)
    }
    static func dismantleUIView(_ v: KeyAnchorView, coordinator: ()) {
        MainActor.assumeIsolated { if let e = v.entry { KeyDispatcher.entries.removeAll { $0 === e } } }
    }
}

private struct KeyScopeAnchor: UIViewRepresentable {
    let scope: KeyPopupScope
    func makeUIView(context: Context) -> KeyAnchorView {
        let v = KeyAnchorView(frame: .zero)
        scope.anchor = v; v.scope = scope
        return v
    }
    func updateUIView(_ v: KeyAnchorView, context: Context) {}
    static func dismantleUIView(_ v: KeyAnchorView, coordinator: ()) {
        MainActor.assumeIsolated { if let s = v.scope { KeyDispatcher.scopes.removeAll { $0 === s } } }
    }
}

/// A key on a view (see KeyDispatcher)
private struct KeyEntryModifier: ViewModifier {
    let configure: (KeyEntry) -> Void
    @Environment(\.keyPopupScope) private var scope
    /// an actor that is disabled answers no key (Unciv Actor.isActive: `isVisible && !isDisabled`)
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        let enabled = isEnabled
        content.background(KeyEntryAnchor(configure: { e in configure(e); e.enabled = e.enabled && enabled }, scope: scope)
            .frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

/// A popup whose keys alone answer while it is the last one open (see KeyDispatcher)
private struct KeyPopupModifier: ViewModifier {
    let active: Bool
    @Environment(\.keyPopupScope) private var parent
    @State private var scope = KeyPopupScope()
    func body(content: Content) -> some View {
        let s = scope
        s.parent = parent; s.active = active
        return content
            .environment(\.keyPopupScope, s)
            .background(KeyScopeAnchor(scope: s).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

extension View {
    /// A fixed key (no binding names it) on this view: `spec` nil adds nothing
    func onKey(_ spec: KeySpec?, enabled: Bool = true, sound: ButtonSound = .silent, perform action: @escaping () -> Void) -> some View {
        modifier(KeyEntryModifier { e in
            e.kind = .shortcut; e.binding = nil; e.fixed = spec; e.enabled = enabled && spec != nil; e.sound = sound; e.textKey = false
            e.action = { action(); return true }
        })
    }
    /// A KeyboardBinding on this view, by name: its key now; nil adds nothing
    func onKey(binding: String?, enabled: Bool = true, sound: ButtonSound = .silent, perform action: @escaping () -> Void) -> some View {
        modifier(KeyEntryModifier { e in
            e.kind = .shortcut; e.binding = binding; e.fixed = nil; e.enabled = enabled && binding != nil; e.sound = sound; e.textKey = false
            e.action = { action(); return true }
        })
    }
    /// A text-editing key the view handles itself: the action says whether it took it (false leaves it to the field)
    func onTextKey(_ spec: KeySpec, perform action: @escaping () -> Bool) -> some View {
        modifier(KeyEntryModifier { e in
            e.kind = .shortcut; e.binding = nil; e.fixed = spec; e.enabled = true; e.sound = .silent; e.textKey = true
            e.action = action
        })
    }
    /// Unciv KeyboardPanningListener's key (beside the dispatcher: no popup vetoes it)
    func onPanKey(binding: String, enabled: Bool = true, perform action: @escaping () -> Void) -> some View {
        modifier(KeyEntryModifier { e in
            e.kind = .panning; e.binding = binding; e.fixed = nil; e.enabled = enabled; e.sound = .silent; e.textKey = false
            e.action = { action(); return true }
        })
    }
    /// This view is a popup for the keys (Unciv Popup / activePopup); `active` false: it is not (an instance that does not
    /// carry the keys)
    func keyPopup(_ active: Bool = true) -> some View { modifier(KeyPopupModifier(active: active)) }
}
