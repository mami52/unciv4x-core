// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv GreatPersonPickerScreen: every great person of the civ, those it may take now enabled; a tap picks one ("Get [x]") and
/// shows its short description (a link to its Civilopedia page), a double tap or the button takes it with Choir. There is no
/// close button until the choice turns out impossible (allowClose).
struct GreatPersonPickerScreen: View {
    @ObservedObject var controller: GameController
    @State private var chosen: String? = nil          // Unciv theChosenOne
    @State private var description: String? = nil    // Unciv descriptionLabel
    @State private var canClose = false               // Unciv allowClose
    var body: some View {
        let s = controller.state
        let options = Set(s.freeGreatPersonOptions(s.playerId).map { $0.name })
        let closable = canClose || options.isEmpty
        ReligionPickerFrame(onClose: { controller.deferFreeGreatPersonPicker = true; controller.showGreatPersonPicker = false },
                            showClose: closable,
                            okTitle: chosen.map { L("Get [\($0)]") } ?? L("Choose a free great person"),
                            okEnabled: chosen != nil && controller.isMyTurn,   // PickerPane.pick: enabled only on the player's turn
                            onOK: confirm) {
            EmptyView()
        } content: {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(s.greatPeopleUnits(s.playerId)) { gp in
                        let enabled = options.contains(gp.name)
                        HStack(spacing: 10) {
                            ArtIcon(name: gp.name, folder: "UnitIcons", fallback: "person.fill", size: 36)
                            Text(verbatim: L(gp.name)).font(Theme.heading(16))
                            Spacer(minLength: 0)
                        }
                        .padding(10).frame(maxWidth: 360)
                        .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(chosen == gp.name ? Theme.gold.opacity(0.18) : Theme.fill))
                        .overlay(RoundedRectangle(cornerRadius: Theme.R.control).stroke(chosen == gp.name ? Theme.gold : Theme.hairline, lineWidth: chosen == gp.name ? 1.5 : 1))
                        .opacity(enabled ? 1 : 0.4)
                        .contentShape(Rectangle())
                        .uncivTaps(onTap: { if enabled { pick(gp) } }, onDoubleTap: { if enabled { pick(gp); confirm() } })
                    }
                }
                .frame(maxWidth: .infinity).padding(.top, 54).padding(.bottom, 10)
            }
        } description: {
            if let d = description ?? (options.isEmpty ? L("Unavailable") : nil) {
                // Unciv `descriptionLabel.onActivation { openCivilopedia(theChosenOne?.makeLink().orEmpty()) }`: with nothing
                // chosen the Civilopedia opens on its default page
                // game.pushScreen: the Civilopedia over the picker, which is there again - with its choice - when it pops; the
                // world screen under it does not reopen the picker meanwhile (deferred while it is away)
                Button {
                    let link = chosen.map { "Unit/\($0)" } ?? "", keep = chosen
                    controller.deferFreeGreatPersonPicker = true
                    controller.openCivilopediaOverPicker(link, close: { controller.showGreatPersonPicker = false }) { [weak controller] in
                        controller?.greatPersonPickerChoice = keep
                        controller?.deferFreeGreatPersonPicker = false
                        controller?.showGreatPersonPicker = true
                    }
                } label: { Text(d).font(Theme.caption).foregroundStyle(Theme.cream).multilineTextAlignment(.leading) }.buttonStyle(.uncivPlain)
            }
        }
        // Unciv GreatPersonPickerScreen init: worldScreen.autoPlay.stopAutoPlay()
        .onAppear {
            controller.stopAutoPlay()
            if let keep = controller.greatPersonPickerChoice {
                controller.greatPersonPickerChoice = nil
                if let gp = controller.state.rs.units[keep] { pick(gp) }
            }
        }
    }

    private func pick(_ gp: UnitDef) {
        chosen = gp.name
        description = ObjectDescriptions.unitShortDescription(gp)
    }

    /// Unciv confirmAction: the choice is checked again; unavailable or without room it stays open and may be closed
    private func confirm() {
        guard let name = chosen else { return }
        Audio.shared.play("choir")
        let s = controller.state
        let current = s.freeGreatPersonOptions(s.playerId)
        if !current.contains(where: { $0.name == name }) {
            description = L("Unavailable")
            // `worldScreen.deferFreeGreatPersonPicker = worldScreen.hasPendingFreeGreatPerson()`, then popScreen
            if current.isEmpty { controller.deferFreeGreatPersonPicker = s.player.freeGreatPeople > 0; controller.showGreatPersonPicker = false }
            else { chosen = nil; canClose = true }
            return
        }
        if !controller.chooseFreeGreatPerson(name) {
            description = L("No space to place this unit")
            canClose = true
            return
        }
        controller.deferFreeGreatPersonPicker = false
        controller.showGreatPersonPicker = false
    }
}

