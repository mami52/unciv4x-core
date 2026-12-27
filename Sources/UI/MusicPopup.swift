// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv WorldScreenMusicPopup + MusicControls: the track lists (default folder, mods, history) scrolling above; music
/// volume, pause between tracks, "Currently playing", pause / resume / skip (MusicControls.addMusicControls - no
/// "Download music", which only SoundTab offers) and Close fixed under them.
struct MusicPopup: View {
    let onClose: () -> Void
    @State private var current = MusicController.shared.currentTrack
    @State private var volume = Double(MusicController.shared.musicVolume)
    /// Unciv MusicControls.addMusicPauseSlider: slider positions 0..30, `initial = lengthToPos(music.silenceLength)`
    @State private var pausePos = OptionsView.lengthToPos(Double(MusicController.shared.pauseBetweenTracks))
    @State private var tick = 0
    /// Unciv ExpanderTab(persistenceID = "MusicPopup.$title", startsOutOpened = false): each list's open state, kept
    /// while the app runs
    @State private var expanderOpen: [String: Bool] = ExpanderTabMemory.open

    var body: some View {
        let music = MusicController.shared
        // Unciv WorldScreenMusicPopup: Popup(maxSizePercentage = 0.75 on a normal screen) with the default
        // Scrollability.WithoutButtons - the track lists in the scrolling topTable (addMusicMods, then addHistory), the
        // music controls and addCloseButton in the bottomTable that never scrolls (Popup.kt:158-167)
        // (no title: the popup opens on the track lists)
        ThemedDialog(title: nil, onDismiss: onClose, maxWidth: 380) {
            let _ = tick
            let tracks = music.allMusicFiles()
            let mods = Dictionary(grouping: tracks, by: { $0.mod })
            // Unciv addMusicMods: the mods sorted by the locale's collator, each mod's tracks too
            ForEach(mods.keys.sorted { LocaleCode.compare($0, $1) == .orderedAscending }, id: \.self) { mod in
                trackList(mod.isEmpty ? L("—Default—") : mod, (mods[mod] ?? []).sorted { LocaleCode.compare($0.track, $1.track) == .orderedAscending })
            }
            // Unciv addHistory: always there, musicController.getHistory() - the order the tracks were played in
            trackList(L("—History—"), music.history)
        } footer: {
            // Unciv MusicControls.addMusicControls: music volume, pause between tracks, currently playing, player controls
            // (Unciv's stage units on our screen, Theme.stage: padTop 20, space 25, the cells' pad 5 on either side)
            VStack(alignment: .leading, spacing: Theme.stage(10)) {
                // Unciv MusicControls.addMusicVolumeSlider: setVolume, then a track (setPlayDefault) when none plays
                VolumeRow(title: L("Music volume"), value: $volume, silent: true) { v in
                    music.musicVolume = Float(v)
                    if !music.isPlaying { music.chooseTrack(flags: .setPlayDefault) }
                    refresh()
                }
                // Unciv MusicControls.addMusicPauseSlider: the label left (fillX), an UncivSlider(0f, 30f, 1f) whose
                // positions 0..30 map to 0-1-2..10-12-14..30-35-40..60-75-90-105-120 seconds; getTipText
                // "%.0f".format(posToLength(it)) - the device's locale, no unit
                HStack(spacing: 8) {
                    Text(L("Pause between tracks")).font(Theme.body)
                    Spacer(minLength: 8)
                    UncivSliderView(value: $pausePos, range: 0...30, step: 1, tip: { String(format: "%.0f", locale: Locale.current, OptionsView.posToLength($0)) })
                        .frame(width: UncivSliderView.ownWidth).onChange(of: pausePos) { _, v in music.pauseBetweenTracks = Int(OptionsView.posToLength(v)) }   // `add(pauseLengthSlider).pad(5f)`: its own width, as VolumeRow
                }.padding(.top, 10)   // room for the slider's tip, as VolumeRow
                // Unciv addMusicCurrentlyPlaying: a wrapping label, padTop 20, across both columns
                Text(L("Currently playing: [\(current.display)]")).font(Theme.caption).foregroundStyle(Color(red: 1.0, green: 0.816, blue: 0.686))
                    .fixedSize(horizontal: false, vertical: true).padding(.top, Theme.stage(20))
                // Unciv addSimplePlayerControls: pause, resume, next - centred, 25 apart
                HStack(spacing: Theme.stage(25)) {
                    Button { music.pause(speedFactor: 0.5); refresh() } label: { Image(systemName: "pause.fill") }.buttonStyle(ThemedButtonStyle(compact: true))
                    Button { music.resume(speedFactor: 0.5); refresh() } label: { Image(systemName: "play.fill") }.buttonStyle(ThemedButtonStyle(compact: true))
                    Button { music.skip(); refresh() } label: { Image(systemName: "forward.end.fill") }.buttonStyle(ThemedButtonStyle(compact: true))
                }.frame(maxWidth: .infinity)
                Button(L("Close")) { onClose() }.buttonStyle(ThemedButtonStyle(compact: true))   // Unciv WorldScreenMusicPopup: addCloseButton().colspan(2)
                    .modifier(ActivationKey(key: .escape) { onClose() })   // addCloseButton's KeyCharAndCode.BACK
            }
        }
        .onAppear { music.onChange = { t in current = t } }
        .onDisappear { music.onChange = nil }
    }

