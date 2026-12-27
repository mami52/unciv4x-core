// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UniformTypeIdentifiers

/// Unciv LoadGameScreen: the save list on the left, "Load [name]" plus the side buttons on the right.
struct LoadGameScreen: View {
    let onLoad: (GameState) -> Void
    let onClose: () -> Void
    /// Unciv LoadGameScreen.onLoadGame / the clipboard / a custom location: `game.loadGame(loadedGame, callFromLoadScreen =
    /// true)` (LoadGameScreen.kt:94, 120, 148) - nothing downloads it, so its GameInfo.isUpToDate stays false (GameInfo.kt:177)
    /// and an online game opened this way waits on "Waiting for [civ]..." until the server has a newer state
    /// (WorldScreen.kt:218-229). Ours used to open it playable.
    static func markNotUpToDate(_ g: GameState) -> GameState { g.isUpToDate = false; return g }
    @State private var saves: [SaveManager.SaveInfo] = []
    @State private var selected: SaveManager.SaveInfo? = nil
    @State private var showAutosaves = UserSettings.showAutosaves
    /// Unciv errorLabel (red, hidden when a save is selected) and descriptionLabel (the save's info, the delete
    /// result, the mod download progress)
    @State private var errorText: String? = nil
    @State private var descriptionText: String? = nil
    @State private var busy = false
    @State private var pasting = false
    @State private var loadingCustom = false
    @State private var showImporter = false
    @State private var confirmDelete = false
    @State private var cantLoadPopup = false
    @State private var toast: String? = nil
    /// Unciv onLoadGame's LoadingPopup reused for an UncivShowableException's message
    @State private var loadingPopupText: String? = nil
    @State private var loadButtonShown = false   // Unciv rightSideButton.isVisible: set by the first selection, never cleared
    /// Unciv LoadOrSaveScreen(searchable = true), 4.22.18 a03d0e0df: the "Search saves" field above the list, shown once
    /// there are more than searchMinSaves (10) saves; VerticalFileListScrollPane.setNameFilter's terms
    @State private var searchText = ""
    @State private var nameFilterTerms: [String] = []
    /// VerticalFileListScrollPane.selectedButton: the highlighted row, which a filter that hides it drops (populate) while
    /// the screen's selected save - and its Load button - stays
    @State private var highlighted: String? = nil
    private static let searchMinSaves = 10

