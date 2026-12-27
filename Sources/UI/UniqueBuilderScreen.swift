// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv UniqueTable (UniqueBuilderScreen.kt:70-215): one unique being put together - a UniqueTarget select box (the main
/// unique's targets are the non-modifier ones, a modifier's the modifier ones), the UniqueType select box with its search
/// field, the editable unique text, the type's documentation, one table per parameter (its known values to pick from, with
/// a search field, or "No known values") and the errors UniqueValidator finds in the text.
final class UniqueBuilderTable: ObservableObject, Identifiable {
    let id = UUID()
    let isMain: Bool
    /// `UniqueTarget.entries.filter { it.modifierType == None }` for the main unique, `!= None` for a modifier (:89-93)
    let targets: [UniqueTargetType]
    @Published private(set) var target: UniqueTargetType
    @Published private(set) var search = ""                      // uniqueSearchTextField
    @Published private(set) var types: [UniqueTypeInfo] = []      // uniqueSelectBox's items
    @Published private(set) var selected: UniqueTypeInfo? = nil   // uniqueSelectBox.selected
    @Published private(set) var text = "Unique"                   // uniqueTextField: TextField("Unique", skin)
    @Published private(set) var documentation: String? = nil      // documentationCell
    @Published private(set) var params: [Param] = []              // parameterSelectBoxTable
    @Published private(set) var errors: [RulesetError] = []       // uniqueErrorTable
    private let ruleset: Ruleset
    private let checker: UniqueParameterChecker
    private let onUniqueChange: () -> Void

    /// One parameter's table: "Parameter n: name", the known values (`parameterTypeMap[index].flatMap {
    /// getKnownValuesForAutocomplete }.toSet()`) in a select box narrowed by its search field
    struct Param: Identifiable {
        let id: Int
        let name: String
        /// the UniqueType whose text the box fills (the one selected when the table was built)
        let typeName: String
        let known: [String]
        var shown: [String]
        var selected: String?
        var search = ""
    }

    init(isMain: Bool, ruleset: Ruleset, checker: UniqueParameterChecker, onUniqueChange: @escaping () -> Void) {
        self.isMain = isMain
        self.ruleset = ruleset
        self.checker = checker
        self.onUniqueChange = onUniqueChange
        targets = UniqueTargetType.allCases.filter { isMain ? $0.modifierType == .none : $0.modifierType != .none }
        // `uniqueTargetsSelectBox.selected = UniqueTarget.Global` - SelectBox.setSelected falls back to the first item when
        // Global is not among them (a modifier's box: Conditional)
        target = targets.contains(.global) ? .global : targets[0]
        // :112 a modifier's init fills its list before uniqueSelectBox.onChange is added: the first type is selected quietly
        if !isMain { setUniqueSelectBoxItems(fire: false) }
    }

    /// :212-214 `initialize()`, once the table is in the screen's list: the list filled, its selection reported
    func initialize() { setUniqueSelectBoxItems(fire: true) }

    /// :136-146 setUniqueSelectBoxItems: the types the target takes, not deprecated, whose text holds the search (ignoring
    /// case). The selection is cleared and the first item set - a change - then the old type selected again when still
    /// listed; every change runs onUniqueSelected, so the text field, documentation and parameters are made anew for the
    /// type left selected. An empty list leaves nothing selected and the rest as it was.
    private func setUniqueSelectBoxItems(fire: Bool) {
        let old = selected
        let filtered = UniqueTypeInfo.all.filter {
            $0.canAccept(on: target) && !UniqueTypeInfo.deprecatedNames.contains($0.name)
                && (search.isEmpty || $0.text.range(of: search, options: .caseInsensitive) != nil)
        }
        types = filtered
        guard let first = filtered.first else { selected = nil; return }
        selected = old.flatMap { o in filtered.first { $0.name == o.name } } ?? first
        if fire { onUniqueSelected() }
    }

    /// uniqueTargetsSelectBox.onChange (:109-111) - choosing the selected target again is no change (Selection.choose)
    func chooseTarget(_ t: UniqueTargetType) {
        guard t != target else { return }
        target = t
        setUniqueSelectBoxItems(fire: true)
    }
    /// uniqueSearchTextField.onChange (:117-119)
    func setSearch(_ s: String) {
        search = s
        setUniqueSelectBoxItems(fire: true)
    }
    /// uniqueSelectBox.onChange (:113-115) - the selected type again is no change
    func chooseType(_ t: UniqueTypeInfo) {
        guard t.name != selected?.name else { return }
        selected = t
        onUniqueSelected()
    }
    /// uniqueTextField.onChange (:122-124): typing in the field
    func editText(_ s: String) {
        text = s
        updateUnique()
    }

