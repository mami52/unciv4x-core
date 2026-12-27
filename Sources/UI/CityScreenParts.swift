// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

// MARK: - City picker (Unciv CityScreenCityPickerTable: ◀ name (pop) ▶, tap the name to rename)

struct CityPickerRow: View {
    @ObservedObject var controller: GameController
    let city: City
    var body: some View {
        let s = controller.state
        // Unciv CityView.getViewableCities: while spying, the cities walked through are those with a spy of ours installed, not our own
        let mine = s.viewableCities(viewerId: s.playerId, from: city)
        let nation = s.civ(city.civId)?.nationDef
        // Unciv 4X's own minimal picker (20 Oct): a glass pill - the nation's flag, the name and population, the state icons -
        // with small arrows to the previous / next city, where Unciv draws a panel in the civ's outer colour
        HStack(spacing: 6) {
            if mine.count > 1 { Button { controller.cycleCity(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.cream.opacity(0.85)).frame(width: 30, height: 30).contentShape(Rectangle()) }.buttonStyle(.uncivPlain) }
            HStack(spacing: 6) {
                NationBadge(nation: nation, size: 20)
                // Unciv CityScreenCityPickerTable: fire, puppet (light gray), resistance, capital star (light gray)
                if city.razing { ArtIcon(name: "Fire", folder: "OtherIcons", fallback: "flame.fill", size: 16) }
                if city.isPuppet { tintedArt("Puppet", folder: "OtherIcons", color: Color(white: 0.75), size: 16) }
                if city.resistanceTurns > 0 { ArtIcon(name: "Resistance", folder: "StatIcons", fallback: "hand.raised.fill", size: 16) }
                if city.isCapital { tintedArt("Star", folder: "OtherIcons", color: Theme.gold, size: 14) }
                Button { if controller.isMyTurn && city.civId == s.playerId { controller.showRenameCity = true } } label: {
                    (Text(verbatim: L(city.name)).font(Theme.font(.l, weight: .semibold)).foregroundColor(Theme.cream)
                     + Text("  " + Translations.shared.numberTr(city.population)).font(Theme.font(.m, weight: .medium)).foregroundColor(Theme.creamDim))
                }.buttonStyle(.uncivPlain)
                if let garrison = s.units(at: city.coord).first(where: { $0.isMilitary && $0.def.isLand && $0.civId == city.civId }) {   // City.getGarrison: canGarrison() = military and land (MapUnit.kt:566)
                    ArtIcon(name: garrison.name, folder: "UnitIcons", fallback: "shield", size: 18) }
            }
            .padding(.horizontal, 4)
            if mine.count > 1 { Button { controller.cycleCity(1) } label: { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.cream.opacity(0.85)).frame(width: 30, height: 30).contentShape(Rectangle()) }.buttonStyle(.uncivPlain) }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .glassPill(opacity: 0.62)
    }
}

// MARK: - City map (Unciv CityMapHolder: the city's tiles, worked citizens, locks, purchasable tiles; tap a tile to inspect it)

