// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv ModManagementScreen: the installed and the downloadable mods under one ModManagementOptions - a filter text and a
/// category for both lists, a sort for each (SortType) - its texts Unciv's own.
struct ModManagerView: View {
    /// Unciv ModManagementOptions.SortType: the select box's label and the header's symbols (Fonts.sortUpArrow / sortDownArrow,
    /// Fonts.clock, Fonts.star, Fonts.status)
    enum SortType: CaseIterable {
        case name, nameDesc, date, dateDesc, stars, status
        var label: String {
            switch self { case .name: return "Name ↑"; case .nameDesc: return "Name ↓"; case .date: return "Date ↑"; case .dateDesc: return "Date ↓"
                          case .stars: return "Stars ↓"; case .status: return "Status ↓" }
        }
        var symbols: String {
            switch self { case .name: return "↑"; case .nameDesc: return "↓"; case .date: return "⌚↑"; case .dateDesc: return "⌚↓"
                          case .stars: return "✯↓"; case .status: return "◉↓" }
        }
        func next() -> SortType { let all = SortType.allCases; return all[(all.firstIndex(of: self)! + 1) % all.count] }
    }
    /// Unciv ModManagementScreen.cleanModName
    static func cleanModName(_ name: String) -> String { name.replacingOccurrences(of: "   ", with: " - ") }
    let onClose: () -> Void
    @State private var filterText = ""   // Unciv ModManagementOptions.textField: one filter for both lists
    @FocusState private var filterFocused: Bool
    /// Unciv ModManagementOptions.expander "Sort and Filter": `startsOutOpened = false`
    @State private var optionsOpen = false
    /// Unciv onlineModInfo: the online mods by name - at first those of the mod list cache (UncivFiles.loadModCache),
    /// replaced as each page of the search arrives - and their hasUpdate
    @State private var onlineInfo: [String: ModDownloader.Repo] = [:]
    @State private var onlineUpdated: Set<String> = []
    /// Unciv onlineModsTable: its rows as they were added - refreshOnlineModTable rebuilds it ("Download mod from URL",
    /// then the sorted, filtered mods); each page of the search only appends its own mods (addModInfoFromRepoSearch),
    /// and an incomplete query its red label
    private enum OnlineRowKind: Equatable { case urlButton, mod(String), incomplete }
    private struct OnlineRow: Identifiable { let id: Int; let kind: OnlineRowKind }
    @State private var onlineRows: [OnlineRow] = []
    @State private var rowSeq = 0
    /// Unciv installedModInfo: every ruleset of RulesetCache but the nameless one - the shipped base rulesets and the mods
    @State private var installedInfo: [String] = []
    /// Unciv installedModsTable: the rows refreshInstalledModTable last laid out
    @State private var installedRows: [String] = []
    /// Unciv excludedModAuthors (UncivFiles.loadExcludedModAuthors)
    @State private var excludedModAuthors: [String] = ModDownloader.loadExcludedModAuthors()
    @State private var started = false
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var repoSizes: [String: Int] = [:]   // Unciv ModInfoAndActionPane: fetched once a mod is tapped
    @State private var sizeAsked: Set<String> = []   // Unciv Repo.hasUpdatedSize
    /// Unciv ModUIData.hasUpdate of the installed mods: set as each search page arrives (addModInfoFromRepoSearch),
    /// cleared once the mod is downloaded again or deleted (unMarkUpdatedMod)
    @State private var hasUpdate: Set<String> = []
    /// Unciv's download buttons say "Downloading..." while they work and "Downloaded!" after (setStartingDownload /
    /// setFinishedDownload), each its own
    @State private var buttonText: [String: String] = [:]
    @State private var toast: String? = nil   // Unciv ToastPopup
    @State private var askTerms = false
    /// the mod (or, with an author, all of that author's) the "Hide" confirmation is about
    @State private var pendingHide: (name: String, url: String, author: String?)? = nil
    @State private var pendingReport: PendingReport? = nil   // "Report mod": the reason popup
    @State private var category = "unciv-mod"
    @State private var sortOnline = SortType.stars
    @State private var sortInstalled = SortType.name
    @State private var pendingRemoval: String? = nil   // Unciv ModManagementScreen: deleting a mod is confirmed first
    /// Unciv "Check [name]": OptionsPopup(this, OptionsPopupPages.ModCheck, subSelect = mod.name)
    @State private var checkingMod: String? = nil
    /// Unciv ModInfoAndActionPane.repoUrlToPreviewImage: a repository's preview, nil remembered for one that has none
    @State private var previewImages: [String: UIImage?] = [:]

    /// Unciv lastSelectedButton (tinted BLUE) and lastSyncMarkedButton - the same mod in the other list, tinted 7499ab
    private enum Sel: Equatable {
        case installed(String), online(String)
        var name: String { switch self { case .installed(let n), .online(let n): return n } }
        var key: String { switch self { case .installed(let n): return "i:" + n; case .online(let n): return "o:" + n } }
    }
    @State private var selection: Sel? = nil
    @State private var syncMark: Sel? = nil
    @State private var paneCleared = false          // Unciv deleteMod: `modActionTable.clear()`
    @State private var rightText: String? = nil     // PickerScreen.rightSideButton: Downloading... / Downloaded! / [..] was deleted.
    @State private var rightDisabled = false
    @State private var showURLPopup = false
    @State private var urlButtonText: String? = nil
    @State private var scrollTarget: String? = nil

