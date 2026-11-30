// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

/// Unciv VictoryScreenIllustrations (victoryscreen/VictoryScreenIllustrations.kt): the victory screen's "Illustration" page,
/// shown only when a victory of the screen has a "Won", "Lost" or "Background" image under
/// "VictoryIllustrations/<victory>/" - which only a mod brings (the base game ships none). Its own row of tabs, one per
/// such victory sorted by translated name with its "VictoryTypeIcons/<victory>" image, over one holder the victory's
/// images are stacked in, faded over from the last victory's in 1.2 seconds.
/// The images are the mods' own, read where Unciv's ImageGetter.setNewRuleset packs them from: the permanent audiovisual
/// mods, then the game's ruleset mods, a later mod's image replacing an earlier one's (ImageGetter.kt:81-88).
enum VictoryIllustrations {
    static let basePath = "VictoryIllustrations"
    static let iconPath = "VictoryTypeIcons"
    /// Unciv `enablingImages`: any one of them makes a victory's page
    static let enablingImages = ["Won", "Lost", "Background"]
    /// Unciv `fadeDuration`
    static let fadeDuration = 1.2

    /// Unciv ImageGetter.imageExists / getDrawable for a mod image "<folder>/<name>": its png in the mods' Images folders
    /// (Images/ and every Images.<Name>/, Art.imageDirs), the last mod that has it winning
    static func imageURL(_ name: String) -> URL? {
        guard let slash = name.lastIndex(of: "/") else { return nil }
        let folder = String(name[..<slash]), file = String(name[name.index(after: slash)...]) + ".png"
        var found: URL? = nil
        for mod in UserSettings.visualMods + Ruleset.shared.mods {
            for dir in Art.imageDirs(mod: mod, rel: "Images/" + folder) {
                let u = dir.appendingPathComponent(file)
                if FileManager.default.fileExists(atPath: u.path) { found = u }
            }
        }
        return found
    }
    /// Unciv getImageName
    static func imageName(_ victory: VictoryDef, _ element: String) -> String { "\(basePath)/\(victory.name)/\(element)" }
    /// Unciv Victory.hasIllustrations
    static func hasIllustrations(_ victory: VictoryDef) -> Bool { enablingImages.contains { imageURL(imageName(victory, $0)) != nil } }
    /// Unciv enablePage: `civ.victoryManager.getVictoriesShownInVictoryScreen().any { it.hasIllustrations() }`
    static func enablePage(_ shown: [VictoryDef]) -> Bool { shown.contains(where: hasIllustrations) }

    /// Unciv victoryCompletePercent (VictoryScreenIllustrations.kt:228-288): points over a total, milestone by milestone -
    /// a milestone without sub-steps weighs 2 - as a whole percentage; `selectedCiv` decides whether the civ count is hidden.
    static func completePercent(_ s: GameState, _ victory: VictoryDef, _ civ: Civilization, selectedCiv: Civilization) -> Int {
        var points = 0, total = 0
        let hide = s.shouldHideCivCount(selectedCiv)
        for milestone in victory.milestones {
            let u = Unique(milestone)
            let completed = s.milestoneCompleted(milestone, by: civ)
            let milestonePoints: Int
            switch u.pattern {
            case "Add all [] in capital":
                total += victory.requiredSpaceshipParts.count
                milestonePoints = civ.spaceshipParts.values.reduce(0, +)   // currentsSpaceshipParts.sumValues()
            case "Destroy all players":
                total += hide ? s.settings.maxNumberOfPlayers : s.civs.filter { $0.isMajor }.count
                milestonePoints = s.civs.filter { $0.id != civ.id && $0.isMajor && civ.metCivs.contains($0.id) && s.isDefeated($0) }.count
            case "Capture all capitals":
                total += hide ? s.settings.maxNumberOfPlayers : s.cities.filter { $0.isOriginalCapital }.count
                milestonePoints = s.cities(of: civ.id).filter { $0.isOriginalCapital }.count
            case "Complete [] Policy branches":
                total += Int(u.params[0]) ?? 0
                milestonePoints = civ.completedBranches
            case "Have more [] than each player's []":
                let relevant = MilestoneProgress.relevantCivs(s, civ)
                total += hide ? s.settings.maxNumberOfPlayers - 1 : relevant.count
                milestonePoints = relevant.filter { MilestoneProgress.percent(s, u, civ, $0) > 100 }.count
            case "Become the world religion":
                total += s.civs.filter { $0.isMajor && $0.isAlive }.count
                // `religion?.takeUnless { it.isPantheon() }`, and civ.knows(it) - never the civ itself
                let religion = civ.religionName
                milestonePoints = religion.map { r in s.civs.filter { $0.isMajor && $0.isAlive && civ.metCivs.contains($0.id) && MilestoneProgress.isMajorityReligion(s, r, of: $0) }.count } ?? 0
            case "Have highest score after max turns":
                total += s.settings.maxTurns
                milestonePoints = min(s.uncivTurns, s.settings.maxTurns)
            case "Have at least [] []":
                let toDo = Int(u.params[0]) ?? 0   // getCountableToDo
                total += toDo
                milestonePoints = min(s.countable(u.params[1], GameState.UniqueContext(civId: civ.id)) ?? 0, toDo)
            default:
                total += 2
                milestonePoints = completed ? 2 : 0
            }
            points += milestonePoints
        }
        if total == 0 { return 0 }   // "no milestones, no points - e.g. game just started, there are no capitals"
        return points * 100 / total
    }