struct CityMapView: View, Equatable {
    /// A painted icon centred on `p`, `size` across (the city map's tile marks)
    private func markIcon(_ ctx: inout GraphicsContext, _ name: String, _ folder: String, at p: CGPoint, size: CGFloat) {
        guard let img = Art.shared.rawImage(name, folder: folder) else { return }
        ctx.draw(Image(uiImage: img).interpolation(.high), in: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size))
    }
    /// The tile art as UIImages, loaded once
    private static var imageCache: [String: UIImage] = [:]
    static func image(_ name: String) -> UIImage? {
        if let i = imageCache[name] { return i }
        guard let i = Art.shared.image(name, folder: "Tiles") else { return nil }
        imageCache[name] = i
        return i
    }
    /// the taps' target; the map is drawn from `model` and the tile states below, so a publish of the controller that
    /// changes none of them does not redraw the canvas (`==`, the screen's `.equatable()`)
    let controller: GameController
    /// the city's tiles as CityScreenModel works them out (CityTileGroup.update)
    let model: CityScreenModel
    var scale: CGFloat = 0.62
    /// Unciv CityScreen.selectedQueueEntryTargetTile: the tile the selected CreatesOneImprovement building has claimed
    var targetTile: HexCoord? = nil
    /// Unciv CityScreen.selectedTile (GameController.cityTile) and pickTileData (GameController.cityPickTile)
    var selectedTile: HexCoord? = nil
    var pickTile: GameController.PickTileForImprovement? = nil
    /// Unciv CityScreen.tileGroupOnClick with pickTileData set
    var onPickTile: ((HexCoord) -> Void)? = nil
    nonisolated static func == (a: CityMapView, b: CityMapView) -> Bool {
        a.model === b.model && a.scale == b.scale && a.targetTile == b.targetTile && a.selectedTile == b.selectedTile && a.pickTile == b.pickTile
    }

    var body: some View {
        let umT = UIMeasure.start()
        let v = map
        UIMeasure.stop("CityMapView.body", umT)
        return v
    }
    private var map: some View {
        let s = model.s
        let city = model.city
        let range = max(s.rs.constants.cityExpandRange, s.rs.constants.cityWorkRange)
        let tiles = model.mapTiles
        let center = city.coord.pixelCenter
        let nextToOwn = model.nextTileToOwn   // Unciv CityScreen.nextTileToOwn: the tile the city will take next
        let isSpying = model.isSpying
        // 2.5D: the world map's 45-degree view (MapScene.tilt squeezes it upright), so the painted tiles join as they do
        // there; the tall drawings need a little room over the top row
        let p25 = Art.shared.p25, tilt: CGFloat = p25 ? MapScene.tilt : 1
        let width = CGFloat(range * 2 + 1) * HexCoord.colStep * scale + 40
        let height = CGFloat(range * 2 + 2) * HexCoord.rowStep * scale * tilt + 20 + (p25 ? 24 * scale : 0)
        let point: (HexCoord) -> CGPoint = { c in
            let p = c.pixelCenter
            return CGPoint(x: width / 2 + (p.x - center.x) * scale, y: height / 2 + (p25 ? 12 * scale : 0) - (p.y - center.y) * scale * tilt)
        }
        /// The tile whose hex a point falls on - the CityTileGroup a tap reaches
        let hitTile: (CGPoint) -> HexCoord? = { p in
            guard let hit = tiles.min(by: { hypot(point($0.coord).x - p.x, point($0.coord).y - p.y) < hypot(point($1.coord).x - p.x, point($1.coord).y - p.y) }),
                  hypot(point(hit.coord).x - p.x, point(hit.coord).y - p.y) < 16 * scale * 1.4 else { return nil }
            return hit.coord
        }
        /// Unciv CityTileGroup.tileState == WORKABLE: the tiles that carry a worked, locked or not-worked icon
        func isWorkable(_ c: HexCoord) -> Bool {
            switch tiles.first(where: { $0.coord == c })?.mark { case .worked?, .locked?, .notWorked?: return true; default: return false }
        }
        /// Unciv CityTileGroup.tileState == PURCHASABLE: canBuyTile and the owner has the gold (CityTileGroup.kt:55-71)
        func isPurchasable(_ c: HexCoord) -> Bool {
            guard let t = tiles.first(where: { $0.coord == c }) else { return false }
            return t.purchaseCost != nil && t.ownerCanBuy
        }
        let cityTile = selectedTile, pick = pickTile
        // the map units the view shows: `point` turned round
        let halfH = height / 2 / (scale * tilt), off = (p25 ? 12 / tilt : 0)
        let ground = NaturalGround.isOn ? model.groundPicture(CGRect(x: center.x - width / 2 / scale, y: center.y + off - halfH, width: width / scale, height: halfH * 2), scale: scale) : nil
        return Canvas { ctx, _ in
            let umT = UIMeasure.start(); defer { UIMeasure.stop("CityMapView.canvas", umT) }
            if let g = ground {   // the world map's continuous ground under the tiles
                ctx.drawLayer { c in
                    // the tiles alone, not the mist past them
                    var all = Path()
                    for t in tiles {
                        let p = point(t.coord)
                        all.addLines(HexCoord.corners.map { CGPoint(x: p.x + $0.x * scale * 1.02, y: p.y - $0.y * scale * tilt * 1.02) })
                        all.closeSubpath()
                    }
                    c.clip(to: all)
                    c.draw(Image(uiImage: g).interpolation(.medium), in: CGRect(x: 0, y: 0, width: width, height: height))
                }
            }
            // 2.5D: north to south, so a tile's front edge lies over the one behind it as on the world map
            for t in p25 ? tiles.sorted(by: { point($0.coord).y < point($1.coord).y }) : tiles {
                let p = point(t.coord)
                var path = Path()
                for (i, corner) in HexCoord.corners.enumerated() {
                    let q = CGPoint(x: p.x + corner.x * scale, y: p.y - corner.y * scale * tilt)
                    if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
                }
                path.closeSubpath()
                // Unciv CityTileGroup: the tile's own art layers (terrain, features, resource, improvement, city),
                // dimmed below as CityTileGroup.update says
                var drewArt = false
                for name in t.layers {
                    guard let img = CityMapView.image(name) else { continue }
                    let w = HexCoord.imageWidth * scale, h = img.size.height * HexCoord.imageWidth / max(1, img.size.width) * scale * tilt
                    if name.hasPrefix("p25:") {
                        // as MapScene.place25DImage: the hex's centre 21 points over the drawing's foot, the water a little lower
                        let k = NaturalGround.artScale(name)
                        let lift = (s.map[t.coord].map { Art.shared.elevation25D($0) } ?? 0) * scale * tilt
                        ctx.draw(Image(uiImage: img).interpolation(.medium), in: CGRect(x: p.x - w * k / 2, y: p.y - lift + (21 * scale * tilt - h) * k, width: w * k, height: h * k))
                    } else {
                        ctx.draw(Image(uiImage: img).interpolation(.medium), in: CGRect(x: p.x - w / 2, y: p.y + HexCoord.imageHeight / 2 * scale * tilt - h, width: w, height: h))
                    }
                    drewArt = true
                }
                if !drewArt, ground == nil { ctx.fill(path, with: .color(t.fallbackColor)) }
                // CityTileGroup setDimmed: a tile not of our civ darkest (Unciv dim(0.5 × 0.6), brightness 0.3), one of ours
                // the city cannot work dimmed (dim(0.5)) - both softer here, so our own land still reads as ours on the painted map
                if !t.sameCiv { ctx.fill(path, with: .color(.black.opacity(0.55))) }
                else if t.dimmed { ctx.fill(path, with: .color(.black.opacity(0.25))) }
                // Unciv TileLayerMisc yields: every tile's getTileStats for this city - a tile not of our civ only with "Show
                // tile yields" (setYieldVisible) - at half alpha where CityTileGroup dims them
                if (t.sameCiv || UserSettings.showTileYields) && !t.yields.isEmpty {
                    ctx.draw(InlineIcons.text(t.yields.short, size: 5 * scale).font(.system(size: 5 * scale, weight: .bold)).foregroundColor(.white.opacity(t.yieldsDimmed ? 0.5 : 1)), at: CGPoint(x: p.x, y: p.y + 8 * scale))
                }
                // no outline of its own on a worked, a workable or a purchasable tile: Unciv's CityScreen.updateTileGroups adds
                // a hex outline only to the next tile to own, the claimed tile and, while picking, the owned tiles in range -
                // a worked tile shows its citizen icon, a purchasable one its Buy icon and price
                // Unciv CityScreen: nextTileToOwn mor (200,20,220) kontur alir - updateTileGroups' `if (isSpying) continue`
                // skips every outline below for a foreign city
                if !isSpying && t.coord == nextToOwn { ctx.stroke(path, with: .color(Color(red: 200 / 255, green: 20 / 255, blue: 220 / 255)), lineWidth: 2) }
                if t.coord == cityTile { ctx.stroke(path, with: .color(.white), lineWidth: 2.5) }
                // Unciv CityScreen.updateTileGroups: the claimed tile of the selected building, or while picking a tile for
                // one, every owned tile in range by getPickImprovementColor
                if !isSpying && t.coord == targetTile { ctx.stroke(path, with: .color(Color(red: 0.545, green: 0.271, blue: 0.075)), lineWidth: 2) }
                else if !isSpying, let pick, t.owned, t.coord.distance(to: city.coord) <= s.rs.constants.cityWorkRange, let tile = s.map[t.coord] {
                    let brown = Color(red: 0.545, green: 0.271, blue: 0.075)
                    let color: Color = {
                        if s.isMarkedForCreatesOneImprovement(t.coord) { return brown.opacity(0.7) }
                        if !s.canPlaceCreateOneImprovementOn(pick.improvement, t.coord, city: city) { return Color.red.opacity(0.4) }
                        // isExistingImprovementValuable: the existing improvement's stat difference ranks at or below zero
                        if let existing = tile.improvement, s.rankStatsValue(s.statDiffForImprovement(tile, existing, civId: city.civId), civId: city.civId) <= 0 { return Color.orange.opacity(0.5) }
                        if tile.improvement != nil || tile.improvementTurnsLeft > 0 { return Color.yellow.opacity(0.6) }
                        return Color.green.opacity(0.5)
                    }()
                    ctx.stroke(path, with: .color(color), lineWidth: 2)
                }
                switch t.mark {
                // the marks are the painted icons (TileIcons/CityCenter, Blockaded, Locked, Worked in Unciv)
                case .center: markIcon(&ctx, "Palace", "BuildingIcons", at: p, size: 14)
                // Unciv CityTileGroup: a blockaded tile gets the TileIcons/Blockaded icon and cannot be worked.
                case .blockaded: markIcon(&ctx, "Blockade", "OtherIcons", at: p, size: 11)
                case .locked: markIcon(&ctx, "Lock", "OtherIcons", at: p, size: 11)
                case .worked: markIcon(&ctx, "Population", "StatIcons", at: p, size: 11)
                // Unciv CityTileGroup NOT_WORKED: a workable but unassigned tile is marked too (a sister city's tile as well)
                case .notWorked: ctx.draw(Text("◦").font(.system(size: 11)).foregroundColor(Theme.cream.opacity(0.55)), at: p)
                case .none: break
                }
                // Unciv CityTileGroup: a purchasable tile gets the TileIcons/Buy icon and a price label; the price in red when it cannot be afforded
                if let cost = t.purchaseCost {
                    ctx.draw(Text(Translations.shared.numberTr(cost)).font(.system(size: 7, weight: .bold)).foregroundColor(t.ownerCanBuy ? .white : .red),
                             at: CGPoint(x: p.x, y: p.y - 9 * scale * 1.4))
                }
            }
            // Borders, once every tile is down so no neighbour's art covers half of one: on every edge whose neighbour has
            // another owner, one line in the nation's colour, drawn just inside the tile (the hexagon shrunk about its
            // centre) and joined round its corners - as the world map draws them
            let rgb: ([Int]) -> Color = { Color(red: Double($0[0]) / 255, green: Double($0[1]) / 255, blue: Double($0[2]) / 255) }
            let lineW = 2.6 * scale, inset = 1 - (lineW / 2) / (HexCoord.imageHeight / 2 * scale)
            var lines: [Int: (Path, [Int])] = [:]
            for t in tiles {
                guard let owner = s.map[t.coord]?.ownerCivId, let nation = s.civ(owner)?.nationDef else { continue }
                let p = point(t.coord)
                func corner(_ k: Int) -> CGPoint {
                    let c = HexCoord.corners[(k + 6) % 6]
                    return CGPoint(x: p.x + c.x * scale * inset, y: p.y - c.y * scale * inset * tilt)
                }
                var path = lines[owner]?.0 ?? Path()
                for (i, d) in HexCoord.directions.enumerated() {
                    let n = s.map.normalize(HexCoord(t.coord.q + d.q, t.coord.r + d.r))
                    guard s.map[n]?.ownerCivId != owner else { continue }
                    path.move(to: corner(i - 1)); path.addLine(to: corner(i))
                }
                lines[owner] = (path, nation.outerColor)
            }
            for (_, line) in lines {
                ctx.stroke(line.0, with: .color(rgb(line.1)), style: StrokeStyle(lineWidth: lineW, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: Theme.R.row).fill(Theme.panelDark.opacity(0.7)))
        .contentShape(Rectangle())
        // Unciv CityScreen: double tap on the icon works and locks a tile; a tap on the icon works or unworks it (or asks to buy), any tap selects.
        // Each tile is a CityTileGroup with its own onClick and onDoubleClick, so a double tap is two lifts on one tile, and the
        // first of them is already a tap (UncivTaps)
        .uncivTaps(sameTarget: { a, b in hitTile(a) != nil && hitTile(a) == hitTile(b) }, onTap: { p in
            // Unciv CityScreen.tileGroupOnClick: `if (cityView.isPuppet()) return` - a spied or spectated city's tiles are
            // selected too (their table with hideUnits); working one asks canChangeState (tileWorkedIconOnClick)
            guard !city.isPuppet else { return }
            let canChange = controller.isMyTurn && city.civId == s.playerId && !s.player.isSpectator
            if controller.cityPickTile != nil, let onPickTile {
                if let hit = tiles.min(by: { hypot(point($0.coord).x - p.x, point($0.coord).y - p.y) < hypot(point($1.coord).x - p.x, point($1.coord).y - p.y) }) { onPickTile(hit.coord) } else { controller.cityPickTile = nil }
                return
            }
            guard let hit = hitTile(p) else { return }
            // Unciv CityScreen.addTiles: a tap on the tile selects it (tileGroupOnClick); a tap on its icon - onWorkedIconClick -
            // runs tileWorkedIconOnClick and then selects it, in the same tap. Only a WORKABLE tile (its worked, locked or
            // not-worked icon) is worked or unworked - a tile with no yields, the centre or a blockaded one has no icon - and a
            // PURCHASABLE tile's Buy icon asks to buy it (`tileState == PURCHASABLE -> askToBuyTile`, CityScreen.kt:418-420;
            // askToBuyTile's canChangeState, as the tile table's Buy button). The icons are drawn on the tile's centre, the
            // Buy price just over it.
            let c = point(hit)
            if canChange && isWorkable(hit) && hypot(c.x - p.x, c.y - p.y) <= 8 { controller.toggleWorkedTile(hit) }
            else if canChange && isPurchasable(hit) && abs(c.x - p.x) <= 9 && p.y >= c.y - 9 * scale * 1.4 - 6 && p.y <= c.y + 6 { controller.cityAskBuyTile = hit }
            controller.cityTile = hit
        }, onDoubleTap: { p in
            guard !city.isPuppet, city.civId == s.playerId else { return }   // Unciv canCityBeChanged
            guard let hit = hitTile(p) else { return }
            controller.cityTile = hit
            // Unciv onWorkedIconDoubleClick, the icon's: tileWorkedIconDoubleClick - `tileState != WORKABLE` returns
            let c = point(hit)
            if isWorkable(hit) && hypot(c.x - p.x, c.y - p.y) <= 8 { controller.workAndLockTile(hit) }
        })
    }
}

// MARK: - Tile table (Unciv CityScreenTileTable: terrain, yields, owner, lock/unlock, buy)

struct CityTileTable: View {
    @ObservedObject var controller: GameController
    /// the tile's texts and buttons as CityScreenModel works them out
    let model: CityScreenModel
    let coord: HexCoord
    @State private var showRingMenu = false   // Unciv CityScreenTileTable.TileBuyMenu (the Buy button's context menu)
    @State private var showBreakdown = false  // Unciv BasicTileInfo.StatBreakdownPopup
    var body: some View {
        let s = controller.state
        let city = model.city
        if let info = model.tileTable(coord) {
            Panel(padding: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    // Unciv 4.22.15 CityScreenTileTable is a BasicTileInfo (0b0f47789), as the world screen's TileInfoTable: the
                    // yields first, as text (`key.character + roundToInt()`), a tap opening the per-source breakdown for this city
                    if !info.stats.isEmpty {
                        Button { showBreakdown = true } label: { InlineIcons.text(info.stats.uncivTileInfoText, size: 12).font(Theme.caption.bold()).foregroundStyle(Theme.gold) }.buttonStyle(.uncivPlain)
                    }
                    // then MarkupRenderer.render(TileDescription.toMarkup(tileView, isSpying, cityView.takeIf { isSpying })) -
                    // every line with a link opening its Civilopedia page (iconDisplay = IconDisplay.None: the lines tr()'d with
                    // their ruleset icons)
                    ForEach(Array(FontRulesetIcons.showing { controller.tileDescriptionLines(coord, hideUnits: model.isSpying) }.enumerated()), id: \.offset) { _, line in
                        if let link = line.link {
                            Button { controller.civilopediaEntry = link; controller.showCivilopedia = true } label: {
                                InlineIcons.text(line.text, size: 12).font(Theme.caption.bold()).foregroundStyle(line.color ?? Theme.cream).multilineTextAlignment(.leading)
                            }.buttonStyle(.uncivPlain)
                        } else {
                            InlineIcons.text(line.text, size: 12).font(Theme.caption.bold())
                        }
                    }
                    // Unciv CityScreenTileTable.addAdditionalContent: the buy button, Owned by, Worked by, Lock / Unlock, Move to
                    // city - one row each
                    if let buy = info.buy {
                        let cost = buy.cost
                        let enabled = controller.isMyTurn && buy.enabled
                        // A tap asks to buy the tile; a long press opens the ring menu (addContextMenu { TileBuyMenu })
                        Text(L("Buy for [\(cost)] gold"))
                            .font(Theme.font(.s, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(Theme.panelDark)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: Theme.R.control, style: .continuous).fill(Theme.gold))
                            .opacity(enabled ? 1 : 0.38)
                            .longPressIndicator()   // buyTileButton.addContextMenu { TileBuyMenu } (its indicator)
                            .onTapGesture { if enabled { controller.cityAskBuyTile = coord } }
                            .onLongPressGesture(minimumDuration: UserSettings.longPressSeconds) { if info.rings.count > 0 { showRingMenu = true } }
                            .confirmPopup(L("Currently you have [\(Int(s.player.gold))] [Gold].") + "\n\n" + L("Would you like to purchase [Tile] for [\(cost)] [¤]?"), isPresented: Binding(get: { controller.cityAskBuyTile == coord }, set: { if !$0 { controller.cityAskBuyTile = nil } })) {   // Unciv CityScreen.askToBuyTile ConfirmPopup
                                Button(L("Cancel"), role: .cancel) {}
                                Button(L("Purchase")) { controller.buyTile(coord) }
                            }
                            .themedMenu(isPresented: $showRingMenu) {
                                InlineIcons.text(LI("Currently you have [\(Int(s.player.gold))] [Gold]."), size: 14).font(Theme.small).frame(maxWidth: .infinity)
                                ForEach(info.rings, id: \.ring) { r in
                                    // a TextButton: the font draws its ¤ as the gold icon
                                    Button { showRingMenu = false; controller.buyTilesInRing(r.ring) } label: { InlineIcons.text(L("Buy [\(r.count)] tiles in ring [\(r.ring)] for [\(r.cost)][¤]"), size: 12) }
                                        .buttonStyle(ThemedButtonStyle(compact: true)).disabled(!canChangeState || Double(r.cost) > s.player.gold)   // 4.22.15: `!cityScreen.canChangeState ||`
                                }
                            }
                    }
                    if let o = info.ownedBy { cityReference(o, jump: info.ownedByJump) }
                    if let w = info.workedBy { cityReference(w, jump: info.workedByJump) }
                    // Unciv CityScreenTileTable: Lock / Unlock only for tiles this city works
                    if let lock = info.lockTitle {
                        Button(lock) { controller.toggleLock(coord) }.buttonStyle(ThemedButtonStyle(compact: true)).disabled(!controller.isMyTurn || city.isPuppet)
                    }
                    if let other = info.moveToCity {
                        Button(L("Move to city")) { jumpToCity(other) }.buttonStyle(ThemedButtonStyle(compact: true))
                    }
                }
            }
            .overlay { if showBreakdown, let t = s.map[coord] { breakdownPopup(t) } }
        }
    }
    /// Unciv CityScreen.canChangeState: `GUI.isAllowedChangeState() && !isSpying`
    private var canChangeState: Bool {
        let s = controller.state
        return controller.isMyTurn && model.city.civId == s.playerId && !s.player.isSpectator && !model.isSpying
    }
    /// Unciv addClickableCityReference: "Owned by [x]" / "Worked by [x]", a tap opening that city's screen when the viewer
    /// may see it and it is not this one
    @ViewBuilder private func cityReference(_ text: String, jump: Int?) -> some View {
        if let jump {
            Button { jumpToCity(jump) } label: { Text(text).font(Theme.small).foregroundStyle(Theme.cream).underline() }.buttonStyle(.uncivPlain)
        } else {
            Text(text).font(Theme.small).foregroundStyle(Theme.creamDim)
        }
    }
    /// Unciv CityScreenTileTable.jumpToCity: `game.replaceCurrentScreen { CityScreen(otherCityView) }`
    private func jumpToCity(_ cityId: Int) {
        controller.selectedCityId = cityId; controller.cityTile = nil; controller.state.cityScreenOpened(cityId); controller.refresh(full: false)
    }
    /// Unciv BasicTileInfo.StatBreakdownPopup: `"{$name}: {stats}"` for each row of getTileStatsBreakdown(civView, cityView) -
    /// the viewer and this city
    private func breakdownPopup(_ t: Tile) -> some View {
        let s = controller.state
        let rows = s.tileStatsBreakdown(t, civId: model.viewerId, city: model.city)
        return Panel(highlighted: true) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in InlineIcons.text("\(L(r.0)): \(r.1.uncivTextWithIcons)", size: 10).font(Theme.small).foregroundStyle(Theme.cream) }
                Button(L("Close")) { showBreakdown = false }.buttonStyle(ThemedButtonStyle(compact: true))
            }
        }.fixedSize()
    }
}