/// Unciv MayaCalendar.openPopup: explains the Long Count year shown on the world screen.
struct MayaCalendarPopup: View {
    @ObservedObject var controller: GameController
    static func readable(_ rgb: [Int]) -> Color {
        let lum = (0.2126 * Double(rgb[0]) + 0.7152 * Double(rgb[1]) + 0.0722 * Double(rgb[2])) / 255
        let lift = lum < 0.35 ? (0.35 - lum) / 0.65 + 0.25 : 0
        let ch = { (v: Int) in Double(v) / 255 * (1 - lift) + lift }
        return Color(red: ch(rgb[0]), green: ch(rgb[1]), blue: ch(rgb[2]))
    }
    var body: some View {
        let s = controller.state
        let y = s.year
        let parts = GameState.mayaParts(year: y)
        let outer = s.player.nationDef?.outerColor ?? [212, 175, 55]
        // MayaCalendar.openPopup (MayaCalendar.kt:98-101): the heading in `civInfo.nation.getOuterColor()`, then
        // `addSeparator(color = Color.DARK_GRAY)` - the separator grey, not the nation's colour
        // a dark outer colour (Spain's 84,26,26) is lifted toward white until it reads on the dark panel; the hue stays
        // (decided 19 Oct - Unciv draws it as it is, hard to read there too)
        ThemedDialog(title: L("The Mayan Long Count"), onDismiss: { controller.showMayaCalendar = false },
                     titleColor: Self.readable(outer)) {
            Rectangle().fill(Color(white: 0.25)).frame(height: 2)   // libGDX Color.DARK_GRAY (0.25, 0.25, 0.25)
            Text(L("Your scientists and theologians have devised a systematic approach to measuring long time spans - the Long Count. During the festivities whenever the current b'ak'tun ends, a Great Person will join you.")).font(Theme.body).fixedSize(horizontal: false, vertical: true)
            let yearText = GameState.yearText(year: y, usesMayaCalendar: false)
            // `.padTop(10f)` in place of the cells' 5: 15 above it (MayaCalendar.kt:104), Theme.stage
            Text(L("While the rest of the world calls the current year [\(yearText)], in the Maya Calendar that is:")).font(Theme.body).fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.stage(5))
            Text(GameState.mayaDate(year: y)).font(.system(size: 42, weight: .bold, design: .serif)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity)
            // `.padBottom(10f)`: 15 under it (MayaCalendar.kt:107)
            Text(L("[\(parts.baktuns)] b'ak'tun, [\(parts.katuns)] k'atun, [\(parts.tuns)] tun")).font(Theme.body).frame(maxWidth: .infinity)
                .padding(.bottom, Theme.stage(5))
        } footer: {
            // Unciv: addCloseButton() - the Popup's bottomTable, under the scrolling body (Scrollability.WithoutButtons)
            // (addCloseButton binds KeyCharAndCode.BACK: ESC closes it)
            // 5.0.9: "The turn label normally opens the Victory screen, so keep a way there from the popup"
            HStack(spacing: 10) {
                Button(L("Close")) { controller.showMayaCalendar = false }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
                    .modifier(ActivationKey(key: .escape) { controller.showMayaCalendar = false })
                Button(L("Victory status")) { controller.showMayaCalendar = false; controller.showVictory = true }.buttonStyle(ThemedButtonStyle(compact: true)).frame(maxWidth: .infinity)
            }
        }
    }
}
