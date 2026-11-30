// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreText

/// Unciv AdvancedTab.addFontFamilySelect's mod fonts (AdvancedTab.kt:171-215): every entry of the mods folder that is a
/// directory with a `fonts` directory gives each of its .ttf / .otf files (the extension in any case - what both
/// java.awt.Font.createFont and Typeface.createFromFile read) as FontFamilyData("<file name> (<mod>)", "<file name>",
/// path). Chosen, the font is read from that file (DesktopFont / AndroidFont: `fontFamilyData.filePath != null`) - here
/// registered for the process with Core Text and used by its family name.
enum ModFonts {
    struct Entry: Equatable {
        /// FontFamilyData.localName, what the select box shows
        let label: String
        /// FontFamilyData.invariantName: the file name less its extension (FontFamilyData equality compares only it)
        let invariantName: String
        /// the file, relative to the mods folder (Unciv keeps the absolute path; an iOS app's container moves)
        let relativePath: String
    }
    static let supportedExtensions: Set<String> = ["ttf", "otf"]

    /// Unciv loadFonts' mod part: `Files.list(modsDir)`, each mod's `fonts` folder listed in turn (both in name order
    /// here - the JVM's listing order is the file system's)
    static func list() -> [Entry] {
        let fm = FileManager.default
        let mods = Ruleset.modsDirectory
        guard let names = try? fm.contentsOfDirectory(atPath: mods.path) else { return [] }
        var out: [Entry] = []
        for mod in names.sorted() {
            var isDir: ObjCBool = false
            let fonts = mods.appendingPathComponent(mod).appendingPathComponent("fonts")
            guard fm.fileExists(atPath: fonts.path, isDirectory: &isDir), isDir.boolValue,
                  let files = try? fm.contentsOfDirectory(atPath: fonts.path) else { continue }
            for file in files.sorted() where supportedExtensions.contains((file as NSString).pathExtension.lowercased()) {
                let name = (file as NSString).deletingPathExtension
                out.append(Entry(label: "\(name) (\(mod))", invariantName: name, relativePath: "\(mod)/fonts/\(file)"))
            }
        }
        return out
    }

    private static var registered: [String: String] = [:]
    /// The family name of a mod's font file, the file registered with Core Text for this process first (once). Nil when the
    /// file is gone or holds no font.
    static func familyName(registering relativePath: String) -> String? {
        if let f = registered[relativePath] { return f }
        let url = Ruleset.modsDirectory.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let family = descriptors.first.flatMap({ CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }) else { return nil }
        var error: Unmanaged<CFError>?
        // a file registered before (another launch of the select box) answers "already registered", which changes nothing;
        // any other failure leaves the font unusable, so the family is not recorded
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0
            guard code == CTFontManagerError.alreadyRegistered.rawValue else { return nil }
        }
        registered[relativePath] = family
        return family
    }
}