// MARK: - Expander (Unciv ExpanderTab)

/// Unciv ExpanderTab: a header - its title, the arrow turned down while open - that shows and hides the content under it
/// when touched; the open state is kept per persistenceID while the app runs (ExpanderTabMemory), `startsOutOpened` until then
struct CityExpander<Header: View, Content: View>: View {
    let id: String
    let header: Header
    let content: () -> Content
    @State private var open: Bool
    /// Unciv ExpanderTab.toggleKey: the KeyboardBinding that toggles it like a tap on its header (with the header's click)
    var toggleKey: String? = nil
    var keysLive = true
    init(id: String, startsOutOpened: Bool = true, toggleKey: String? = nil, keysLive: Bool = true, @ViewBuilder header: () -> Header, @ViewBuilder content: @escaping () -> Content) {
        self.id = id
        self.toggleKey = toggleKey; self.keysLive = keysLive
        self.header = header()
        self.content = content
        _open = State(initialValue: ExpanderTabMemory.isOpen(id, startsOutOpened: startsOutOpened))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open.toggle(); ExpanderTabMemory.open[id] = open } label: {
                HStack(spacing: 6) {
                    header
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.creamDim)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }.buttonStyle(.uncivPlain)
            .onKey(binding: toggleKey, enabled: keysLive, sound: .click) { open.toggle(); ExpanderTabMemory.open[id] = open }
            if open { content() }
        }
    }
}