    var body: some View {
        ThemedSheet(L("Load game"), subtitle: nil, onClose: onClose) {
            // Unciv LoadGameScreen: the right-side button is hidden until a save is selected (isVisible = true in
            // onExistingSaveSelected) and then stays - after a delete resetWindowState makes it a disabled "Load game"
            // (LoadGameScreen.kt:55-70)
            if let sel = selected {
                Button { load(sel.name) } label: { Label(L("Load [\(sel.name)]"), systemImage: "play.fill") }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(busy)
            } else if loadButtonShown {
                Button {} label: { Label(L("Load game"), systemImage: "play.fill") }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(true)
            }
            if let d = descriptionText {
                Panel(highlighted: selected != nil) { InlineIcons.text(d, size: 12).font(Theme.caption).foregroundStyle(Theme.creamDim).frame(maxWidth: .infinity, alignment: .leading) }
            }
            HStack(spacing: 6) {
                // iOS asks for paste permission each time an app reads the pasteboard on its own; the system's paste control
                // hands the text over without asking (decided 19 Oct) - its own "Paste" label in place of "Load copied data"
                if pasting { Button(L("Working...")) {}.buttonStyle(ThemedButtonStyle(compact: true)).disabled(true) }
                else { SystemPasteButton { loadClipboard(text: $0) } }
                Button(loadingCustom ? L("Loading...") : L("Load from custom location")) { errorText = nil; loadingCustom = true; showImporter = true }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(loadingCustom)
            }
            if let e = errorText { Text(e).font(Theme.caption).foregroundStyle(Theme.danger).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
            HStack(spacing: 6) {
                Button(L("Delete save")) { confirmDelete = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).disabled(selected == nil)
                Button(L("Copy saved game to clipboard")) { copySelected() }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(selected == nil)
            }
            Button { showAutosaves.toggle(); UserSettings.showAutosaves = showAutosaves; reload() } label: {
                HStack(spacing: 6) { Image(systemName: showAutosaves ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(L("Show autosaves")).font(Theme.body) }
            }.buttonStyle(.uncivPlain)
            if busy { ProgressView().tint(Theme.gold) }
            // Unciv LoadGameScreen is LoadOrSaveScreen() - no fileListHeaderText (SaveGameScreen's "Current saves"), and an
            // empty list is just empty
            // Unciv LoadOrSaveScreen.onFilesLoaded: the search field above the list while there are more than searchMinSaves
            // saves (not counting the filter). Unciv 5.0.1 (e3ee5817f) gives it the keyboard focus when it first shows on
            // Desktop only - "Don't set focus on phones since it pops up the keyboard" - so here it waits for a tap.
            if saves.count > Self.searchMinSaves {
                TextField(L("Search saves"), text: $searchText).textFieldStyle(.roundedBorder).font(Theme.body)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onChange(of: searchText) { _, t in setNameFilter(t) }
            }
            Panel(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(shownSaves) { s in
                        ThemedRow(title: s.name, detail: "", selected: highlighted == s.name, action: { select(s) }, leading: {
                            Image(systemName: SaveManager.isAutosave(s.name) ? "clock.arrow.circlepath" : "scroll.fill").foregroundStyle(Theme.gold)
                        }, trailing: { EmptyView() })
                        .simultaneousGesture(TapGesture(count: 2).onEnded { select(s); load(s.name) })   // Unciv doubleClickAction
                    }
                }
            }
        }
        .onAppear {
            reload()
            // StoreShots `loadgame --load-press <save|clipboard>`: that save's Load game, or "Load from clipboard"
            if let press = StoreShots.loadGamePress {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { StoreShots.log("loadgame press \(press)"); if press == "clipboard" { loadClipboard() } else { load(press) } }
            }
        }
        .confirmPopup(L("Are you sure you want to delete this save?"), isPresented: $confirmDelete) {
            Button(L("Cancel"), role: .cancel) {}
            // Unciv onDeleteClicked → resetWindowState: the list reloads, the result goes to the description
            Button(L("Delete save"), role: .destructive) { if let s = selected { let result = SaveManager.deleteWithResult(name: s.name); if result.deleted { selected = nil; reload() }; descriptionText = result.message } }
        }
        // Unciv handleLoadGameException: a problem the player cannot fix asks for the game data
        .alert(L("It looks like your saved game can't be loaded!"), isPresented: $cantLoadPopup) {
            Button(L("Close"), role: .cancel) {}
        } message: {
            Text([L("If you could copy your game data (\"Copy saved game to clipboard\" - "), L(SupportContact.pasteLine),
                  L("I could maybe help you figure out what went wrong, since this isn't supposed to happen!")].joined(separator: "\n"))
        }
        .alert(loadingPopupText ?? "", isPresented: Binding(get: { loadingPopupText != nil }, set: { if !$0 { loadingPopupText = nil } })) {
            Button(L("Close"), role: .cancel) { loadingPopupText = nil }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText, .data], allowsMultipleSelection: false) { result in
            defer { loadingCustom = false }
            switch result {
            case .failure(let error): handleLoadError(error, primary: "Could not load game from custom location!")
            case .success(let urls):
                guard let url = urls.first else { return }   // Unciv PlatformSaverLoader.Cancelled: nothing to say
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do { onLoad(Self.markNotUpToDate(try SaveManager.load(data: try Data(contentsOf: url)))) }
                catch { handleLoadError(error, primary: "Could not load game from custom location!") }
            }
        }
        .onChange(of: showImporter) { _, open in if !open { DispatchQueue.main.async { loadingCustom = false } } }
        .overlay { LoadingOverlay(active: busy) }
        .overlay { ToastView(text: $toast) }
        .screenShown("load_game")
    }