    /// Unciv selectVictory: the recorded victory's, else the one the selected civ is furthest in, then the one another
    /// living major is furthest in (stable, so the name order decides the rest)
    static func selectVictory(_ s: GameState, _ victories: [VictoryDef], selectedCiv: Civilization) -> String? {
        if let v = s.victoryData { return v.victoryType }
        let others = s.civs.filter { $0.id != selectedCiv.id && $0.isMajor && $0.isAlive }
        let keyed = victories.enumerated().map { e -> (v: VictoryDef, own: Int, best: Int, i: Int) in
            (e.element, completePercent(s, e.element, selectedCiv, selectedCiv: selectedCiv),
             others.map { completePercent(s, e.element, $0, selectedCiv: selectedCiv) }.max() ?? 0, e.offset)
        }
        return keyed.sorted { $0.own != $1.own ? $0.own > $1.own : $0.best != $1.best ? $0.best > $1.best : $0.i < $1.i }.first?.v.name ?? victories.first?.name
    }

    /// One layer of the holder: an image, or the won / lost text
    struct Layer: Identifiable {
        let id: String
        let image: UIImage?
        let text: String?
        let color: Color
    }
    /// Unciv getImages: with a recorded victory the "Won" image and the victory's victoryString in GOLD for the winner's own
    /// victory, else the "Lost" image with (for the recorded victory only) its defeatString in MAROON; before that the
    /// "Background", then for every milestone the selected civ has completed its image named by its text without the
    /// brackets, and for the spaceship milestone each part built (its name) and each count of it reached ("<part> <i>")
    static func layers(_ s: GameState, _ victory: VictoryDef, selectedCiv: Civilization) -> [Layer] {
        func image(_ element: String) -> UIImage? { imageURL(imageName(victory, element)).flatMap { UIImage(contentsOfFile: $0.path) } }
        if let data = s.victoryData {
            if victory.name == data.victoryType && selectedCiv.id == data.winningCiv {
                return [image("Won").map { Layer(id: "Won", image: $0, text: nil, color: .clear) },
                        Layer(id: "WonText", image: nil, text: victory.victoryString, color: gold)].compactMap { $0 }
            }
            let text = victory.name == data.victoryType ? victory.defeatString : nil
            return [image("Lost").map { Layer(id: "Lost", image: $0, text: nil, color: .clear) },
                    text.map { Layer(id: "LostText", image: nil, text: $0, color: maroon) }].compactMap { $0 }
        }
        var out: [Layer] = []
        func addIf(_ element: String, _ test: Bool) { if test, let i = image(element) { out.append(Layer(id: element, image: i, text: nil, color: .clear)) } }
        addIf("Background", true)
        for milestone in victory.milestones {
            addIf(milestone.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: ""), s.milestoneCompleted(milestone, by: selectedCiv))
            guard Unique(milestone).pattern == "Add all [] in capital" else { continue }
            // requiredSpaceshipPartsAsCounter: the parts in their first appearance's order, each with its count
            var order: [String] = [], required: [String: Int] = [:]
            for p in victory.requiredSpaceshipParts { if required[p] == nil { order.append(p) }; required[p, default: 0] += 1 }
            for key in order {
                let built = selectedCiv.spaceshipParts[key] ?? 0
                addIf(key, built > 0)
                for i in 1...max(1, required[key] ?? 0) where (required[key] ?? 0) >= i { addIf("\(key) \(i)", built >= i) }
            }
        }
        return out
    }
    /// libGDX Color.GOLD and Color.MAROON
    static let gold = Color(red: 1, green: 0xd7 / 255, blue: 0)
    static let maroon = Color(red: 0xb0 / 255, green: 0x30 / 255, blue: 0x60 / 255)
}

