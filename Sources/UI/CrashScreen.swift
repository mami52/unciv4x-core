// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv CrashScreen (ui/crashhandling/CrashScreen.kt:128-229), on the launch after a crash (CrashReport) and in the
/// running app for the Debug page's "* Crash Unciv! *" (CrashReport.handleUncaught): the title,
/// the report in a framed scroll pane (at most 70% of the width and half the height, at least a fifth of the height),
/// the two instruction lines, and the buttons - Copy, Open Issue Tracker, Close - side by side in that order.
///
/// Unciv's last button is "Close Unciv" (Gdx.app.exit()): its screen replaces the crashed game. Ours comes up on a new
/// launch that has nothing wrong with it, and an iOS app does not quit itself, so the button is Unciv's "Close" and the
/// launch goes on to the main menu - from the running app, after the game's autosave that Unciv's exit makes
/// (UncivGame.pause, RootView.closeCrashScreen). "Open Issue Tracker" opens the support page (SupportContact - where Unciv 4X sends
/// a player who needs help, as for the "can't be loaded" popup) and asks for the copy first, as Unciv's does.
struct CrashScreen: View {
    let report: CrashReport.Report
    let onClose: () -> Void
    /// Unciv CrashScreen.copied
    @State private var copied = false
    /// Unciv CrashScreen.fullText, `by lazy`: made on the first Copy (the save is read then)
    @State private var fullText: String? = nil
    @State private var toast: String? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.background.ignoresSafeArea().bleedIntoCutout()
                VStack(spacing: 0) {
                    // makeTitleLabel: heading size, wrapped, centred, the stage's width
                    Text(L("An unrecoverable error has occurred in Unciv:"))
                        .font(Theme.title(22)).foregroundStyle(Theme.gold)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        .padding(.bottom, 15)
                    // makeErrorScroll: the displayed text (not the save's data) at font size 15, in an AutoScrollPane with
                    // a border
                    ScrollView([.vertical, .horizontal]) {
                        Text(report.displayed)
                            .font(.system(size: 11 * Theme.fontScale, design: .monospaced)).foregroundStyle(Theme.cream)
                            .textSelection(.enabled).fixedSize().padding(10)
                    }
                    .frame(maxWidth: geo.size.width * 0.7, minHeight: geo.size.height * 0.2, maxHeight: geo.size.height * 0.5)
                    .background(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous).fill(Theme.panelDark))
                    .overlay(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                    // makeInstructionLabel: "{If this keeps happening, you can try disabling mods.}\n{You can also report
                    // this on the issue tracker.}", centred
                    Text(L("If this keeps happening, you can try disabling mods.") + "\n" + L("You can also report this on the issue tracker."))
                        .font(Theme.body).foregroundStyle(Theme.cream)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        .padding(.top, 15)
                    // makeActionButtonsTable: Copy, Open Issue Tracker (OtherIcons/Link), Close, pad 10 each
                    HStack(spacing: 20) {
                        Button { copy() } label: { Text(L("Copy")) }
                            .buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                        Button { openIssueTracker() } label: {
                            HStack(spacing: 6) { ArtIcon(name: "Link", folder: "OtherIcons", fallback: "link", size: 16); Text(L("Open Issue Tracker")) }
                        }
                        .buttonStyle(ThemedButtonStyle(compact: true))
                        Button { onClose() } label: { Text(L("Close")) }
                            .buttonStyle(ThemedButtonStyle(compact: true))
                    }
                    .padding(.top, 10)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                ToastView(text: $toast)
            }
        }
        .onAppear { if !report.live { CrashReport.shown() }; pressIfAsked() }
        .onDisappear { if Self.pressSequence != nil { Self.log("screen gone game=\(GameController.current == nil ? "none" : "shown")") } }
    }

    /// `--crash-press <copy|issue|close,...>` (a measuring launch, the screen raised by StoreShots' `crash` scene): the
    /// buttons pressed in that order, two seconds apart, each press running the button's own action and printing what it
    /// left - `CRASHPRESS copy toast=... copied=... clipboard=<characters> head=<first line>`, `CRASHPRESS issue
    /// copied=... toast=...` (and `opened <url> ok=...` when it opened the page), `CRASHPRESS close`, then `screen gone`.
    static let pressSequence: [String]? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--crash-press"), i + 1 < a.count else { return nil }
        return a[i + 1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    }()
    static func log(_ s: String) { print("CRASHPRESS " + s); fflush(stdout) }
    private func pressIfAsked() {
        guard let presses = Self.pressSequence else { return }
        func step(_ i: Int) {
            guard i < presses.count else { Self.log("done"); return }
            switch presses[i] {
            case "copy":
                copy()
                let clip = UIPasteboard.general.string ?? ""
                Self.log("copy toast=\(toast ?? "-") copied=\(copied) clipboard=\(clip.count) head=\(clip.split(separator: "\n").first ?? "")")
            case "issue":
                let wasCopied = copied
                openIssueTracker()
                Self.log("issue copied=\(wasCopied) toast=\(wasCopied ? "-" : toast ?? "-")")
            case "close":
                Self.log("close")
                onClose()
            default: Self.log("unknown press \(presses[i])")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { step(i + 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { step(0) }
    }

    /// The Copy button: the full report (with the save's mods and the save) on the clipboard, "Error report copied."
    private func copy() {
        let text = fullText ?? report.fullText()
        fullText = text
        UIPasteboard.general.string = text
        copied = true
        toast = L("Error report copied.")
    }

    /// The Open Issue Tracker button: only once the report is copied, else "Please copy the error report first."
    private func openIssueTracker() {
        if copied, let url = URL(string: SupportContact.url) {
            UIApplication.shared.open(url) { ok in if Self.pressSequence != nil { Self.log("opened \(url.absoluteString) ok=\(ok)") } }
        } else {
            toast = L("Please copy the error report first.")
        }
    }
}