// MARK: - Specialist allocation (Unciv SpecialistAllocationTable: Manual/Auto toggle, −/+ per specialist, its stats)

struct SpecialistAllocationView: View {
    @ObservedObject var controller: GameController
    let city: City
    var body: some View {
        let s = controller.state
        let slots = s.maxSpecialists(city)
        // Unciv CityScreen.canCityBeChanged / canChangeState: our city, our turn, not a puppet
        let canChange = controller.isMyTurn && city.civId == s.playerId && !city.isPuppet
        if !slots.isEmpty {
            Panel(padding: 8) {
                // Unciv SpecialistAllocationTable.asExpander: an ExpanderTab "{Specialists}:" (persistenceID
                // "CityStatsTable.Specialists", starts open)
                CityExpander(id: "CityStatsTable.Specialists", toggleKey: "Specialist Detail", keysLive: !controller.cityPopupOpen) {   // KeyboardBinding.SpecialistDetail
                    Text(L("{Specialists}:")).font(Theme.heading(14)).foregroundStyle(Theme.gold)
                } content: {
                VStack(alignment: .leading, spacing: 6) {
                    // Unciv: the Auto/Manual toggle on a row of its own (`colspan(5).row()`)
                    if canChange { Button(city.manualSpecialists ? L("Manual Specialists") : L("Auto Specialists")) { controller.toggleManualSpecialists() }.buttonStyle(ThemedButtonStyle(filled: city.manualSpecialists, compact: true)) }
                    ForEach(slots.keys.sorted(), id: \.self) { name in
                        let assigned = city.specialists[name] ?? 0
                        let maxN = slots[name] ?? 0
                        let sp = s.rs.specialists[name]
                        let iconColor: Color = sp?.color.flatMap { $0.count >= 3 ? Color(red: Double($0[0]) / 255, green: Double($0[1]) / 255, blue: Double($0[2]) / 255) : nil } ?? Theme.gold
                        HStack(spacing: 6) {
                            // getUnassignButton: hidden with nothing assigned or in a puppet, gone when the city cannot be changed
                            if canChange { Button { controller.unassignSpecialist(name) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger) }.buttonStyle(.uncivPlain).opacity(assigned > 0 ? 1 : 0).disabled(assigned == 0) }
                            // getAllocationTable: the slots five to a row
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(stride(from: 0, to: maxN, by: 5)), id: \.self) { row in
                                    HStack(spacing: 2) { ForEach(row..<min(row + 5, maxN), id: \.self) { i in Image(systemName: "person.fill").font(.system(size: 12)).foregroundStyle(i < assigned ? iconColor : Theme.creamDim.opacity(0.4)) } }
                                }
                            }
                            // getAssignButton: absent when full or a puppet, empty with no free population or when the city cannot be changed
                            if canChange { Button { controller.assignSpecialist(name) } label: { Image(systemName: "plus.circle.fill").foregroundStyle(Theme.good) }.buttonStyle(.uncivPlain).opacity(assigned < maxN && s.freePopulation(city) > 0 ? 1 : 0).disabled(assigned >= maxN || s.freePopulation(city) <= 0) }
                            Divider().frame(height: 14)
                            // getSpecialistStatsTable: the great person points first (the number and the unit's icon), then the
                            // stats; the specialist's name (Unciv's tooltip) above them, on one line each so nothing wraps letter by letter
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L(name)).font(Theme.small).lineLimit(1).minimumScaleFactor(0.7)
                                if let sp {
                                    HStack(spacing: 6) {
                                        // sortedBy { it.key }: by the unit's name, String.compareTo (UTF-16), no collator; an unknown unit is skipped
                                        ForEach(sp.orderedGreatPersonPoints.filter { s.rs.units[$0.name] != nil }.sorted { $0.name.utf16.lexicographicallyPrecedes($1.name.utf16) }, id: \.name) { gp, pts in
                                            HStack(spacing: 1) { Text("\(pts)").font(Theme.small).foregroundStyle(Theme.gold); ArtIcon(name: gp, folder: "Units", fallback: "person.fill", size: 12) }
                                        }
                                        InlineIcons.text(s.specialistStats(name, in: city).short, size: 10).font(Theme.small).foregroundStyle(Theme.cream)
                                    }.lineLimit(1).fixedSize()
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                }
            }
        }
    }
}