    /// :150-194 onUniqueSelected: the type's text into the field, its documentation, a table per parameter
    private func onUniqueSelected() {
        guard let type = selected else { return }
        text = type.text
        updateUnique()
        let doc = UniqueTypeInfo.docDescriptions[type.name] ?? ""
        documentation = doc.isEmpty ? nil : doc
        params = Translations.placeholderParameters(Translations.removeConditionals(type.text)).enumerated().map { index, name in
            var seen = Set<String>()
            let known = (index < type.paramTypes.count ? type.paramTypes[index] : []).flatMap { checker.knownValues($0) }.filter { seen.insert($0).inserted }
            // SelectBox.setItems selects the first item (Selection.required) before onChange is added: shown, not written
            return Param(id: index, name: name, typeName: type.name, known: known, shown: known, selected: known.first)
        }
    }

    /// paramSelectBox.onChange (:175-181): the text field's parameters with this one replaced, filled into the type's text.
    /// Picking the value already selected is no change.
    func chooseParam(_ index: Int, _ value: String) {
        guard index < params.count, params[index].selected != value else { return }
        params[index].selected = value
        writeParam(index, value)
    }
    /// paramSearchTable.onChange (:185-188): the box keeps the known values holding the search; when its selection is not among
    /// them the first one is selected - a change, written into the text - and an empty list leaves nothing selected
    func setParamSearch(_ index: Int, _ s: String) {
        guard index < params.count else { return }
        params[index].search = s
        let filtered = params[index].known.filter { s.isEmpty || $0.range(of: s, options: .caseInsensitive) != nil }
        params[index].shown = filtered
        guard let first = filtered.first else { params[index].selected = nil; return }
        if let cur = params[index].selected, filtered.contains(cur) { return }
        params[index].selected = first
        writeParam(index, first)
    }
    private func writeParam(_ index: Int, _ value: String) {
        guard let type = UniqueTypeInfo.byName[params[index].typeName] else { return }
        var current = Translations.placeholderParameters(Translations.removeConditionals(text))
        let keys = Translations.placeholderParameters(Translations.removeConditionals(type.text))
        // Unciv indexes both lists unchecked (an IndexOutOfBounds when the text was edited down to fewer parameters)
        guard index < current.count, current.count >= keys.count else { return }
        current[index] = value
        // String.fillPlaceholders: every placeholder to "[]", then the first "[]" filled for each value in turn
        text = Translations.fillPlaceholders(type.text, current)
        updateUnique()
    }

    /// :196-208 updateUnique: `UniqueValidator(ruleset, tryFixUnknownUniques = true).checkUnique(Unique(text), null)`
    private func updateUnique() {
        errors = RulesetValidator.uniqueBuilderErrors(text, ruleset: ruleset)
        onUniqueChange()
    }
}

/// Unciv UniqueBuilderScreen (UniqueBuilderScreen.kt:32-68): a PickerScreen holding the main unique's table, the modifier
/// tables and "Add Modifier"; the bottom shows the unique with its modifiers (`main <modifier> <modifier>`) and "Copy to
/// clipboard". Opened from the mod checker with the ruleset that mod was checked on (ModCheckTab.openUniqueBuilder).
final class UniqueBuilderModel: ObservableObject {
    let ruleset: Ruleset
    let checker: UniqueParameterChecker
    @Published private(set) var main: UniqueBuilderTable! = nil
    @Published private(set) var modifiers: [UniqueBuilderTable] = []
    @Published private(set) var currentUniqueText = ""   // descriptionLabel
    @Published private(set) var copyVisible = false       // rightSideButton.isVisible

    init(ruleset: Ruleset) {
        self.ruleset = ruleset
        checker = UniqueParameterChecker(ruleset)
        main = UniqueBuilderTable(isMain: true, ruleset: ruleset, checker: checker) { [weak self] in self?.updateCurrentUniqueText() }
        main.initialize()
    }
    /// addModifierButton.onClick (:52-57)
    func addModifier() {
        let t = UniqueBuilderTable(isMain: false, ruleset: ruleset, checker: checker) { [weak self] in self?.updateCurrentUniqueText() }
        modifiers.append(t)
        t.initialize()
    }
    /// :61-67 updateCurrentUniqueText
    private func updateCurrentUniqueText() {
        guard let main else { return }
        currentUniqueText = main.text + modifiers.map { " <" + $0.text + ">" }.joined()
        copyVisible = true
    }
}

struct UniqueBuilderScreen: View {
    let onClose: () -> Void
    @StateObject private var model: UniqueBuilderModel

    init(ruleset: Ruleset, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _model = StateObject(wrappedValue: UniqueBuilderModel(ruleset: ruleset))
    }

    /// The store shots' `--unique-builder-steps`: modifiers added when the screen appears
    nonisolated(unsafe) static var shotModifiers = 0