    /// Unciv WorldScreenMusicPopup.addTrackList: an ExpanderTab, closed at first, with the game's mods marked by
    /// OtherIcons/Mods and the visual mods by UnitPromotionIcons/Scouting; each track a flat button with its file type on
    /// the right (updateTrackList) - tapping one starts it
    private func trackList(_ title: String, _ tracks: [MusicController.TrackInfo]) -> some View {
        let id = "MusicPopup.\(title)"
        let icon: (String, String)? = Ruleset.shared.mods.contains(title) ? ("Mods", "OtherIcons") : UserSettings.visualMods.contains(title) ? ("Scouting", "PromotionIcons") : nil
        return Expander(title, open: Binding(get: { expanderOpen[id] ?? false }, set: { expanderOpen[id] = $0; ExpanderTabMemory.open[id] = $0 }), compact: true, icon: icon?.0, iconFolder: icon?.1 ?? "OtherIcons") {
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { _, t in   // the history may list a track twice
                    Button { MusicController.shared.startTrack(t); refresh() } label: {
                        HStack(spacing: 8) {
                            Text(t.track).font(Theme.body).foregroundStyle(Theme.cream).frame(maxWidth: .infinity, alignment: .leading)
                            Text(t.type).font(Theme.body).foregroundStyle(Theme.creamDim)
                        }.padding(5).contentShape(Rectangle())
                    }.buttonStyle(.uncivPlain)
                }
            }
        }
    }
    private func refresh() { current = MusicController.shared.currentTrack; tick += 1 }
}

/// Unciv MusicControls.addVolumeSlider: label + 0…1 slider (custom slider – SwiftUI's hangs inside full-screen covers here).
struct VolumeRow: View {
    let title: String
    @Binding var value: Double
    /// addVolumeSlider(silent): the music volume's slider is UncivSound.Silent, the others play the Slider sound
    var silent = false
    /// UncivSlider's own width (`add(volumeSlider).pad(5f)`, no minWidth): UncivSliderView.ownWidth
    var sliderWidth: CGFloat = UncivSliderView.ownWidth
    let onChange: (Double) -> Void
    var body: some View {
        // Unciv MusicControls.addVolumeSlider: the label left (fillX), then UncivSlider(0f, 1f, 0.05f) - its "-" / "+" buttons
        // and the value as a permanent tip, UncivSlider.formatPercent: (value * 100f + 0.5f).toInt().tr() + "%" - pad 5
        HStack(spacing: 8) {
            Text(title).font(Theme.body)
            Spacer(minLength: 8)
            // no minWidth (`add(volumeSlider).pad(5f)`): UncivSlider's own width, the 140 of a libGDX Slider, the two 20 circles and their 5 paddings
            UncivSliderView(value: $value, range: 0...1, step: 0.05, tip: { Translations.shared.numberTr(Int($0 * 100 + 0.5)) + "%" }, sound: silent ? nil : "slider")
                .frame(width: sliderWidth).onChange(of: value) { _, v in onChange(v) }
        }.padding(.top, 10)
    }
}