    /// Unciv LoadOrSaveScreen.selectExistingSave: the error goes away, the save's info shows
    private func select(_ s: SaveManager.SaveInfo) {
        errorText = nil; selected = s; loadButtonShown = true; highlighted = s.name
        descriptionText = saveDescription(s)
    }
    /// Unciv VerticalFileListScrollPane.populate: the saves whose file name holds every term, ignoring case
    private var shownSaves: [SaveManager.SaveInfo] {
        nameFilterTerms.isEmpty ? saves : saves.filter { sv in nameFilterTerms.allSatisfy { sv.name.range(of: $0, options: .caseInsensitive) != nil } }
    }
    /// Unciv VerticalFileListScrollPane.setNameFilter: space-delimited terms; a highlighted save the filter hides loses its
    /// highlight, and a single match is selected unless a row already is
    private func setNameFilter(_ text: String) {
        let terms = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if terms == nameFilterTerms { return }
        nameFilterTerms = terms
        let shown = shownSaves
        if let h = highlighted, !shown.contains(where: { $0.name == h }) { highlighted = nil }
        if !terms.isEmpty && shown.count == 1 && highlighted == nil { select(shown[0]) }
    }
    private func saveDescription(_ s: SaveManager.SaveInfo) -> String {
        // Unciv LoadOrSaveScreen.showSaveInfo: name, "Saved at", "civs, difficulty, ⏳turns", "Base ruleset:" (+ "Mods:")
        if s.civs.isEmpty && s.difficulty.isEmpty { return L("Could not load game!") }
        return [s.name, "\(L("Saved at")): \(UncivDateFormat.formatDate(s.date))", "\(s.civs.map { L($0) }.joined(separator: ", ")), \(L(s.difficulty)), ⏳\(s.turn)",
                "\(L("Base ruleset:")) \(L(s.baseRuleset))" + (s.mods.isEmpty ? "" : "\n\(L("Mods:")) \(Ruleset.shownModList(s.mods))")].joined(separator: "\n")
    }
    private func reload() {
        saves = SaveManager.list(includeAutosaves: showAutosaves)
        // Unciv populate keeps the highlight of a save still listed (and still matching the filter)
        if let h = highlighted, !shownSaves.contains(where: { $0.name == h }) { highlighted = nil }
        // Unciv onFilesLoaded: the field goes, and its text is emptied, when the saves no longer number more than 10
        if saves.count <= Self.searchMinSaves && !searchText.isEmpty { searchText = ""; nameFilterTerms = [] }
    }
    private func load(_ name: String) {
        busy = true; errorText = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            do { let g = Self.markNotUpToDate(try SaveManager.load(name: name)); GameEvents.post(.gameLoaded(g, source: "save")); onLoad(g) }
            catch {
                // Unciv onLoadGame: an UncivShowableException turns the LoadingPopup into its message with a close
                // button (`loadingPopup.reuseWith(message, true)`) before handleLoadGameException
                if SaveManager.isShowable(error) { loadingPopupText = SaveManager.loadExceptionMessage(error).text }
                handleLoadError(error)
            }
            busy = false
        }
    }
    /// Unciv handleLoadGameException (LoadGameScreen.kt:209-229): the message under the buttons; the popup for what the
    /// player cannot fix; missing mods start downloading at once (loadMissingModsAsync); a missing nation looks for
    /// mods that have an update (redownloadUnupdatedMods).
    private func handleLoadError(_ error: Error, primary: String = "Could not load game!") {
        let (text, fixable) = SaveManager.loadExceptionMessage(error, primary: primary)
        errorText = text
        if !fixable { cantLoadPopup = true }
        if let missing = error as? SaveManager.MissingMods { downloadMissingMods(missing.names) }
        if let missing = error as? SaveManager.MissingNation { redownloadUnupdatedMods(missing.modNames) }
    }

    /// Unciv loadMissingModsAsync → Helpers.loadMissingMods (LoadGameScreen.kt:264-295): "Loading..." in the description,
    /// "[name] Downloaded!" added under it for each mod; once all are in, the rulesets are read again, the error goes and
    /// the toast "Missing mods are downloaded successfully." (the game is not loaded); a failure goes through
    /// handleLoadGameException as "Could not load the missing mods!". The description is emptied either way.
    private func downloadMissingMods(_ names: [String]) {
        descriptionText = L("Loading...")
        Task { @MainActor in
            do {
                try await ModDownloader.loadMissingMods(names,
                    onModDownloaded: { descriptionText = (descriptionText ?? "") + "\n" + L("[\($0)] Downloaded!") },
                    onCompleted: {
                        Ruleset.reloadRulesets()
                        errorText = nil
                        toast = L("Missing mods are downloaded successfully.")
                    })
            } catch { handleLoadError(error, primary: "Could not load the missing mods!") }
            descriptionText = nil   // finally: descriptionLabel.setText("")
        }
    }

    /// Unciv redownloadUnupdatedMods (LoadGameScreen.kt:231-262): of the save's mods, those with nations and a modUrl
    /// whose repository (Repo.parseUrl) has been pushed since their ModOptions.lastUpdated are downloaded again, with the
    /// toast "Updating mods: [..]" and the count in the description, a toast per mod.
    private func redownloadUnupdatedMods(_ modNames: [String]) {
        descriptionText = L("Downloading unupdated mods...")
        Task { @MainActor in
            let installed = Set(Ruleset.availableMods())
            let modsToCheck = modNames.filter { installed.contains($0) && ModDownloader.installedHasNations($0) && !ModDownloader.installedModUrl($0).isEmpty }
            var reposToUpdate: [ModDownloader.Repo] = []
            for mod in modsToCheck {
                guard let repo = await ModDownloader.parseUrl(ModDownloader.installedModUrl(mod)) else { continue }
                if ModDownloader.installedLastUpdated(mod) == (repo.pushed_at ?? "") { continue }
                reposToUpdate.append(repo)
            }
            toast = L("Updating mods: ") + "[" + reposToUpdate.map(\.display).joined(separator: ", ") + "]"
            descriptionText = L("Downloading unupdated mods - [0]/[\(reposToUpdate.count)]")
            for (index, repo) in reposToUpdate.enumerated() {
                _ = try? await ModDownloader.downloadAndExtract(repo)
                toast = L("Downloaded [\(repo.name)]")
                descriptionText = L("Downloading unupdated mods - [\(index + 1)]/[\(reposToUpdate.count)]")
            }
        }
    }
    /// Unciv getLoadFromClipboardButton: nothing happens with an empty clipboard; "Working..." while it loads
    private func loadClipboard() {
        guard UIPasteboard.general.hasStrings, let text = UIPasteboard.general.string else { return }
        loadClipboard(text: text)
    }
    private func loadClipboard(text: String) {
        pasting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            defer { pasting = false }
            do { let g = Self.markNotUpToDate(try SaveManager.loadFromClipboard(text: text)); GameEvents.post(.gameLoaded(g, source: "clipboard")); onLoad(g) } catch { handleLoadError(error, primary: "Could not load game from clipboard!") }
        }
    }
    /// Unciv copySavedGameToClipboard: the file itself, with the "'[name]' copied to clipboard!" toast
    private func copySelected() {
        guard let s = selected else { return }
        do { try SaveManager.copySaveFileToClipboard(name: s.name); toast = L("'[\(s.name)]' copied to clipboard!") }
        catch { toast = SaveManager.loadExceptionMessage(error, primary: "Could not save game to clipboard!").text }
    }
}

