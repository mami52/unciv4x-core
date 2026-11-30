// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Unciv TileInfoTable: the tile's yields on top (tap → per-source breakdown popup), then the tile description lines,
/// rendered like MarkupRenderer with `worldScreen.openCivilopedia` as the link action: a line with a link opens its Civilopedia entry.
/// Unciv's stands on the minimap; ours stands beside it (WorldHUDLayout), which also caps its width and height, and GameView
/// gives each tile a table of its own (`.id`, Unciv's updateTileTable `clearChildren()`), so a scrolled one does not leave
/// the next scrolled.
struct TileInfoTableView: View {
    @ObservedObject var controller: GameController
    let coord: HexCoord
    @State private var showBreakdown = false

    var body: some View {
        let s = controller.state
        // Unciv WorldScreen.update: bottomTileInfoTable.civView = getGameViewConsideringForOfWar().civView
        // MarkupRenderer.render(..., iconDisplay = IconDisplay.None): no link icons, so each FormattedLine's label is
        // tr()'d with its ruleset icons (FormattedLine.render: `hideIcons = iconCount != 0`)
        let lines = FontRulesetIcons.showing { controller.tileDescriptionLines(coord, viewer: controller.viewCivId) }
        let stats = s.map[coord].map { s.yields(of: $0, for: controller.viewCivId) } ?? Stats()
        let table = VStack(alignment: .leading, spacing: 2) {
            if !stats.isEmpty {
                Button { showBreakdown = true } label: { InlineIcons.text(stats.uncivTileInfoText, size: 10).font(Theme.small.bold()).foregroundStyle(Theme.gold) }.buttonStyle(.uncivPlain)
            }
            // MarkupRenderer's lines are Labels: the font draws their symbols ("Farm - 3⏳", "Warrior - 4⏳") as images
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if let link = line.link {
                    Button { controller.civilopediaEntry = link; controller.showCivilopedia = true } label: { InlineIcons.text(line.text, size: 10).font(Theme.small).foregroundStyle(line.color ?? Theme.cream).lineLimit(1) }.buttonStyle(.uncivPlain)
                } else { InlineIcons.text(line.text, size: 10).font(Theme.small).foregroundStyle(Theme.cream).lineLimit(1) }
            }
            // Unciv TileInfoTable.updateTileTable (TileInfoTable.kt:44-48): with "View entire map" the tile's
            // `position().toPrettyString()`, with "Show tile image locations" `"Images: " + tileBaseImages.joinToString
            // { "\n" + it.name }` - the default ", " between the names
            if UserSettings.debugVisibleMap {
                let p = s.map.uncivPosition(coord)
                Text(L("(\(p.x),\(p.y))")).font(Theme.small)   // Unciv 5.0.1: `toPrettyString().toLabel()`, through tr() now.foregroundStyle(Theme.cream).padding(5)
            }
            if debugShowTileImageLocations {
                Text("Images: " + (controller.scene.tileBaseImages[coord] ?? []).map { "\n" + $0 }.joined(separator: ", "))
                    .font(Theme.small).foregroundStyle(Theme.cream)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // Unciv TileInfoTable.pack(): as wide as its longest line and as high as its lines - within the width WorldHUDLayout
        // offers (a phone's map must not be crossed by one long line, so a line longer than that is cut short) and up to
        // the height it offers, the lines scrolling inside beyond that
        ViewThatFits(in: .vertical) {
            table
            ScrollView(.vertical) { table }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
        }
        // opaque, so what lies beneath - the map, an entry of the notification list scrolled under it - never shows through
        // its lines; Unciv's skin tints it `baseColor.darken(0.5f)` with the border addBorderAllowOpacity(1f, Color.WHITE)
        .padding(.horizontal, 10).padding(.vertical, 8).glassCard(radius: 12, opacity: 0.6)   // Unciv 4X's own glass card (20 Oct)
        .overlay { if showBreakdown, let t = s.map[coord] { breakdownPopup(t) } }
    }

    /// Unciv getStatsTable onClick popup: `"${name.tr()}: {stats}"` for each row of TileView.getTileStatsBreakdown(civView) -
    /// TileStatFunctions.getTileStatsBreakdown with the tile's own city (tile.getCity()): terrain, the city's per-tile uniques
    /// ("{source} ({unique})"), river, resource, road, improvement, Minimum, Golden Age - unmultiplied, as Unciv lists them.
    private func breakdownPopup(_ t: Tile) -> some View {
        let s = controller.state
        let rows = s.tileStatsBreakdown(t, civId: controller.viewCivId, city: s.owningCity(t.coord))
        return Panel(highlighted: true) {
            VStack(alignment: .leading, spacing: 4) {
                // `"${name.tr()}: {${stats.clone()}}"` - Stats.toString: "+2 ⚙Production, +1 ⁂Food" (TileInfoTable.kt:64-67)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in InlineIcons.text("\(L(r.0)): \(r.1.uncivTextWithIcons)", size: 10).font(Theme.small).foregroundStyle(Theme.cream) }
                Button(L("Close")) { showBreakdown = false }.buttonStyle(ThemedButtonStyle(compact: true))
            }
        }.fixedSize().offset(y: -60)
    }
}