    var body: some View {
        ReligionPickerFrame(onClose: onClose, okTitle: L("Copy to clipboard"), okEnabled: model.copyVisible,
                            onOK: { UIPasteboard.general.string = model.currentUniqueText }) {
            EmptyView()
        } content: {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    UniqueBuilderTableView(table: model.main)
                    ForEach(model.modifiers) { UniqueBuilderTableView(table: $0) }
                    Button(L("Add Modifier")) { model.addModifier() }.buttonStyle(ThemedButtonStyle(compact: true))
                }
                .frame(maxWidth: 820).frame(maxWidth: .infinity)
                .padding(.horizontal, 16).padding(.top, 54).padding(.bottom, 10)
            }
            .onAppear {
                // the store shots' `--unique-builder-search`: the main table searched, its error table brought into view
                guard let q = StoreShots.uniqueBuilderSearch else { return }
                model.main.setSearch(q)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo("errors-main", anchor: .bottom) }
            }
            }
        } description: {
            Text(model.currentUniqueText).font(Theme.body).foregroundStyle(Theme.cream).textSelection(.enabled)
        }
        .modifier(ActivationKey(key: .escape, action: onClose))   // PickerScreen's default close action takes Back
        .onAppear { for _ in 0..<Self.shotModifiers { model.addModifier() }; Self.shotModifiers = 0 }
    }
}

/// One UniqueTable, drawn our way: a panel per unique, the select boxes as buttons opening a list under them
private struct UniqueBuilderTableView: View {
    @ObservedObject var table: UniqueBuilderTable
    @State private var open: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: the target box and the unique box; row 2: the search field under the unique box
            HStack(alignment: .top, spacing: 8) {
                BuilderSelectBox(id: "target", open: $open, selected: table.target.rawValue, options: table.targets.map(\.rawValue)) {
                    if let t = UniqueTargetType(rawValue: $0) { table.chooseTarget(t) }
                }.frame(maxWidth: 200)
                VStack(alignment: .leading, spacing: 6) {
                    BuilderSelectBox(id: "type", open: $open, selected: table.selected?.text ?? "", options: table.types.map(\.text)) { text in
                        if let t = table.types.first(where: { $0.text == text }) { table.chooseType(t) }
                    }
                    BuilderField(placeholder: L("Search"), text: Binding(get: { table.search }, set: { table.setSearch($0) }))
                }
            }
            BuilderField(placeholder: "", text: Binding(get: { table.text }, set: { table.editText($0) }))
            if let doc = table.documentation {
                Text(doc).font(Theme.caption).foregroundStyle(Theme.creamDim).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
            }
            if !table.params.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(table.params) { p in paramTable(p) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Errors:")).font(Theme.heading(14)).foregroundStyle(Theme.gold)
                if table.errors.isEmpty {
                    Text(L("No errors!")).font(Theme.caption).foregroundStyle(Theme.cream)
                } else {
                    // each error `.toLabel()` - through tr(), which drops the square brackets of an untranslated text
                    ForEach(table.errors) { e in
                        Text(L(e.text)).font(Theme.caption).foregroundStyle(Theme.cream).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark))
            .id(table.isMain ? "errors-main" : table.id.uuidString)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.R.control).fill(Theme.fill))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.control).stroke(Theme.hairline, lineWidth: 1))
    }

    private func paramTable(_ p: UniqueBuilderTable.Param) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Parameter [\(p.id + 1)]: [\(p.name)]")).font(Theme.caption).foregroundStyle(Theme.cream)
            if p.known.isEmpty {
                Text(L("No known values")).font(Theme.caption).foregroundStyle(Theme.creamDim)
            } else {
                BuilderSelectBox(id: "param\(p.id)", open: $open, selected: p.selected ?? "", options: p.shown) { table.chooseParam(p.id, $0) }
                BuilderField(placeholder: L("Search"), text: Binding(get: { p.search }, set: { table.setParamSearch(p.id, $0) }))
            }
        }
        .padding(8).frame(width: 220, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark))
    }
}

/// A select box: the selected item on a button; the list opens under it, scrolling past a dozen items
private struct BuilderSelectBox: View {
    let id: String
    @Binding var open: String?
    let selected: String
    let options: [String]
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open = open == id ? nil : id } label: {
                HStack(spacing: 4) {
                    Text(selected).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: open == id ? "chevron.up" : "chevron.down")
                }.frame(maxWidth: .infinity)
            }.buttonStyle(ThemedButtonStyle(compact: true))
            if open == id {
                let list = LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                        Button { onPick(o); open = nil } label: {
                            HStack {
                                Image(systemName: o == selected ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.gold)
                                Text(o).font(Theme.caption).foregroundStyle(Theme.cream).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }.padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.uncivPlain)
                    }
                }.padding(8)
                Group {
                    if options.count > 12 { ScrollView { list }.frame(maxHeight: 260) } else { list }
                }.background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark))
            }
        }
    }
}

/// A text field in the builder's look: dark, rounded, no autocorrection (unique texts are typed as written)
private struct BuilderField: View {
    let placeholder: String
    @Binding var text: String
    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain).font(Theme.body).foregroundStyle(Theme.cream)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark))
            .overlay(RoundedRectangle(cornerRadius: Theme.R.row).stroke(Theme.hairline, lineWidth: 1))
    }
}