/// Unciv SaveGameScreen: "Current saves" list, name field, Save game / Copy to clipboard / Save to custom location / Delete save.
struct SaveGameScreen: View {
    @ObservedObject var controller: GameController
    let onClose: () -> Void
    @State private var name: String = ""
    @State private var saves: [SaveManager.SaveInfo] = []
    @State private var selected: SaveManager.SaveInfo? = nil
    @State private var showAutosaves = UserSettings.showAutosaves
    @State private var description: String? = nil
    @State private var error: String? = nil
    @State private var toast: String? = nil
    @State private var saving = false
    /// Unciv addSaveToCustomLocation: the button reads "Saving..." and is disabled until the saver answers
    @State private var savingToCustom = false
    @State private var confirmOverwrite = false
    @State private var confirmDelete = false

    /// Unciv UncivFiles.isValidFileName: not empty, no leading or trailing blank
    private var nameIsValid: Bool { !name.isEmpty && !name.hasPrefix(" ") && !name.hasSuffix(" ") }

    var body: some View {
        ThemedSheet(L("Save game"), subtitle: nil, onClose: onClose) {
            Panel {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Saved game name")).font(Theme.caption).foregroundStyle(Theme.creamDim)
                    // Unciv fileNameTextFieldFilter: charsForbiddenInFileNames - both path separators and ':'
                    TextField(L("Saved game name"), text: $name).textFieldStyle(.roundedBorder).font(Theme.body)
                        .onChange(of: name) { _, n in let clean = n.filter { !"/\\:".contains($0) }; if clean != n { name = clean } }
                    Button { save() } label: { Label(saving ? L("Saving...") : L("Save game"), systemImage: "scroll.fill") }.buttonStyle(ThemedButtonStyle(filled: true)).disabled(!nameIsValid || saving)
                    HStack(spacing: 6) {
                        Button(L("Copy to clipboard")) { toast = SaveManager.copyToClipboard(controller.state) ? L("Current game copied to clipboard!") : L("Could not save game to clipboard!") }.buttonStyle(ThemedButtonStyle(compact: true))
                        Button(L(savingToCustom ? "Saving..." : "Save to custom location")) { saveToCustomLocation() }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(savingToCustom)
                    }
                    if let e = error { Text(e).font(Theme.caption).foregroundStyle(Theme.danger) }
                    Button(L("Delete save")) { confirmDelete = true }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true)).disabled(selected == nil)
                    Button { showAutosaves.toggle(); UserSettings.showAutosaves = showAutosaves; reload() } label: {
                        HStack(spacing: 6) { Image(systemName: showAutosaves ? "checkmark.square.fill" : "square").foregroundStyle(Theme.gold); Text(L("Show autosaves")).font(Theme.body) }
                    }.buttonStyle(.uncivPlain)
                    if let d = description { InlineIcons.text(d, size: 12).font(Theme.caption).foregroundStyle(Theme.creamDim) }
                }
            }
            SectionTitle(L("Current saves"))
            Panel(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(saves) { s in
                        ThemedRow(title: s.name, detail: "", selected: selected?.name == s.name, action: { select(s) }, leading: {
                            Image(systemName: SaveManager.isAutosave(s.name) ? "clock.arrow.circlepath" : "scroll.fill").foregroundStyle(Theme.gold)
                        }, trailing: { EmptyView() })
                        .simultaneousGesture(TapGesture(count: 2).onEnded { select(s); confirmOverwrite = true })   // Unciv doubleClickAction
                    }
                }
            }
        }
        .onAppear { if name.isEmpty { name = SaveManager.defaultName(for: controller.state) }; reload() }
        .overlay { ToastView(text: $toast) }
        .confirmPopup(L("Overwrite existing file?"), isPresented: $confirmOverwrite) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Overwrite"), role: .destructive) { write() }
        }
        .confirmPopup(L("Are you sure you want to delete this save?"), isPresented: $confirmDelete) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Delete save"), role: .destructive) {
                if let s = selected { let result = SaveManager.deleteWithResult(name: s.name); if result.deleted { selected = nil; reload() }; description = result.message }
            }
        }
        .screenShown("save_game")
    }
    /// Unciv LoadOrSaveScreen.selectExistingSave: the delete button, the save's info, its name in the field
    private func select(_ s: SaveManager.SaveInfo) {
        selected = s; error = nil; name = s.name
        description = s.civs.isEmpty && s.difficulty.isEmpty ? L("Could not load game!") :
            "\(s.name)\n\(L("Saved at")): \(UncivDateFormat.formatDate(s.date))\n\(s.civs.map { L($0) }.joined(separator: ", ")), \(L(s.difficulty)), ⏳\(s.turn)\n\(L("Base ruleset:")) \(L(s.baseRuleset))" + (s.mods.isEmpty ? "" : "\n\(L("Mods:")) \(Ruleset.shownModList(s.mods))")
    }
    private func reload() { saves = SaveManager.list(includeAutosaves: showAutosaves) }
    /// Unciv rightSideButton: an existing file asks to overwrite, a new one is saved
    private func save() {
        if SaveManager.exists(name: name) { confirmOverwrite = true } else { write() }
    }
    /// Unciv saveGame: "Saving...", then back to the game, or the error under the buttons - handleException(exception,
    /// "Could not save game!", file): getLoadExceptionMessage's wording (SaveGameScreen.kt:132-146, LoadOrSaveScreen.kt:160-167)
    private func write() {
        saving = true; error = nil
        do { try SaveManager.save(controller.state, name: name); GameEvents.post(.gameSaved(turn: controller.state.turn)); onClose() }
        catch { self.error = SaveManager.loadExceptionMessage(error, primary: "Could not save game!").text; saving = false }
    }
    /// Unciv addSaveToCustomLocation (SaveGameScreen.kt:107-128): "Saving..." on the disabled button, the error label hidden;
    /// saved, back to the game (popScreen); a failure other than the player's Cancelled is handleException's
    /// "Could not save game to custom location!"; either way the button comes back
    private func saveToCustomLocation() {
        savingToCustom = true; error = nil
        SaveManager.exportUncivToCustomLocation(controller.state, name: name) { e in
            guard let e else { onClose(); return }
            if !(e is SaveManager.Cancelled) { error = SaveManager.loadExceptionMessage(e, primary: "Could not save game to custom location!").text }
            savingToCustom = false
        }
    }
}