// MARK: - Religion info (Unciv CityReligionInfoTable: majority religion, holy city, followers and pressure per religion)

struct CityReligionInfoView: View {
    @State private var religionOpen = ExpanderTabMemory.isOpen("CityStatsTable.Religion", startsOutOpened: false)
    @ObservedObject var controller: GameController
    let city: City
    /// Unciv CityReligionInfoTable(cityView, showMajority): the foreign city popup puts the "Majority Religion" line on top of
    /// the table and always shows it; the city screen's CityStatsTable wraps the table in an expander titled with it
    var showMajority: Bool = false
    private struct FollowerRow: Identifiable { let religion: String; let count: Int; var id: String { religion } }
    /// Religion.getReligionDisplayName: the founder's chosen name, or the religion's own
    private func displayName(_ r: String, _ s: GameState) -> String { L(s.civs.first { $0.religionName == r }?.religionDisplayName ?? r) }
    /// linkedReligionIcon: a founded religion (named as its icon) opens the Religion overview on it; a pantheon - a religion
    /// without founder beliefs, named after its belief, whose icon is "Pantheon" - opens the belief's Civilopedia page
    private func openReligion(_ r: String) {
        if controller.state.civs.contains(where: { $0.religionName == r }) { controller.overviewPage = "Religion"; controller.overviewSelect = r; controller.showOverview = true }
        else { controller.civilopediaEntry = "Belief/\(r)"; controller.showCivilopedia = true }
    }
    private func religionLink(_ r: String) -> some View {
        Button { openReligion(r) } label: {
            Text(displayName(r, controller.state)).underline()
        }.buttonStyle(.uncivPlain)
    }
    /// "Majority Religion: [label]" - "None" without one (getIconAndLabel)
    private func majorityLabel(_ s: GameState) -> String {
        L("Majority Religion: [\(s.majorityReligion(of: city).map { displayName($0, s) } ?? L("None"))]")
    }
    /// Unciv CityReligionInfoTable.init after the majority line: the holy city line, then - only when the city has
    /// followers - the Followers / Pressure grid, `followers.asSequence().sortedByDescending { it.value }` (a stable sort
    /// over the Counter's insertion order)
    @ViewBuilder private func table(_ s: GameState, _ followers: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let h = city.holyCityOf {
                // linkedReligionIcon(iconName, holyCityOf): the line opens the religion's overview page, or a pantheon's belief
                Button { openReligion(h) } label: {
                    HStack(spacing: 4) { Text(L(city.isHolyCity ? "Holy City of: [\(displayName(h, s))]" : "Former Holy City of: [\(displayName(h, s))]")) }.font(Theme.small).foregroundStyle(Theme.gold)
                }.buttonStyle(.uncivPlain)
            }
            if !followers.isEmpty {
                HStack { Text(L("Followers")).font(Theme.small.bold()).frame(width: 150, alignment: .leading); Text(L("Pressure")).font(Theme.small.bold()) }
                // the pressure column is what arrives next turn, written "+ [n] pressure"
                let future = s.pressuresFromSurroundingCities(city)
                let order = (s.religionFollowersOrderCache[city.id] ?? []).filter { followers[$0] != nil }
                let keys = order + followers.keys.filter { !order.contains($0) }.sorted()
                let rows = keys.enumerated().sorted { a, b in
                    let va = followers[a.element] ?? 0, vb = followers[b.element] ?? 0
                    return va != vb ? va > vb : a.offset < b.offset
                }.map { FollowerRow(religion: $0.element, count: followers[$0.element] ?? 0) }
                ForEach(rows) { row in
                    HStack {
                        HStack(spacing: 4) { religionLink(row.religion); Text(": \(row.count)") }.font(Theme.small).frame(width: 150, alignment: .leading)
                        if let p = future[row.religion] { Text(L("+ [\(p)] pressure")).font(Theme.small).foregroundStyle(Theme.creamDim) }
                    }
                }
            }
        }
    }
    var body: some View {
        let s = controller.state
        let followers = s.followers(of: city)
        if showMajority {
            // CityButton.foreignCityInfoPopup: `if (isReligionEnabled()) add(CityReligionInfoTable(foreignCityView, true))` -
            // the majority line (with its linked religion, "None" without one) whatever the followers
            if s.religionEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    if let r = s.majorityReligion(of: city) {
                        Button { openReligion(r) } label: { Text(majorityLabel(s)).underline() }.buttonStyle(.uncivPlain)
                            .font(Theme.caption.bold()).foregroundStyle(Theme.gold)
                    } else {
                        Text(majorityLabel(s)).font(Theme.caption.bold()).foregroundStyle(Theme.gold)
                    }
                    table(s, followers)
                }
            }
        } else if s.religionEnabled && !followers.isEmpty {
            // CityStatsTable: only when the city has followers and religion is on; an expander that starts closed,
            // persistenceID "CityStatsTable.Religion" (CityReligionInfoTable.asExpander, CityReligionInfoTable.kt:95-102)
            DisclosureGroup(isExpanded: Binding(get: { religionOpen }, set: { religionOpen = $0; ExpanderTabMemory.open["CityStatsTable.Religion"] = $0 })) {
                table(s, followers)
            } label: {
                Text(majorityLabel(s)).font(Theme.caption.bold()).foregroundStyle(Theme.gold)
            }
            .tint(Theme.gold)
            // CityReligionInfoTable.asExpander: toggleKey = KeyboardBinding.ReligionDetail
            .background(Color.clear.frame(width: 0, height: 0).onKey(binding: "Religion Detail", enabled: !controller.cityPopupOpen, sound: .click) {
                religionOpen.toggle(); ExpanderTabMemory.open["CityStatsTable.Religion"] = religionOpen
            })
        }
    }
}