/// Unciv VictoryScreenIllustrations as a page: the victories' tabs and the faded holder. As Unciv's page object, the
/// victories with images, their tab icons and the initial choice are worked out once (its `victories`,
/// `completionPercentages` and `selectVictory()` are fields), and a victory's images are read when it is selected
/// (select → getImages); every activation fades the holder in from nothing (activated → select → FadeTo, the holder
/// cleared on deactivated).
struct VictoryIllustrationsPage: View {
    @ObservedObject var controller: GameController
    /// the victories shown in the victory screen (getVictoriesShownInVictoryScreen)
    let shown: [VictoryDef]
    @State private var victories: [VictoryDef] = []
    @State private var icons: [String: UIImage] = [:]
    @State private var selected: String? = nil
    /// the victory whose layers the holder shows - nil until the page's first fade, so it fades in from nothing
    @State private var showing: String? = nil
    @State private var layers: [VictoryIllustrations.Layer] = []

    private func select(_ name: String?) {
        let s = controller.state
        selected = name
        guard let v = victories.first(where: { $0.name == name }) else { return }
        let next = VictoryIllustrations.layers(s, v, selectedCiv: controller.selectedCiv)
        withAnimation(.easeInOut(duration: VictoryIllustrations.fadeDuration)) { layers = next; showing = v.name }
    }

    var body: some View {
        // "todo measure: 265f = PickerPane.bottomTable.height + ...": `maxHeight = stage.height - 265f`, Theme.stage
        let maxHeight = max(0, Theme.canvasHeight - Theme.stage(265))
        VStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(victories) { v in
                        Button { select(v.name) } label: {
                            HStack(spacing: 5) {
                                if let icon = icons[v.name] {
                                    Image(uiImage: icon).resizable().scaledToFit().frame(width: 20, height: 20)
                                }
                                Text(L(v.name))
                            }
                        }.buttonStyle(ThemedButtonStyle(filled: selected == v.name, compact: true))
                    }
                }
                // the holder: every layer the holder's room less 30, its aspect kept (FadeTo.addAndSize); the text at the bottom
                ZStack(alignment: .bottom) {
                    if let name = showing {
                        ForEach(layers) { layer in
                            Group {
                                if let i = layer.image {
                                    Image(uiImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                                        .padding(.horizontal, Theme.stage(15)).frame(maxWidth: .infinity, maxHeight: max(0, maxHeight - Theme.stage(30)))
                                } else if let t = layer.text {
                                    Text(L(t)).font(.system(size: 24 * Theme.fontScale)).foregroundStyle(layer.color)
                                        .multilineTextAlignment(.center).padding(.horizontal, Theme.stage(15)).frame(maxWidth: .infinity, maxHeight: max(0, maxHeight - Theme.stage(30)), alignment: .bottom)
                                }
                            }
                            .transition(.opacity)
                        }
                        .id(name)
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
                .allowsHitTesting(false)   // holder.touchable = Touchable.disabled
        }
        .onAppear {
            let s = controller.state
            if victories.isEmpty {
                // `.filter { it.hasIllustrations() }.sortedBy { it.name.tr(hideIcons = true) }`
                victories = shown.filter(VictoryIllustrations.hasIllustrations).sorted { L($0.name) < L($1.name) }
                for v in victories {
                    if let url = VictoryIllustrations.imageURL("\(VictoryIllustrations.iconPath)/\(v.name)"), let icon = UIImage(contentsOfFile: url.path) { icons[v.name] = icon }
                }
                selected = VictoryIllustrations.selectVictory(s, victories, selectedCiv: controller.selectedCiv)
            }
            showing = nil; layers = []   // deactivated: holder.clear()
            DispatchQueue.main.async { select(selected) }
        }
    }
}