/// One Unciv ToastPopup: its message (translated by the caller, «» marks kept) and `time` in milliseconds
struct ToastItem: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var time: UInt64 = 2000
}

/// Unciv ToastPopup on a screen whose callers set one `text`: each message set joins this screen's queue and the binding is
/// cleared at once, so the same message set again is shown again (ToastStack)
struct ToastView: View {
    @Binding var text: String?
    @State private var queue: [ToastItem] = []
    var body: some View {
        ToastStack(queue: $queue)
            .onChange(of: text, initial: true) { _, t in if let t { queue.append(ToastItem(text: t)); text = nil } }
    }
}

/// Unciv ToastPopup: a short message near the top of the screen (y = stage height - (height + 20), half the screen wide)
/// that closes itself `time` after it is shown. Several in a short time wait their turn (ToastPopup.kt:17-19, 39: `open(force
/// = no other ToastPopup on the stage)`, and Popup.close shows the next hidden one, Popup.kt:260-266): only the first of the
/// queue shows, and its timer starts when it does (setVisible). A tap keeps it (stayVisible: the timer stops, a round close
/// button appears) and a second tap closes it. The text is a ColorMarkupLabel: «NAME»...«» colours a run with a Gdx Colors
/// name (ModManagementScreen's "«RED»{Invalid link!}«»"); callers translate first, as Unciv's {} does, and keep the marks.
struct ToastStack: View {
    @Binding var queue: [ToastItem]
    @State private var kept: UUID?
    var body: some View {
        GeometryReader { geo in
            if let t = queue.first {
                HStack(alignment: .top, spacing: 8) {
                    Text(Self.markup(t.text)).font(Theme.caption).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    if kept == t.id {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Theme.creamDim)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(width: geo.size.width / 2)
                .background(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).fill(Theme.panelDark.opacity(0.95)))
                .overlay(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture { if kept == t.id { kept = nil; close(t) } else { kept = t.id } }
                .frame(maxWidth: .infinity).padding(.top, 20)
                .task(id: t.id) { try? await Task.sleep(nanoseconds: t.time * 1_000_000); if kept != t.id { close(t) } }
            }
        }
    }
    private func close(_ t: ToastItem) { queue.removeAll { $0.id == t.id } }

    /// ColorMarkupLabel.mapMarkup: « » become Gdx's [ ] colour markup - «NAME» starts a colour, «» returns to the default.
    static func markup(_ s: String) -> AttributedString {
        guard s.contains("«") else { return AttributedString(s) }
        var out = AttributedString(), color: Color? = nil, rest = Substring(s)
        while let open = rest.firstIndex(of: "«") {
            var run = AttributedString(String(rest[..<open])); if let color { run.foregroundColor = color }; out += run
            guard let close = rest[open...].firstIndex(of: "»") else { rest = rest[open...]; break }
            let name = rest[rest.index(after: open)..<close].uppercased()
            color = name.isEmpty ? nil : gdxColor(name)
            rest = rest[rest.index(after: close)...]
        }
        var run = AttributedString(String(rest)); if let color { run.foregroundColor = color }; out += run
        return out
    }
    /// Gdx Colors names, in this app's palette
    private static func gdxColor(_ name: String) -> Color? {
        switch name {
        case "RED", "SCARLET", "FIREBRICK": return Theme.danger
        case "GREEN", "LIME", "FOREST", "CHARTREUSE": return Color(red: 0.45, green: 0.80, blue: 0.45)
        case "YELLOW", "GOLD", "GOLDENROD": return Theme.gold
        case "ORANGE", "CORAL", "SALMON": return .orange
        case "BLUE", "ROYAL", "SKY", "CYAN", "TEAL": return Color(red: 0.45, green: 0.70, blue: 0.95)
        case "WHITE": return .white
        case "GRAY", "GREY", "LIGHT_GRAY", "DARK_GRAY": return .gray
        default: return nil
        }
    }
}

/// Unciv UncivDateFormat.formatDate: `SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)` - the same in every language, the
/// device's time zone (LoadOrSaveScreen.showSaveInfo's "Saved at")
enum UncivDateFormat {
    private static let standardFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"; return f
    }()
    static func formatDate(_ d: Date) -> String { standardFormat.string(from: d) }
    /// UncivDateFormat.parseDate: SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US) - the Z a literal and the zone the
    /// default one, as formatDate's is, so the date reads back with the API's own UTC digits
    private static let utcFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"; return f
    }()
    static func parseDate(_ s: String) -> Date? { utcFormat.date(from: s) }
}