    /// Unciv 4X's own mod page (21 Oct): one list at a time under two tabs, each scrolling on its own, and the chosen mod's
    /// details in a panel of their own beside it (under it on a narrow screen) that stays in view - where the three
    /// blocks scrolled together and a mod low in a list had its details far above. What each part shows and does is
    /// Unciv's ModManagementScreen's (the lists, their sorting and filter, the info pane, the action button).
    @State private var listTab: ListTab = .installed
    private enum ListTab: Hashable { case installed, online }

    var body: some View {
        ThemedSheet(L("Mods"), subtitle: nil, scrolls: false, onClose: close) {
            GeometryReader { g in
                let narrow = g.size.width < 560
                VStack(spacing: 10) {
                    optionsPanel
                    if narrow {
                        VStack(spacing: 10) {
                            listPanel.frame(maxHeight: .infinity)
                            detailPanel.frame(height: g.size.height * 0.42)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            listPanel.frame(maxWidth: .infinity)
                            detailPanel.frame(width: min(360, g.size.width * 0.42))
                        }
                    }
                }
            }
        }
        .reportPopup($pendingReport) { toast = $0 }
        .overlay { ToastView(text: $toast) }
        // Unciv 4X's own (App Store Guideline 1.2): the terms of use are agreed to before the online mod list loads
        .onAppear { if Moderation.termsAccepted { start() } else { askTerms = true } }
        .ugcTerms(isPresented: $askTerms, onAccept: { start() }, onDecline: close)
        .confirmPopup(pendingHide?.author.map { L("Hide all mods by [\($0)]? They will no longer be listed. You can undo this in Options > Multiplayer.") }
                      ?? L("Hide [\(Self.cleanModName(pendingHide?.name ?? ""))]? It will no longer be listed. You can undo this in Options > Multiplayer."),
                      isPresented: Binding(get: { pendingHide != nil }, set: { if !$0 { pendingHide = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingHide = nil }
            Button(L("Hide"), role: .destructive) {
                if let h = pendingHide {
                    if let a = h.author { Moderation.hideModAuthor(a) } else { Moderation.hideMod(name: Self.cleanModName(h.name), url: h.url) }
                    selection = nil
                    refreshOnlineModTable()
                }
                pendingHide = nil
            }
        }
        .onDisappear { searchTask?.cancel() }   // dispose: the search does not go on
        #if DEBUG
        // the StoreShots "mods" scene's `--entry <online mod>`: that mod chosen once the list has it (its info pane)
        .onChange(of: onlineRows.map(\.id)) { _, _ in
            if StoreShots.request?.scene == "mods", selection == nil, let r = onlineInfo.values.first(where: { Self.cleanModName($0.name) == Self.cleanModName(StoreShots.request!.entry) }) {
                DispatchQueue.main.async { onlineButtonAction(r) }
            }
        }
        #endif
        .sheet(isPresented: $showURLPopup) { urlPopup }
        // Unciv ConfirmPopup(question, confirmText = "Delete [name]", isConfirmPositive = false), then "[name] was deleted."
        .confirmPopup(L("Are you SURE you want to delete this mod?"), isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingRemoval = nil; rightDisabled = false }   // restoreDefault: the button again
            Button(L("Delete [\(Self.cleanModName(pendingRemoval ?? ""))]"), role: .destructive) {
                if let m = pendingRemoval {
                    deleteMod(m)
                    paneCleared = true; rightText = L("[\(Self.cleanModName(m))] was deleted."); rightDisabled = true
                }
                pendingRemoval = nil
            }
        }
        // Unciv OptionsPopup over the screen, on its "Locate mod errors" page with the mod in its search field
        .overlay {
            if let m = checkingMod {
                OptionsView(controller: nil, initialTab: "Locate mod errors", modSubSelect: m, onClose: { checkingMod = nil })
                    .background(Theme.bg.ignoresSafeArea())
            }
        }
    }

    /// Unciv ModManagementScreen.init: the installed mods read (refreshInstalledModInfo), both tables laid out - the
    /// online one from the cache - and the search started anew
    private func start() {
        guard !started else { return }
        started = true
        for m in ModDownloader.loadModCache() { onlineInfo[m.repo.name] = m.repo; if m.hasUpdate { onlineUpdated.insert(m.repo.name) } else { onlineUpdated.remove(m.repo.name) } }
        refreshInstalledModInfo()
        refreshInstalledModTable()
        refreshOnlineModTable()   // "Refresh table - chances are we have cached data..."
        reloadOnlineMods()        // "... and still try to get fresh data from online"
    }
    /// Unciv closeButton: a tileset that is gone with a deleted mod falls back to the first one there is
    private func close() {
        let sets = Art.shared.availableSets()
        if !sets.contains(Art.shared.tileSet), let first = sets.first { Art.shared.tileSet = first }
        searchTask?.cancel()
        onClose()
    }

    /// The two lists as tabs, the tapped tab again stepping its sort (Unciv's header click: installedHeaderClicked - the
    /// next sort but Stars - and onlineHeaderClicked), the list in a scroll view of its own
    private var listPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                tabButton(.installed, L("Current mods"), sortInstalled.symbols) {
                    repeat { sortInstalled = sortInstalled.next() } while sortInstalled == .stars; refreshInstalledModTable()
                }
                tabButton(.online, L("Downloadable mods"), sortOnline.symbols) { sortOnline = sortOnline.next(); refreshOnlineModTable() }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    Group { if listTab == .installed { installedColumn } else { onlineColumn } }
                        .padding(.vertical, 4)
                }
                .onChange(of: scrollTarget) { _, t in
                    guard let t else { return }
                    withAnimation { proxy.scrollTo(t, anchor: .center) }
                    scrollTarget = nil
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.R.card).fill(Theme.panelDark.opacity(0.5)))
    }
    private func tabButton(_ tab: ListTab, _ title: String, _ sortSymbols: String, resort: @escaping () -> Void) -> some View {
        Button { if listTab == tab { resort() } else { listTab = tab } } label: {
            HStack(spacing: 4) {
                Text(title).font(Theme.heading(14)).lineLimit(1).minimumScaleFactor(0.8)
                if listTab == tab { Text(sortSymbols).font(Theme.small) }
            }
            .foregroundStyle(listTab == tab ? Theme.panelDark : Theme.cream)
            .padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity)
            .background(Capsule().fill(listTab == tab ? Theme.gold : Theme.panelLight))
        }.buttonStyle(.uncivPlain)
    }
    /// The chosen mod: its name and the action (Delete / Download / Update - Unciv's rightSideButton) on top, then
    /// Unciv's info pane and the description (showModDescription), all in a scroll view of its own
    private var detailPanel: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let sel = selection {
                    Text(L(Self.cleanModName(sel.name))).font(Theme.heading(18)).foregroundStyle(Theme.gold)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    Button(rightText ?? rightLabel(sel)) { rightAction(sel) }
                        .buttonStyle(ThemedButtonStyle(filled: true, destructive: { if case .installed = sel, rightText == nil { return true }; return false }(), compact: true))
                        .disabled(rightDisabled)
                    infoPane
                    if !descriptionText.isEmpty {
                        Text(descriptionText).font(Theme.small).foregroundStyle(Theme.cream)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                } else if let t = rightText {
                    Text(t).font(Theme.small).foregroundStyle(Theme.creamDim).frame(maxWidth: .infinity)
                } else {
                    Text(L("Choose a mod to see its details")).font(Theme.small).foregroundStyle(Theme.creamDim)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 24)
                }
            }
            .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: Theme.R.card).fill(Theme.panelDark.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.card).stroke(Theme.goldDim.opacity(0.5), lineWidth: 1))
    }

    /// Unciv ModManagementOptions.expander: "Sort and Filter" (closed at first) - Filter: with the search icon, Category:,
    /// Sort Current:, Sort Downloadable:
    private var optionsPanel: some View {
        Expander(L("Sort and Filter"), open: $optionsOpen, compact: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Filter:")).font(Theme.small)
                    TextField(L("Enter search text"), text: $filterText).textFieldStyle(.roundedBorder).font(Theme.small)
                        .focused($filterFocused).onSubmit(searchActivated)
                    Button(action: searchActivated) { ArtIcon(name: "Search", folder: "OtherIcons", fallback: "magnifyingglass", size: 22) }.buttonStyle(.uncivPlain)
                }
                HStack {
                    Text(L("Category:")).font(Theme.small); Spacer()
                    Menu(L(ModDownloader.categories.first { $0.topic == category }?.label ?? "")) {
                        ForEach(ModDownloader.categories, id: \.topic) { c in Button(L(c.label)) { category = c.topic; refreshInstalledModTable(); refreshOnlineModTable() } }
                    }.font(Theme.small).tint(Theme.gold)
                }
                HStack {
                    Text(L("Sort Current:")).font(Theme.small); Spacer()
                    Menu(L(sortInstalled.label)) { ForEach(SortType.allCases.filter { $0 != .stars }, id: \.self) { t in Button(L(t.label)) { sortInstalled = t; refreshInstalledModTable() } } }.font(Theme.small).tint(Theme.gold)
                }
                HStack {
                    Text(L("Sort Downloadable:")).font(Theme.small); Spacer()
                    Menu(L(sortOnline.label)) { ForEach(SortType.allCases, id: \.self) { t in Button(L(t.label)) { sortOnline = t; refreshOnlineModTable() } } }.font(Theme.small).tint(Theme.gold)
                }
            }
        }
    }
    /// Unciv ModManagementOptions searchIcon.onActivation (also Return): an open expander applies the filter to both lists,
    /// a closed one gets the text field focused; either way the expander toggles. The text applies only then - and
    /// whenever a list is laid out again (a sort, the category).
    private func searchActivated() {
        if optionsOpen { refreshInstalledModTable(); refreshOnlineModTable() } else { filterFocused = true }
        withAnimation(.linear(duration: 0.2)) { optionsOpen.toggle() }
    }

    /// Unciv ModDecoratedButton: a text button - the name (ModUIData.buttonText) and the categories its topics name under it
    /// in a smaller font - and, for an installed mod, the state images beside it (permanent audiovisual, update available)
    private func modButton(_ sel: Sel, text: String, topics: [String], visual: Bool = false, update: Bool = false, id: String? = nil, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(text).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.leading)
                    let cats = Self.categoryText(topics)
                    if !cats.isEmpty { Text(cats).font(Theme.small).foregroundStyle(Theme.creamDim) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)   // (21 Oct: full-width rows in the list)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: Theme.R.chip).fill(selection == sel ? Theme.accent.opacity(0.55) : syncMark == sel ? Theme.accent.opacity(0.28) : Theme.panelLight))
                .overlay(RoundedRectangle(cornerRadius: Theme.R.chip).stroke(Theme.hairline, lineWidth: 1))
            }.buttonStyle(.uncivPlain)
            if case .installed = sel {
                // ModStateImages: UnitPromotionIcons/Scouting for a permanent audiovisual mod, OtherIcons/ModUpdate for an update
                VStack(spacing: 0) {
                    if visual { ArtIcon(name: "Scouting", folder: "PromotionIcons", fallback: "eye", size: 16) }
                    if update { ArtIcon(name: "ModUpdate", folder: "OtherIcons", fallback: "arrow.down.circle", size: 16) }
                }.frame(minWidth: 16)
            }
        }
        .id(id ?? sel.key)
    }

    private var installedColumn: some View {
        VStack(alignment: .center, spacing: 8) {
            ForEach(installedRows, id: \.self) { m in
                modButton(.installed(m), text: L(Self.cleanModName(m)), topics: ModDownloader.installedTopics(m),
                          visual: UserSettings.visualMods.contains(m), update: hasUpdate.contains(m)) { installedButtonAction(m) }
            }
        }.frame(maxWidth: .infinity)
    }

    private var onlineColumn: some View {
        VStack(alignment: .center, spacing: 8) {
            ForEach(onlineRows) { row in
                switch row.kind {
                // Unciv refreshOnlineModTable: the "Download mod from URL" button heads the online list and opens its own popup
                case .urlButton:
                    Button(L("Download mod from URL")) { urlText = ""; urlButtonText = nil; showURLPopup = true }.buttonStyle(ThemedButtonStyle(compact: true))
                case .mod(let name):
                    let r = onlineInfo[name]
                    // ModUIData(repo).buttonText: the name, " - {Updated}" for an update
                    modButton(.online(name), text: L(Self.cleanModName(name) + (onlineUpdated.contains(name) ? " - {Updated}" : "")), topics: r?.topics ?? [],
                              id: "o:\(name)#\(row.id)") { if let r { onlineButtonAction(r) } }
                // Unciv markOnlineQueryIncomplete: a red label that runs the query again when tapped
                case .incomplete:
                    Button { reloadOnlineMods() } label: { Text(L("Online query result is incomplete")).font(Theme.caption).foregroundStyle(Theme.danger) }.buttonStyle(.uncivPlain)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    /// Unciv ModInfoAndActionPane: the preview, "Author: [..]", the size, "Open Github page", "{Updated}: "; for an installed
    /// mod (refreshInstalledModActions) then the permanent audiovisual checkbox, "Check [name]" and "Update [name]"
    @ViewBuilder private var infoPane: some View {
        if let sel = selection, !paneCleared {
            VStack(spacing: 10) {
                switch sel {
                case .installed(let m):
                    // addUncivLogo for a shipped ruleset (our own logo in place of Unciv's banner); addLocalPreviewImage: the
                    // mod folder's preview.jpg or preview.png
                    let builtin = ModDownloader.builtinRulesetDirectory(m) != nil && ModDownloader.installedModUrl(m).isEmpty
                    let folder = Ruleset.modsDirectory.appendingPathComponent(m)
                    if builtin, let img = UIImage(named: "LaunchLogo") {
                        previewView(img)
                    } else if !builtin, let img = UIImage(contentsOfFile: folder.appendingPathComponent("preview.jpg").path) ?? UIImage(contentsOfFile: folder.appendingPathComponent("preview.png").path) {
                        previewView(img)
                    }
                    infoLines(branch: ModDownloader.installedBranch(m), author: ModDownloader.installedAuthor(m), size: ModDownloader.installedModSize(m), url: ModDownloader.installedModUrl(m), updated: ModDownloader.installedLastUpdated(m))
                    if !builtin { moderationButtons(name: m, url: ModDownloader.installedModUrl(m), author: ModDownloader.installedAuthor(m), online: false) }
                    if Ruleset.isAudioVisualMod(m) {
                        Toggle(L("Permanent audiovisual mod"), isOn: Binding(get: { UserSettings.visualMods.contains(m) }, set: { on in
                            var mods = UserSettings.visualMods.filter { $0 != m }
                            if on { mods.append(m) }
                            UserSettings.visualMods = mods
                            if sortInstalled == .status { refreshInstalledModTable() }
                        })).font(Theme.small).tint(Theme.gold).fixedSize()
                    }
                    Button(L("Check [\(Self.cleanModName(m))]")) { checkingMod = m }.buttonStyle(ThemedButtonStyle(compact: true))
                    // addUpdateModButton: only for a mod with an update; postAction refreshInstalledModActions
                    if hasUpdate.contains(m), let r = onlineInfo[m] {
                        Button(buttonText["u:" + m] ?? L("Update [\(Self.cleanModName(m))]")) { install(r, key: "u:" + m) }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(buttonText["u:" + m] != nil)
                    }
                case .online(let name):
                    if let r = onlineInfo[name] {
                        // addPreviewImage: the repository's preview.jpg/png or the owner's avatar, fetched once per url
                        if let cached = previewImages[r.html_url], let img = cached { previewView(img) }
                        // the search result's own `size` until getRepoSize answers (updateSize)
                        infoLines(branch: r.default_branch, author: r.owner?.login ?? "", size: repoSizes[r.name] ?? r.size, url: r.html_url, updated: r.pushed_at ?? "")
                        moderationButtons(name: r.name, url: r.html_url, author: r.owner?.login ?? "", online: true)
                    }
                }
            }.frame(maxWidth: .infinity)
        }
    }
    /// Unciv 4X's own (App Store Guideline 1.2): "Report mod" e-mails us the mod (ReportMail); an online mod can also be
    /// hidden from the list, alone or with all of its author's (Moderation.hiddenMods, undone in Options > Multiplayer)
    @ViewBuilder private func moderationButtons(name: String, url: String, author: String, online: Bool) -> some View {
        Button(L("Report mod")) {
            let clean = Self.cleanModName(name)
            pendingReport = PendingReport { ReportMail.modBody(name: clean, url: url, author: author, reason: $0, details: $1) }
        }.buttonStyle(ThemedButtonStyle(compact: true))
        if online && !url.isEmpty {
            Button(L("Hide mod")) { pendingHide = (name, url, nil) }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
            if !author.isEmpty {
                Button(L("Hide all mods by [\(author)]")) { pendingHide = (name, url, author) }.buttonStyle(ThemedButtonStyle(destructive: true, compact: true))
            }
        }
    }
    /// Unciv setTextureAsPreview: the image at its own size, scaled down to fit 200 (maxAllowedPreviewImageSize)
    private func previewView(_ img: UIImage) -> some View {
        let largest = max(img.size.width, img.size.height), ratio = largest > 200 ? 200 / largest : 1
        return Image(uiImage: img).resizable().frame(width: img.size.width * ratio, height: img.size.height * ratio)
    }
    @ViewBuilder private func infoLines(branch: String, author: String, size: Int, url: String, updated: String) -> some View {
        // 5.0.11: the branch is told where it is not the usual one
        if !["", "master", "main"].contains(branch) { Text(L("Branch: [\(branch)]")).font(Theme.small) }
        if !author.isEmpty { Text(L("Author: [\(author)]")).font(Theme.small) }
        let sizeText = ModDownloader.sizeText(size)
        Text(sizeText.isEmpty ? "" : L(sizeText)).font(Theme.small).padding(.bottom, 15)
        // githubButton: opens the page; its right click (a long press here) copies the link
        if !url.isEmpty, let link = URL(string: url) {
            Button(L("Open Github page")) { UIApplication.shared.open(link) }.buttonStyle(ThemedButtonStyle(compact: true))
                .simultaneousGesture(LongPressGesture().onEnded { _ in UIPasteboard.general.string = url; toast = L("Link copied to clipboard") })
        }
        if !updated.isEmpty, let d = UncivDateFormat.parseDate(updated) { Text(L("Updated") + ": " + UncivDateFormat.formatDate(d)).font(Theme.small) }
    }

    private func rightLabel(_ sel: Sel) -> String {
        switch sel {
        case .installed(let m): return L("Delete [\(Self.cleanModName(m))]")
        case .online(let n): return hasUpdate.contains(n) ? L("Update [\(Self.cleanModName(n))]") : L("Download [\(Self.cleanModName(n))]")
        }
    }
    private func rightAction(_ sel: Sel) {
        switch sel {
        case .installed(let m): rightDisabled = true; pendingRemoval = m
        case .online(let n):
            guard let r = onlineInfo[n] else { return }
            rightText = L("Downloading..."); rightDisabled = true   // setStartingDownload
            Task { @MainActor in
                await downloadMod(r) { msg in rightText = msg }   // state.message(progress)
                // postAction = setFinishedDownload, after a failure too; not re-enabled - changing selection does (an
                // update moved the selection to the installed mod, whose button is enabled again)
                rightText = L("Downloaded!")
            }
        }
    }
    /// Unciv showModDescription: the online description, then on a new line the installed one
    private var descriptionText: String {
        guard let name = selection?.name else { return "" }
        // ModUIData(repo): description or "-{No description provided}-", then "[stars]✯"
        let online = onlineInfo[name].map { ($0.description ?? L("-{No description provided}-")) + "\n" + L("[\($0.stargazers_count)]") + "✯" } ?? ""
        // ModUIData(ruleset): "Installed" and the ruleset's getSummary
        let local: String = installedInfo.contains(name) ? { let sm = ModDownloader.installedSummary(name); return L("Installed") + (sm.isEmpty ? "" : ": " + sm) }() : ""
        return online + (online.isEmpty || local.isEmpty ? "" : "\n") + local
    }

    /// Unciv syncSelected: the tapped button turns BLUE, and the same mod in the other list is scrolled to and marked
    private func select(_ sel: Sel) {
        selection = sel; paneCleared = false; rightText = nil; rightDisabled = false
        let other: Sel
        switch sel { case .installed(let n): other = .online(n); case .online(let n): other = .installed(n) }
        // `modButtons[modNameToData[modName]]`: the newest button of that mod (a page may have added it after the cached one)
        if case .online(let n) = other, let row = onlineRows.last(where: { $0.kind == .mod(n) }) { syncMark = other; scrollTarget = "o:\(n)#\(row.id)" }
        else if case .installed(let n) = other, installedRows.contains(n) { syncMark = other; scrollTarget = other.key }
        else { syncMark = nil }
    }
    /// Unciv installedButtonAction: "Delete [name]", enabled only for a ruleset with a folder (not a shipped one)
    private func installedButtonAction(_ m: String) {
        select(.installed(m))
        rightDisabled = ModDownloader.builtinRulesetDirectory(m) != nil
    }
    /// Unciv onlineButtonAction: select and sync, the size asked for once, the right-hand button "Download"/"Update"
    private func onlineButtonAction(_ r: ModDownloader.Repo) { select(.online(r.name)); fetchSize(r); fetchPreview(r) }

    @State private var urlText = ""
    /// Unciv getDownloadFromUrlButton's Popup: the prompt, a text field, "Paste from clipboard", "Download" and Close
    private var urlPopup: some View {
        VStack(spacing: 12) {
            Text(L("Please enter the mod repository -or- archive zip -or- branch -or- release -or- commit url:")).font(Theme.body).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
            TextField("", text: $urlText).textFieldStyle(.roundedBorder).font(Theme.small).frame(maxWidth: 420)
            Button(L("Paste from clipboard")) { urlText = UIPasteboard.general.string ?? "" }.buttonStyle(ThemedButtonStyle(compact: true))
            Button(urlButtonText ?? L("Download")) { installFromURL() }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(urlButtonText != nil)
            Button(L("Close")) { showURLPopup = false }.buttonStyle(ThemedButtonStyle(compact: true))
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
        .overlay { ToastView(text: $toast) }
    }

    /// Unciv refreshInstalledModInfo: every ruleset RulesetCache holds - the shipped base rulesets and each mod
    private func refreshInstalledModInfo() {
        installedInfo = Ruleset.builtinBaseRulesets + Ruleset.availableMods().filter { !Ruleset.builtinBaseRulesets.contains($0) }
    }
    /// Unciv ModUIData.matchesFilter for an installed ruleset: its ModOptions' topics and author
    private func installedMatches(_ m: String) -> Bool {
        ModDownloader.matchesFilter(name: m, author: ModDownloader.installedAuthor(m), topics: ModDownloader.installedTopics(m), text: filterText, topic: category)
    }
    /// Unciv refreshInstalledModTable: the installed list under the chosen sort, through ModUIData.matchesFilter - the
    /// category (the ModOptions' topics) and the text in the name or the author
    private func refreshInstalledModTable() {
        // Unciv ModUIData.stateSortWeight: an update and visual 3, an update 2, visual 1
        func weight(_ m: String) -> Int { (hasUpdate.contains(m) ? 2 : 0) + (UserSettings.visualMods.contains(m) ? 1 : 0) }
        func byName(_ a: String, _ b: String) -> ComparisonResult { a.compare(b, options: .caseInsensitive) }
        let matching = installedInfo.filter(installedMatches)
        switch sortInstalled {
        case .nameDesc: installedRows = matching.sorted { byName($1, $0) == .orderedAscending }
        // Unciv sortByDate / sortByDateDesc: ModUIData.lastUpdated() - the ModOptions' lastUpdated, compared as a string
        case .date: installedRows = matching.sorted { ModDownloader.installedLastUpdated($0) < ModDownloader.installedLastUpdated($1) }
        case .dateDesc: installedRows = matching.sorted { ModDownloader.installedLastUpdated($0) > ModDownloader.installedLastUpdated($1) }
        case .status: installedRows = matching.sorted { a, b in weight(a) != weight(b) ? weight(a) > weight(b) : byName(a, b) == .orderedAscending }
        default: installedRows = matching.sorted { byName($0, $1) == .orderedAscending }
        }
    }
    /// Unciv ModUIData.matchesFilter of an online mod, and the excluded authors refreshOnlineModTable / addModInfoFromRepoSearch skip
    private func onlineShown(_ r: ModDownloader.Repo) -> Bool {
        ModDownloader.matchesFilter(name: r.name, author: r.owner?.login ?? "", topics: r.topics ?? [], text: filterText, topic: category)
            && !excludedModAuthors.contains(r.owner?.login ?? "")
            && !Moderation.isModHidden(author: r.owner?.login ?? "", url: r.html_url)   // Unciv 4X's own (App Store Guideline 1.2)
    }
    private func newRow(_ kind: OnlineRowKind) -> OnlineRow { rowSeq += 1; return OnlineRow(id: rowSeq, kind: kind) }
    /// Unciv ModManagementScreen.refreshOnlineModTable: "Download mod from URL", then every online mod that passes the
    /// filter, sorted - Stars (most first, then the name), Date (pushed_at), Name or Status
    private func refreshOnlineModTable() {
        func byName(_ a: ModDownloader.Repo, _ b: ModDownloader.Repo) -> ComparisonResult { a.name.compare(b.name, options: .caseInsensitive) }
        // an online entry's ModUIData(repo, isUpdated): not visual, hasUpdate as the page found it (stateSortWeight 2 or 0)
        func weight(_ r: ModDownloader.Repo) -> Int { onlineUpdated.contains(r.name) ? 2 : 0 }
        let matching = onlineInfo.values.filter(onlineShown)
        let sorted: [ModDownloader.Repo]
        switch sortOnline {
        case .name: sorted = matching.sorted { byName($0, $1) == .orderedAscending }
        case .nameDesc: sorted = matching.sorted { byName($1, $0) == .orderedAscending }
        case .date: sorted = matching.sorted { ($0.pushed_at ?? "") < ($1.pushed_at ?? "") }   // Unciv sortByDate: lastUpdated() = pushed_at
        case .dateDesc: sorted = matching.sorted { ($0.pushed_at ?? "") > ($1.pushed_at ?? "") }
        case .status: sorted = matching.sorted { a, b in weight(a) != weight(b) ? weight(a) > weight(b) : byName(a, b) == .orderedAscending }
        // Unciv sortByStars: `10 * (stars2 - stars1) + name1.compareTo(name2, true).sign`
        case .stars: sorted = matching.sorted { a, b in a.stargazers_count != b.stargazers_count ? a.stargazers_count > b.stargazers_count : byName(a, b) == .orderedAscending }
        }
        onlineRows = [newRow(.urlButton)] + sorted.map { newRow(.mod($0.name)) }
    }
    /// Unciv reloadOnlineMods → tryDownloadPage → addModInfoFromRepoSearch: page after page, each repository noted (an
    /// installed copy with an update marked), the ones that pass the filter appended to the table or put in their cached row's place, the cache
    /// written; the last page, when GitHub marks it incomplete, adds the red label. A failing query is only logged.
    private func reloadOnlineMods() {
        searchTask?.cancel()
        searchTask = Task { @MainActor in
            do {
                let incomplete = try await ModDownloader.fetchAllMods { page, updated in
                    for repo in page {
                        if updated.contains(repo.name) { hasUpdate.insert(repo.name); onlineUpdated.insert(repo.name) } else { onlineUpdated.remove(repo.name) }
                        onlineInfo[repo.name] = repo
                        // addOrReplaceOnlineModButton (5.0.12): a row the cached list already shows stays where it is, with the new data
                        if let i = onlineRows.firstIndex(where: { $0.kind == .mod(repo.name) }) { if !onlineShown(repo) { onlineRows.remove(at: i) } }
                        else if onlineShown(repo) { onlineRows.append(newRow(.mod(repo.name))) }
                    }
                    let cache = onlineInfo.values.map { ModDownloader.CachedMod(repo: $0, hasUpdate: onlineUpdated.contains($0.name)) }
                    Task.detached { ModDownloader.saveModCache(cache) }   // "Cache mod list"
                }
                if incomplete { onlineRows.append(newRow(.incomplete)) }
            } catch { print("Could not download mod list: \(error)") }
        }
    }
    /// Unciv getDownloadFromUrlButton's "Download" (ModManagementScreen.kt:413-448): setStartingDownload while
    /// GithubAPI.Repo.parseUrl reads the link - nil is the toast "«RED»{Invalid link!}«»" and "Download" again - else
    /// downloadMod with the parsed repository, its progress on the button, and the popup closes after
    private func installFromURL() {
        urlButtonText = L("Downloading...")
        let text = urlText
        Task { @MainActor in
            guard let repo = await ModDownloader.parseUrl(text) else { toast = "«RED»\(L("Invalid link!"))«»"; urlButtonText = nil; return }
            await downloadMod(repo) { msg in urlButtonText = msg }
            urlButtonText = nil; showURLPopup = false
        }
    }
    /// Unciv ModManagementScreen.onlineButtonAction: `if (!repo.hasUpdatedSize) { hasUpdatedSize = true; getRepoSize }`
    private func fetchSize(_ r: ModDownloader.Repo) {
        guard !sizeAsked.contains(r.name) else { return }
        sizeAsked.insert(r.name)
        Task { if let kB = await ModDownloader.repoSize(r) { repoSizes[r.name] = kB } }
    }
    /// Unciv ModInfoAndActionPane.addPreviewImage: only for an http link, once per repository url
    private func fetchPreview(_ r: ModDownloader.Repo) {
        let url = r.html_url
        guard url.hasPrefix("http"), previewImages[url] == nil else { return }
        previewImages[url] = .some(nil)
        Task { @MainActor in
            let data = await ModDownloader.previewImageData(repoUrl: url, defaultBranch: r.default_branch, avatarUrl: r.owner?.avatar_url)
            previewImages[url] = .some(data.flatMap { UIImage(data: $0) })
        }
    }
    /// Unciv onlineButtonAction's and refreshInstalledModActions' download: "Downloading..." on the button, downloadMod,
    /// then the online button says "Downloaded!" (setFinishedDownload) and the installed one is rebuilt
    private func install(_ r: ModDownloader.Repo, key: String) {
        buttonText[key] = L("Downloading...")
        // 5.0.10: an installed mod is updated from the branch it came from, not from the repository's default one
        var r = r
        let branch = ModDownloader.installedBranch(r.name)
        if !branch.isEmpty { r.default_branch = branch }
        Task { @MainActor [r] in
            await downloadMod(r) { msg in buttonText[key] = msg }   // state.message(progress) on the button
            buttonText[key] = nil   // refreshInstalledModActions(mod) rebuilds it
        }
    }
    /// Unciv ModManagementScreen.downloadMod (:548-587): an UncivShowableException's own message as a toast, anything
    /// else "Could not download [name]" with the repository's name
    @discardableResult private func downloadMod(_ r: ModDownloader.Repo, progress: (@MainActor (String) -> Void)? = nil) async -> Bool {
        do { let name = try await ModDownloader.install(r, progress: progress); await afterDownload(name); return true }
        catch let e as ModDownloader.ModError where e.errorDescription != nil { toast = e.errorDescription }
        catch { toast = L("Could not download [\(r.name)]") }
        return false
    }
    /// Unciv ModManagementScreen.downloadMod once the files are in place: the toast "[name] Downloaded!" and
    /// reloadCachesAfterModChange - the mod's ruleset loaded again (RulesetCache.reloadSingleRuleset); a mod that fails
    /// to load replaces it with "{[name] was downloaded, but is defective!}\n{For more information, see Options-Locate mod
    /// errors.}" - a mod whose ModOptions has "Should only be used as permanent audiovisual mod" joins visualMods,
    /// updateInstalledModUIData (an installed button already there is "clicked": the selection moves to it),
    /// refreshInstalledModTable, the selected button synced with the new entry, unMarkUpdatedMod.
    private func afterDownload(_ name: String) async {
        Ruleset.reloadRulesets()
        let base = Ruleset.currentBaseRuleset
        // (RulesetCache.reloadSingleRuleset loads a base-ruleset mod on its own)
        let isBase = Ruleset.isBaseRulesetMod(name)
        let defective = await Task.detached { (try? (isBase ? Ruleset(named: name, mods: []) : Ruleset(named: base, mods: [name]))) == nil }.value
        toast = defective ? L("{[\(name)] was downloaded, but is defective!}") + "\n" + L("{For more information, see Options-Locate mod errors.}") : L("[\(name)] Downloaded!")
        Translations.shared.reloadModTranslations()   // Unciv reloadCachesAfterModChange: tryReadTranslationForCurrentLanguage
        if Ruleset.modOptionUniques(of: name).contains(where: { $0.pattern == "Should only be used as permanent audiovisual mod" }), !UserSettings.visualMods.contains(name) {
            UserSettings.visualMods = UserSettings.visualMods + [name]
        }
        // updateInstalledModUIData: the button of an installed copy is clicked (installedButtonAction)
        let hadButton = installedRows.contains(name)
        if !installedInfo.contains(name) { installedInfo.append(name) }
        if hadButton { installedButtonAction(name) }
        refreshInstalledModTable()
        // `lastSelectedButton?.let { syncOnlineSelected(repoName, it) }`: the same mod in the installed list is marked
        if case .online = selection, installedRows.contains(name) { syncMark = .installed(name); scrollTarget = "i:" + name }
        unMarkUpdatedMod(name)
    }
    /// Unciv unMarkUpdatedMod: the installed and the online entry lose their update mark; a list sorted by Status is laid out again
    private func unMarkUpdatedMod(_ name: String) {
        hasUpdate.remove(name)
        onlineUpdated.remove(name)
        if sortInstalled == .status { refreshInstalledModTable() }
        if sortOnline == .status { refreshOnlineModTable() }
    }
    /// Unciv deleteMod: the folder goes, the caches are read again (RulesetCache.remove, the tilesets, the images, the
    /// translations), the mod leaves installedModInfo, unMarkUpdatedMod, refreshInstalledModTable. The permanent
    /// audiovisual choice stays ("re-evaluate here or remove the setting in the delete code" - Unciv keeps it).
    private func deleteMod(_ m: String) {
        ModDownloader.remove(m)
        Ruleset.reloadRulesets()
        Translations.shared.reloadModTranslations()
        installedInfo.removeAll { $0 == m }
        unMarkUpdatedMod(m)
        refreshInstalledModTable()
    }
    /// Unciv ModDecoratedButton: the categories but All mods whose topic the mod has, in ModCategories order, joined with ", "
    static func categoryText(_ topics: [String]) -> String {
        ModDownloader.categories.dropFirst().filter { topics.contains($0.topic) }.map { L($0.label) }.joined(separator: ", ")
    }
}
