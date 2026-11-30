// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

/// Unciv's F1-F12 bindings (Civilopedia, the overview pages, Social Policies, Technology Tree, Victory status, Quick
/// Save / Quick Load): named as the bindings store them, for KeyDispatcher.
@MainActor
enum FunctionKeys {
    /// Unciv Input.Keys.F1..F12 → the KeySpec name the bindings store ("F1".."F12").
    static let names: [UIKeyboardHIDUsage: String] = [
        .keyboardF1: "F1", .keyboardF2: "F2", .keyboardF3: "F3", .keyboardF4: "F4", .keyboardF5: "F5", .keyboardF6: "F6",
        .keyboardF7: "F7", .keyboardF8: "F8", .keyboardF9: "F9", .keyboardF10: "F10", .keyboardF11: "F11", .keyboardF12: "F12",
    ]
}

/// The application object (NSPrincipalClass in Info.plist): it sees every key press before it is dispatched, and hands
/// it to KeyDispatcher - Unciv's one KeyShortcutListener. A key the dispatcher takes is not delivered to UIKit, nor is
/// its release; any other goes on unchanged (text fields, the system's own keys).
@objc(EpochsApplication)
final class EpochsApplication: UIApplication {
    private var swallowed: Set<UIKeyboardHIDUsage> = []
    override func sendEvent(_ event: UIEvent) {
        if let presses = event as? UIPressesEvent {
            var taken = false
            for press in presses.allPresses {
                guard let key = press.key else { continue }
                if press.phase == .began {
                    if KeyDispatcher.keyDown(code: key.keyCode, characters: key.characters,
                                             charactersIgnoringModifiers: key.charactersIgnoringModifiers, flags: key.modifierFlags) {
                        swallowed.insert(key.keyCode); taken = true
                    }
                } else if press.phase == .ended || press.phase == .cancelled, swallowed.remove(key.keyCode) != nil {
                    taken = true
                }
            }
            if taken { return }
        }
        super.sendEvent(event)
    }
}