/// UIPasteControl: the system's paste button, enabled while the pasteboard holds text; a press hands that text over with
/// no permission prompt. The control draws and answers only untransformed, so the virtual canvas's scale is undone on it:
/// it keeps the system's own size in real points (120 x 34) wherever the canvas puts it
struct SystemPasteButton: View {
    let onPaste: (String) -> Void
    @Environment(\.canvasScale) private var canvasScale
    var body: some View {
        let s = canvasScale > 0 ? canvasScale : 1
        SystemPasteControl(onPaste: onPaste).frame(width: 120 / s, height: 34 / s)
    }
}
struct SystemPasteControl: UIViewRepresentable {
    let onPaste: (String) -> Void
    final class Target: UIView {
        var onPaste: (String) -> Void = { _ in }
        let control: UIPasteControl
        override init(frame: CGRect) {
            let config = UIPasteControl.Configuration()
            config.displayMode = .iconAndLabel
            config.cornerStyle = .medium
            config.baseBackgroundColor = UIColor(Theme.panelDark)
            config.baseForegroundColor = UIColor(Theme.gold)
            control = UIPasteControl(configuration: config)
            super.init(frame: frame)
            pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.plainText.identifier, UTType.text.identifier])
            control.target = self
            addSubview(control)
        }
        required init?(coder: NSCoder) { fatalError() }
        /// the scale this view is drawn at in its window (the canvas's), taken back off the control
        override func layoutSubviews() {
            super.layoutSubviews()
            let k = bounds.width > 0 && window != nil ? convert(bounds, to: nil).width / bounds.width : 1
            control.transform = .identity
            control.bounds = CGRect(x: 0, y: 0, width: bounds.width * k, height: bounds.height * k)
            control.center = CGPoint(x: bounds.midX, y: bounds.midY)
            control.transform = CGAffineTransform(scaleX: 1 / k, y: 1 / k)
        }
        override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }
        override func paste(itemProviders: [NSItemProvider]) {
            guard let p = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
            _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                guard let text = obj as? String else { return }
                DispatchQueue.main.async { self.onPaste(text) }
            }
        }
    }
    func makeUIView(context: Context) -> Target { Target() }
    func updateUIView(_ view: Target, context: Context) { view.onPaste = onPaste }
}
