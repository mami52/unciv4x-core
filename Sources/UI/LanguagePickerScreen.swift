// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv LanguagePickerScreen: shown once on the first launch — every language of the completion table in LanguageTable order,
/// the system language preselected (chosenLanguage = LocaleCode.getSystemLanguage()); with no supported system language nothing is
/// selected and "Pick language" stays disabled until a row is tapped (rightSideButton is only enabled by onChoice).
struct LanguagePickerScreen: View {
    let onDone: () -> Void
    @State private var chosen: String = L10n.systemLanguage ?? ""

    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: "epochs.languagePicked") && L10n.override == nil }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea().bleedIntoCutout()
            VStack(spacing: 10) {
                // Unciv LanguagePickerScreen is a PickerScreen with no title over the language tables
                LanguageDisclaimer().padding(.horizontal, 20).padding(.top, 12)   // Unciv LanguageTable translationDisclaimer
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(L10n.languageTables(), id: \.language) { row in
                            let lang = row.language
                            Button { chosen = lang } label: {
                                HStack {
                                    Image(systemName: chosen == lang ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.gold)
                                    LanguageRowLabel(language: lang, percent: row.percent)
                                    Spacer()
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(chosen == lang ? Theme.panelLight : Theme.panelDark))
                            }.buttonStyle(.uncivPlain)
                        }
                    }.padding(.horizontal, 20)
                }
                Button(L("Pick language")) {
                    L10n.override = chosen
                    GameEvents.post(.languageChanged(chosen, source: "first_launch"))
                    SettingsStore.set(true, forKey: "epochs.languagePicked")
                    onDone()
                }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(chosen.isEmpty).padding(.bottom, 12)
            }
        }
        .foregroundStyle(Theme.cream)
    }
}

/// Unciv 5.0.1 (4c2f855e7) LanguageTable: the language's own name (LocaleCode.endonym) with the completion percentage -
/// `"$endonym ({${percentComplete.toDisplayString()}}%)".toLabel()` - over its English name in a dimmer second line
/// (`"$englishExonym{}".toLabel(Color.LIGHT_GRAY)`); a language with no LocaleCode entry, or whose endonym is its file
/// name (English, Afrikaans, Esperanto, Filipino), keeps the single line `"$englishExonym ({percent}%)"`. The curly
/// brackets send only the percentage through tr(); the names stay as they are. Shared by the first-launch picker and
/// the options' language page.
struct LanguageRowLabel: View {
    let language: String
    let percent: CompletionPercentage
    var body: some View {
        let englishExonym = language.replacingOccurrences(of: "_", with: " ")
        let endonym = LocaleCode.find(language).map(\.endonym).flatMap { $0 != language ? $0 : nil }
        VStack(alignment: .leading, spacing: 2) {
            Text(L("\(endonym ?? englishExonym) ({\(percent.displayString)}%)")).font(Theme.body)
            if endonym != nil { Text(L("\(englishExonym){}")).font(Theme.caption).foregroundStyle(Theme.creamDim) }
        }
    }
}

/// Unciv LoadingScreen / LoadingPopup: the previous screen stays visible; after a second a "Loading..." popup appears on top.
struct LoadingOverlay: View {
    let active: Bool
    @State private var visible = false
    var body: some View {
        ZStack {
            if active && visible {
                Color.black.opacity(0.35).ignoresSafeArea().bleedIntoCutout()
                Panel(highlighted: true) { HStack(spacing: 10) { ProgressView().tint(Theme.gold); Text(L("Loading...")).font(Theme.heading(16)).foregroundStyle(Theme.gold) } }
            }
        }
        .allowsHitTesting(active)
        .onAppear { if active { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if active { visible = true } } } }
        .onChange(of: active) { _, on in
            if on { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if active { visible = true } } } else { visible = false }
        }
    }
}

/// Unciv LanguageTable.addLanguageTables: the translation disclaimer, linking to the Unciv translating wiki page.
struct LanguageDisclaimer: View {
    var body: some View {
        Link(destination: URL(string: "https://yairm210.github.io/Unciv/Translating/Translating/")!) {
            Text(L("Please note that translations are a community-based work in progress and are INCOMPLETE! The percentage shown is how much of the language is translated in-game. If you want to help translating the game into your language, click here.")).font(Theme.small).foregroundStyle(Theme.creamDim).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}