/// A plain Int that a SwiftUI sheet can be driven by.
struct IdentifiedInt: Identifiable { let value: Int; var id: Int { value } }

/// Unciv CityButton.foreignCityInfoPopup: what a foreign city shows when you cannot enter it - the city
/// summary, its religion, and the way through to diplomacy with its owner. "View" appears only when a spy
/// of ours is set up there, which is what lets Unciv open the full city screen.
struct ForeignCityInfoView: View {
    @ObservedObject var controller: GameController
    let cityId: Int
    var body: some View {
        let s = controller.state
        ThemedSheet(L("City"), subtitle: s.city(cityId).map { L($0.name) }, onClose: { controller.foreignCityInfo = nil }) {
            if let city = s.city(cityId), let owner = s.civ(city.civId) {
                Panel() {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            // Unciv CityTable.addCivIcon: a major civ's nation icon, otherwise CityStateIcons/<type> in the inner colour
                            if owner.isCityState, let type = owner.cityStateType {
                                tintedArt(type, folder: "CityStateIcons", color: Color(uiColor: UIColor(rgb: owner.nationDef?.innerColor ?? [255, 255, 255])), size: 26)
                            } else {
                                ArtIcon(name: owner.nation, folder: "NationIcons", fallback: "flag.fill", size: 26)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L(city.name) + L(" (\(city.population))")).font(Theme.heading(16)).foregroundStyle(Theme.cream)
                                Text(L(owner.nation)).font(Theme.small).foregroundStyle(Theme.creamDim)
                            }
                            Spacer()
                            if city.isCapital { Text("★").font(Theme.body).foregroundStyle(Theme.gold) }
                        }
                        // Unciv CityTable: the growth bar and addCityConstruction only show when isShowDetailedInfo =
                        // DebugUtils.VISIBLE_MAP || city.belongsTo(selectedCiv) || viewingCiv.isSpectator(); tapCityButton sends
                        // our own cities and spectators to the city screen, so here it is mostly a foreign city keeping what it builds to itself
                        if city.civId == s.playerId || s.player.isSpectator || UserSettings.debugVisibleMap, let p = city.currentProduction {
                            Text("\(L("Currently building")): \(L(p.name))").font(Theme.small).foregroundStyle(Theme.creamDim)
                        }
                    }
                }
                // Unciv foreignCityInfoPopup: `if (isReligionEnabled()) add(CityReligionInfoTable(foreignCityView, true))` under the CityTable
                if s.religionEnabled {
                    Panel() { CityReligionInfoView(controller: controller, city: city, showMajority: true) }
                }
                // Unciv foreignCityInfoPopup: espionageVisible = isEspionageEnabled() && ForeignCityView.spyIsSetUpAtCity (Spy.isSetUp(),
                // being assigned / alive alone is not enough)
                let spyHere = s.espionageEnabled && s.player.spies.contains { $0.cityId == city.id && $0.alive && GameState.spySetUpActions.contains($0.action) }
                // Unciv: addOKButton("Diplomacy"), then (a set-up spy) addButton("View"), then the close button at the row's
                // end (CityButton.kt:247-254) - ours is the sheet's X. "View" (addButton) pushes the CityScreen and leaves the
                // popup open on the world screen; ours hides the sheet while the city screen shows (a city screen over a sheet
                // that stays open is a presentation over a presentation - the freeze of 27 September) and shows it again
                // when the city screen closes (GameView, foreignCityInfoAfterCity)
                HStack(spacing: 8) {
                    Button(L("Diplomacy")) {
                        controller.foreignCityInfo = nil
                        controller.diplomacyCiv = city.civId
                        controller.showDiplomacy = true
                    }.buttonStyle(ThemedButtonStyle(filled: true, compact: true))
                    if spyHere {
                        Button(L("View")) {
                            controller.foreignCityInfoAfterCity = controller.foreignCityInfo
                            controller.foreignCityInfo = nil
                            controller.selectedCityId = city.id
                            controller.showCity = true
                        }.buttonStyle(ThemedButtonStyle(compact: true))
                    }
                    Spacer()
                }
            }
        }
    }
}

/// An Unciv image drawn in a single colour (ImageGetter.getImage(...).apply { color = ... })
@ViewBuilder
func tintedArt(_ name: String, folder: String, color: Color, size: CGFloat) -> some View {
    if let img = Art.shared.image(name, folder: folder), Art.shared.isPainted(name, folder: folder) {
        Image(uiImage: img).resizable().interpolation(.medium).frame(width: size, height: size)   // our painted icon, as drawn
    } else if let img = Art.shared.image(name, folder: folder) {
        Image(uiImage: img).renderingMode(.template).resizable().interpolation(.medium).foregroundStyle(color).frame(width: size, height: size)
    } else {
        Image(systemName: "questionmark").foregroundStyle(color).frame(width: size, height: size)
    }
}
