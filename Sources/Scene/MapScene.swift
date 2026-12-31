// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SpriteKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Unciv ZoomableScrollPane.onViewportChanged: the part of the world the camera shows, published on its own - apart from
/// GameController's state - so that following the camera redraws the minimap's camera frame and nothing else.
final class MapViewport: ObservableObject {
    @Published private(set) var rect: CGRect = .zero
    fileprivate func update(_ r: CGRect) { if r != rect { rect = r } }
}

/// Renders the hex map, units and cities; forwards taps to the controller.
final class MapScene: SKScene {
    weak var controller: GameController?
    /// Unciv ZoomableScrollPane.onViewportChangedListener: the minimap's camera frame follows it (Minimap.updateScrollPosition)
    let viewport = MapViewport()

    private let mapNode = SKNode()
    let tileLayer = SKNode()
    let overlayLayer = SKNode()
    let unitLayer = SKNode()
    /// Unciv WorldMapHolder.animateMovement: a unit that moves is walked from tile to tile rather than being
    /// redrawn at its destination. The controller leaves the path here and the next refresh picks it up - the
    /// game state has already moved on, so this is only the picture catching up.
    var moveAnimations: [(unitId: Int, from: HexCoord, path: [HexCoord])] = []
    /// Units whose art is still walking: their sprite at the destination stays hidden through any refresh until it arrives
    var walkingUnits: Set<Int> = []
    /// Unciv BattleTable NUKE: the tile a nuke was just dropped on
    var nukeAnimation: HexCoord?
    /// The map editor's scene (Unciv EditorMapHolder): its tile groups are plain TileGroups, not WorldTileGroups
    var isMapEditor = false
    /// Unciv TileMap.startingLocationsByNation as the editor holds it (MapEditorView.starts). TileLayerMisc draws them on
    /// non-world tile groups only; a game's map has none, Unciv clears them once the game starts.
    var editorStartingLocations: [StartingLocation] = []
    /// Unciv CityButton.isButtonMoved, per city
    var bannersDown: Set<Int> = []
    /// Unciv addTileOverlays: the tapped tile's table - its action button and the unit icons beside it (refreshUnits)
    private var overlayRow: (tile: HexCoord, units: [Unit])? = nil
    private var overlayButtonTiles: Set<HexCoord> = []
    /// libGDX Interpolation.swingOut (scale 2) and Interpolation.sine
    static let swingOut: SKActionTimingFunction = { t in let a = t - 1; return a * a * (3 * a + 2) + 1 }
    static let sine: SKActionTimingFunction = { t in (1 - cos(t * .pi)) / 2 }
    /// Unciv BattleTableHelpers.battleAnimation: the attacker lunges at the defender, a red damage figure rises
    /// from each side that took any, and both flash red on the way back.
    var battleAnimation: (attackerId: Int, attacker: HexCoord, defender: HexCoord, toAttacker: Int, toDefender: Int,
                          defenderId: Int?, attackerIsAir: Bool, defenderIsAir: Bool, hideDefenderDamage: Bool)?
    let labelLayer = SKNode()
    /// Effects that outlive a refresh (the nuke circle); the other layers are rebuilt on every refresh.
    let fxLayer = SKNode()
    /// 2.5D: the ground of the whole map as one surface (NaturalGround); nil where the tiles draw their own
    private(set) var naturalGround: NaturalGround?
    let yieldLayer = SKNode()     // Unciv MapOverlayToggleButton: yields / worked tiles
    /// The camera starts at the scene's starting zoom, so the city buttons a refresh draws before the scene is shown are
    /// already sized for it (clampCityButtonSize reads the camera's scale) and any scene draws them alike.
    let cam: SKCameraNode = { let c = SKCameraNode(); c.setScale(MapScene.startCameraScale); return c }()
    /// 2.5D opens closer in (as mobile strategy games do: a few tiles across, the art large); 0.5 otherwise
    private static var startCameraScale: CGFloat { Art.shared.p25 ? 0.32 : 0.5 }
    /// Unciv ZoomableScrollPane.scrollingTo: where the running "scrollTo" action is taking the camera
    private var scrollingTo: CGPoint? = nil
    /// Kept so the long-press delay can follow the setting without restarting the scene.
    private weak var longPressRecognizer: UILongPressGestureRecognizer?

    var tileNodes: [HexCoord: SKNode] = [:]
    /// Unciv WorldMapTileUpdater.updateTiles' fading for the selection: 1 a military unit is selected (updateTilesForSelectedUnit
    /// dims every worked icon to 0.4 and every improvement icon but a barbarian camp's or ancient ruins' to 0.5), 2 a spy is
    /// (updateTilesForSelectedSpy dims the improvement icons off city centres), 0 nothing
    private var selectionDim = 0
    private var tileCopies: [HexCoord: [SKNode]] = [:]
    private var mapWidthPx: CGFloat { CGFloat(controller?.state.map.width ?? 0) * HexCoord.colStep }
    private var wraps: Bool { controller?.state.map.wrapX ?? false }
    var tileKeys: [HexCoord: String] = [:]
    /// Unciv TileLayerTerrain.tileBaseImages' names (`image.name = finalLocation // for debug mode reveal`,
    /// TileLayerTerrain.kt:215): each drawn tile's terrain art, for the Debug page's "Show tile image locations" - filled
    /// only while that is on, so the toggle has to rebuild the tiles (resetTiles) for it to fill
    var tileBaseImages: [HexCoord: [String]] = [:]
    private var lastCameraScale: CGFloat = MapScene.startCameraScale
    private var pinchStartScale: CGFloat = MapScene.startCameraScale

    override func didMove(to view: SKView) {
        backgroundColor = UIColor(red: 0.05, green: 0.08, blue: 0.13, alpha: 1)
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        if mapNode.parent == nil {
            addChild(mapNode)
            mapNode.addChild(tileLayer); mapNode.addChild(overlayLayer); mapNode.addChild(unitLayer); mapNode.addChild(labelLayer); mapNode.addChild(yieldLayer); mapNode.addChild(fxLayer)
            tileLayer.zPosition = 0; overlayLayer.zPosition = 500; unitLayer.zPosition = 1000; labelLayer.zPosition = 2000; yieldLayer.zPosition = 700; fxLayer.zPosition = 4000
            camera = cam; addChild(cam)
            setCameraScale(lastCameraScale)
            clampCityButtonSize()
        }
        view.isMultipleTouchEnabled = true
        // Unciv WorldMapHolder: one UncivActorGestureListener (GestureDetector with a 20 half-side tap square, a 1.1 s long
        // press) for the whole map, and ZoomableScrollPane's pan and pinch listeners. A tap fires when the finger lifts
        // inside the square however long it rested; a long press only takes the place of the tap when it is consumed
        // (longPress returns true: Move units with a long tap, a unit selected, a tile under the finger). Unciv has no
        // recognizer that fires while the finger rests - "Show long-press indicators" marks context menus, not the map.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        let tap = UncivTapRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.halfSquare = 20 * MapScene.uncivStageUnit
        let long = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:))); long.minimumPressDuration = UserSettings.longPressSeconds
        long.allowableMovement = 20 * MapScene.uncivStageUnit
        long.delegate = self
        longPressRecognizer = long; pinchRecognizer = pinch
        view.addGestureRecognizer(pan); view.addGestureRecognizer(pinch); view.addGestureRecognizer(tap); view.addGestureRecognizer(long)
        if InputTrace.on {
            let trace = TouchTraceRecognizer(target: nil, action: nil); trace.delegate = self
            traceRecognizer = trace; view.addGestureRecognizer(trace)
        }
        // Unciv EditorMapHolder.getDragPaintListener: in the map editor, a finger held for 400 ms (Unciv's fixed delay, not
        // the long-press setting) and then dragged paints with the brush instead of panning; moving earlier is a pan
        let paintDrag = UILongPressGestureRecognizer(target: self, action: #selector(handlePaintDrag(_:)))
        paintDrag.minimumPressDuration = 0.4
        paintDrag.delegate = self
        view.addGestureRecognizer(paintDrag)
        paintDragRecognizer = paintDrag; panRecognizer = pan
        // libGDX draws on every input event while continuous rendering is off (the backends request a frame for each)
        if !(view.gestureRecognizers ?? []).contains(where: { $0 is RenderOnInputRecognizer }) {
            let input = RenderOnInputRecognizer(target: nil, action: nil); input.scene = self; input.delegate = self
            view.addGestureRecognizer(input)
        }
        if foregroundObserver == nil {
            // the app back in front (Unciv UncivGame.resume - the backend draws again): the paused view's last frame may be gone
            foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.requestRendering() }
        }
        view.ignoresSiblingOrder = true
        requestRendering()
        refreshAll()
    }
    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        requestRendering()   // Unciv UncivGame.resize: the backend draws the resized screen
    }

    // MARK: on-demand rendering (Unciv GameSettings.continuousRendering, false by default)
    /// Unciv UncivGame.create: `Gdx.graphics.isContinuousRendering = settings.continuousRendering` (GameSettings.kt:86, false
    /// by default; DisplayTab.kt:77 applies a change at once). libGDX then draws a frame only when one is asked for: an input
    /// event, Gdx.graphics.requestRendering() (UncivGame.setScreen), and every frame in which an actor still has actions to
    /// run (Actor.act → stage.getActionsRequestRendering → requestRendering) - the endless ones (the selected unit's glow,
    /// the fireworks, the loading spinner) only exist with the setting on. The map's SKView drew 60 frames a second whatever
    /// the setting, the Options text promising the battery saving it did not do. Here the view is paused - no display link,
    /// no update, no drawing - after a frame that finds nothing asked for and no action running, and requestRendering()
    /// un-pauses it: every change the scene is told of (the refreshes, the camera's moves, the blink), every gesture and
    /// touch, a resize and the return to the foreground. With the setting on, every frame is drawn.
    private var renderRequests = 0
    private var renderGeneration = 0
    private var renderUntil: TimeInterval = 0
    private var foregroundObserver: NSObjectProtocol?
    /// Frames drawn since the scene was made (didFinishUpdate runs once in each), for --render-selftest
    private(set) var framesRendered = 0
    /// Whether the view is paused by the on-demand rendering (--render-selftest)
    var renderingPaused: Bool { view?.isPaused ?? true }
    /// Gdx.graphics.requestRendering(): draw the next frames (two, so a change made during a frame is drawn too)
    func requestRendering(frames: Int = 2) {
        renderRequests = max(renderRequests, frames)
        renderGeneration &+= 1
        if let v = view, v.isPaused { v.isPaused = false }
    }
    /// Keep drawing for a while - an animation of nodes the action scan below does not look at (a city's icon in the tile
    /// layer lunging and flashing in a battle)
    func keepRendering(for seconds: TimeInterval) {
        renderUntil = max(renderUntil, CACurrentMediaTime() + seconds)
        requestRendering()
    }
    /// An action still running anywhere it can be: the units, the banners, the overlays, the effects, the camera, the scene -
    /// or a particle emitter (a celebrating city's fireworks), which runs without any action and froze with the view paused
    private var hasRunningActions: Bool {
        func busy(_ n: SKNode) -> Bool { n is SKEmitterNode || n.hasActions() || n.children.contains(where: busy) }
        return hasActions() || [unitLayer, labelLayer, overlayLayer, fxLayer, yieldLayer, cam].contains(where: busy)
    }
    /// After this frame's actions: pause the view once the frame is drawn if nothing more is wanted
    private func renderFrameDone() {
        framesRendered &+= 1
        if renderRequests > 0 { renderRequests -= 1 }
        if UserSettings.continuousRendering || renderRequests > 0 || CACurrentMediaTime() < renderUntil || hasRunningActions { return }
        let generation = renderGeneration
        DispatchQueue.main.async { [weak self] in
            // a request made since (renderGeneration) or the setting turned on keeps the view running
            guard let self, self.renderGeneration == generation, !UserSettings.continuousRendering, let v = self.view, !v.isPaused else { return }
            v.isPaused = true
        }
    }

    // MARK: gestures
    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        requestRendering()
        if g.state == .began || g.state == .ended || g.state == .cancelled { InputTrace.log("pan \(g.state == .began ? "began" : g.state == .ended ? "ended" : "cancelled") fingers=\(g.numberOfTouches)") }
        let t = g.translation(in: view)
        g.setTranslation(.zero, in: view)
        // Unciv ZoomableScrollPane.FlickScrollListener.pan: `scrollX = restrictX(deltaX); scrollY = restrictY(deltaY)`
        panCamera(dx: -t.x * cam.xScale, dy: t.y * cam.yScale)
    }
    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        requestRendering()
        if g.state == .began || g.state == .ended { InputTrace.log("pinch \(g.state == .began ? "began" : "ended") scale=\(String(format: "%.2f", g.scale))") }
        if g.state == .began { pinchStartScale = cam.xScale }
        // Unciv ZoomGestureListener.pinch: compensates for the shift the change of scale causes, so that
        // the zoom is directed at the focal point between the two fingers.
        let focus: CGPoint? = (view != nil && g.numberOfTouches >= 2) ? g.location(in: view) : nil
        let before = focus.map { convertPoint(fromView: $0) }
        let s = min(maxZoomOutScale, max(0.18, pinchStartScale / g.scale))
        setCameraScale(s); lastCameraScale = s
        clampCityButtonSize()
        if let f = focus, let b = before {
            let after = convertPoint(fromView: f)
            cam.position.x += b.x - after.x
            cam.position.y += b.y - after.y
        }
        clampCamera()
    }
    /// Unciv WorldMapHolder.clampCityButtonSize, after every zoom: zoomed in past 1 (one Unciv world unit to one stage
    /// unit) each city button is scaled by 1 / zoom about its tile's centre, so it keeps its size on screen; at zoom 1 or
    /// out it is drawn untransformed and shrinks with the map.
    private func clampCityButtonSize() {
        let zoom = MapScene.uncivWorldUnit / (cam.xScale * MapScene.uncivStageUnit)
        // 2.5D: banners smaller - the closer, larger map art needs less of the screen for them (on a phone's small
        // screen a little less, so a name stays legible; 20 Oct smaller again, at the user's word)
        let p25k: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 0.54 : 0.64
        let scale: CGFloat = (zoom > 1 ? 1 / zoom : 1) * (Art.shared.p25 ? p25k : 1)
        for n in labelLayer.children where n.name?.hasPrefix("citybanner") == true && n.xScale != scale { n.setScale(scale); MapScene.upright(n) }
    }
    /// Unciv AdvancedTab "Max zoom out" (2…10): camera scale ceiling.
    private var maxZoomOutScale: CGFloat { CGFloat(max(2, UserSettings.maxWorldZoomOut)) * 1.1 }
    /// Unciv EditorMapHolder drag-paint listener: `isPainting` once the hold has lasted 400 ms - the pan is cancelled
    /// (stage.cancelTouchFocusExcept) - every touchDragged event paints the tile under the finger with the Edit tab's
    /// brush (tabs.edit.paintTilesWithBrush), the same tile again on each move within it (a strategic resource's amount
    /// climbs, a starting location or river edge toggles), and letting go redraws the map (updateTileGroups, setTransients).
    @objc private func handlePaintDrag(_ g: UILongPressGestureRecognizer) {
        requestRendering()
        guard let view = view, let controller else { return }
        switch g.state {
        case .began:
            panRecognizer?.isEnabled = false; panRecognizer?.isEnabled = true
            dragPainted = false
        case .changed:
            let p = convertPoint(fromView: g.location(in: view))
            let hex = controller.state.map.normalize(HexCoord.fromPixel(mapNode.convert(p, from: self)))
            dragPainted = true
            guard controller.state.map.contains(hex) else {
                // `editorScreen!!.hideSelection()` comes before getClosestTileTo, whose null off the map paints nothing
                if !controller.editorHighlight.isEmpty { controller.editorHighlight = []; controller.refresh(full: false) }
                return
            }
            controller.editorDragPaint?(hex)
        case .ended, .cancelled, .failed:
            if dragPainted { controller.refresh() }
            dragPainted = false
        default: break
        }
    }
    private weak var paintDragRecognizer: UILongPressGestureRecognizer?
    private weak var panRecognizer: UIPanGestureRecognizer?
    private weak var pinchRecognizer: UIPinchGestureRecognizer?
    private weak var traceRecognizer: TouchTraceRecognizer?
    private var dragPainted = false
    /// Unciv "Move units with a long tap": a long press moves the selected unit at once (no Move-here button). A long
    /// press on a city button is its onRightClick (Longpress is RightClick's equivalent): enterCityOrInfoPopup at once,
    /// as a tap on the lowered button (CityButton.kt:187-198).
    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        requestRendering()
        guard g.state == .began, let view = view else { return }
        let p = convertPoint(fromView: g.location(in: view))
        if case .cityButton(let id) = mapHit(at: p) {
            InputTrace.log("LONGPRESS -> city button \(id)")
            controller?.tapCityButton(id, isLowered: true, alsoTapsTile: false)
            return
        }
        guard UserSettings.longTapMove, controller?.selectedUnit != nil else { return }
        let hex = HexCoord.fromPixel(mapNode.convert(p, from: self))
        InputTrace.log("LONGPRESS -> tile \(InputTrace.hex(controller?.state.map.normalize(hex) ?? hex))")
        controller?.tileLongPressed(controller?.state.map.normalize(hex) ?? hex)
    }
    /// What sits above the map at a scene point: a unit icon, an action button or a city button - all of them take a tap
    /// for themselves, and none is a WorldTileGroup for WorldMapHolder's longPress.
    private enum MapHit { case unitIcon(Int), overlayButton(HexCoord), cityButton(Int) }
    private func mapHit(at p: CGPoint) -> MapHit? {
        let inOverlay = overlayLayer.convert(p, from: self)
        // Unciv addTileOverlays: a unit icon (a ClickableCircle) selects its unit
        if let hit = overlayLayer.children.first(where: { ($0.name?.hasPrefix("uniticon|") ?? false) && $0.calculateAccumulatedFrame().contains(inOverlay) }),
           let id = hit.name.flatMap({ Int($0.dropFirst("uniticon|".count)) }) {
            return .unitIcon(id)
        }
        if let hit = overlayLayer.children.first(where: { ($0.name?.hasPrefix("overlaybtn|") ?? false) && $0.calculateAccumulatedFrame().contains(inOverlay) }) {
            let parts = hit.name!.split(separator: "|")
            if parts.count == 3, let q = Int(parts[1]), let r = Int(parts[2]) { return .overlayButton(HexCoord(q, r)) }
        }
        // Unciv CityButton sits above the tile and takes the tap first (its onClick), then WorldMapHolder clicks the
        // city's centre tile (tapCityButton's alsoTapsTile)
        let inLabels = labelLayer.convert(p, from: self)
        if let hit = labelLayer.children.first(where: { ($0.name?.hasPrefix("citybanner") ?? false) && $0.calculateAccumulatedFrame().contains(inLabels) }),
           let id = Int(hit.name!.dropFirst("citybanner".count)) {
            return .cityButton(id)
        }
        return nil
    }
    @objc private func handleTap(_ g: UncivTapRecognizer) {
        requestRendering()
        guard let view = view else { return }
        // Unciv GestureDetector.touchUp calls tap with the point where the finger lifted
        let p = convertPoint(fromView: g.liftLocation(in: view))
        InputTrace.log("TAP at=\(InputTrace.pt(g.liftLocation(in: nil))) hit=\(mapHit(at: p).map { "\($0)" } ?? "tile \(InputTrace.hex(controller?.state.map.normalize(HexCoord.fromPixel(mapNode.convert(p, from: self))) ?? HexCoord.fromPixel(mapNode.convert(p, from: self))))")")
        switch mapHit(at: p) {
        case .unitIcon(let id): controller?.tapUnitIcon(id); return
        // Unciv unit action overlays sit above everything; a touch on one presses it (OverlayButtonData's onActivation)
        case .overlayButton(let t): controller?.pressOverlayButton(t); return
        case .cityButton(let id): controller?.tapCityButton(id, isLowered: bannersDown.contains(id)); return
        case nil: break
        }
        let hex = HexCoord.fromPixel(mapNode.convert(p, from: self))
        // Unciv UnitTable.tileSelected: `Gdx.input.isShiftKeyPressed()` - Shift held on a hardware keyboard adds the unit
        controller?.tapTile(controller?.state.map.normalize(hex) ?? hex, shift: g.modifierFlags.contains(.shift))
    }
    /// Unciv ZoomableScrollPane's scroll over WorldMapHolder's (EditorMapHolder's) TileGroupMap, in Unciv's units. The
    /// scroll is the centre of the view (the content is padded by half the pane on each side, updatePadding): x from the
    /// TileGroupMap's left, y from its top; maxX / maxY are the TileGroupMap's size (ScrollPane.maxX = widget width - area
    /// width). The TileGroupMap puts each tile group (groupSize + 4 square, TileGroup.kt:16) at hex2WorldCoords * 0.8 *
    /// groupSize less the lowest corner (bottomX, bottomY), and is groupSize + 4 wider than its rightmost group -
    /// groupSize * 1.2, a column, on a world-wrap map - and groupSize taller than its top one (TileGroupMap.kt init).
    /// `origin`: the scene point of Unciv's world (0, 0); one Unciv world unit is uncivWorldUnit scene points. It is taken
    /// from a tile of the TileGroupMap's leftmost column (bottomX), so the scroll range [0, maxX] lies over the copy of the
    /// world our tiles are drawn around: a world-wrap grid with an odd half width holds Unciv's last column in its column 0
    /// (UncivSave.Frame.wrapColumns), and that column's scroll is then its copy a world to the right, as TileGroupMap has
    /// it at the right edge. Anchored on a tile of column 0 the range would fall a world to the left, where only the one
    /// copy at -width is drawn and the view's left side would show no tiles (Unciv's TileGroupMap.draw brings the tiles
    /// beyond either edge round from the other side, so it never shows one); the grid's first tile is never in column 0
    /// there ((0, 0) is no tile of such a grid), but the frame does not lean on the tiles' order.
    struct UncivScroll: Equatable {
        var maxX: CGFloat, maxY: CGFloat, bottomX: CGFloat, bottomY: CGFloat
        var origin: CGPoint
        var wrap: Bool
        static let groupSize: CGFloat = 50
        /// a tile group's centre from its corner: (groupSize + 4) / 2
        static let centerOffset: CGFloat = (groupSize + 4) / 2

        init?(_ map: GameMap) {
            let u = MapScene.uncivWorldUnit
            var minX = CGFloat.infinity, maxTileX = -CGFloat.infinity, minY = CGFloat.infinity, maxTileY = -CGFloat.infinity
            var anchor: (scene: CGPoint, world: CGPoint)? = nil
            for (i, t) in map.tiles.enumerated() where !map.missing.contains(i) {
                let ll = map.longitudeLatitude(t.coord)
                // HexMath.hex2WorldCoords * 0.8 * groupSize = worldFromLatLong(long; lat, 40)
                let world = CGPoint(x: CGFloat(ll.longitude) * 40 * 1.5 * -1, y: CGFloat(ll.latitude) * 40 * CGFloat(3).squareRoot() * 0.5)
                if world.x < minX { anchor = (t.coord.pixelCenter, world) }
                minX = min(minX, world.x); maxTileX = max(maxTileX, world.x); minY = min(minY, world.y); maxTileY = max(maxTileY, world.y)
            }
            guard let a = anchor else { return nil }
            wrap = map.wrapX
            let topX = wrap ? maxTileX + Self.groupSize * 1.2 : maxTileX + Self.groupSize + 4
            let topY = maxTileY + Self.groupSize
            bottomX = minX; bottomY = minY
            maxX = topX - minX; maxY = topY - minY
            origin = CGPoint(x: a.scene.x - u * a.world.x, y: a.scene.y - u * a.world.y)
        }
        /// Unciv's scroll of a camera position (on a world-wrap map, of the copy of the world the scroll range covers)
        func scroll(of p: CGPoint) -> CGPoint {
            let u = MapScene.uncivWorldUnit
            var x = (p.x - origin.x) / u - bottomX + Self.centerOffset
            if wrap { x = x.truncatingRemainder(dividingBy: maxX); if x < 0 { x += maxX } }
            return CGPoint(x: x, y: maxY + bottomY - Self.centerOffset - (p.y - origin.y) / u)
        }
        /// The camera position of an Unciv scroll
        func scene(of s: CGPoint) -> CGPoint {
            let u = MapScene.uncivWorldUnit
            return CGPoint(x: origin.x + u * (s.x + bottomX - Self.centerOffset), y: origin.y + u * (maxY - s.y + bottomY - Self.centerOffset))
        }
        /// Unciv ScrollPane.setScrollX as ZoomableScrollPane overrides it - with continuousScrollingX (a world-wrap map) a
        /// scroll past either end comes round by maxX - then libGDX's `clamp(pixels, 0, maxX)`; setScrollY clamps alone
        func set(_ s: CGPoint) -> CGPoint {
            var x = s.x
            if wrap { if x < 0 { x += maxX } else if x > maxX { x -= maxX } }
            return CGPoint(x: min(max(x, 0), maxX), y: min(max(s.y, 0), maxY))
        }
    }
    /// CameraSelfTest's view of the scroll frame and of the scene points to an Unciv world unit
    var uncivScrollFrame: UncivScroll? { uncivScroll }
    static var uncivWorldUnitForTest: CGFloat { uncivWorldUnit }
    /// The map's UncivScroll, kept until the map's shape changes (its size, wrap, radius or missing tiles)
    private var uncivScrollCache: (key: [Int], scroll: UncivScroll?)? = nil
    private var uncivScroll: UncivScroll? {
        guard let map = controller?.state.map else { return nil }
        let key = [map.width, map.height, map.wrapX ? 1 : 0, map.hexRadius ?? -1, map.missing.count, map.tiles.count]
        if let c = uncivScrollCache, c.key == key { return c.scroll }
        let s = UncivScroll(map)
        uncivScrollCache = (key, s)
        return s
    }

    /// Unciv ScrollPane.setScrollX / setScrollY for wherever the camera now is - after a pinch (ZoomGestureListener.pinch's
    /// `scrollTo(.., immediately = true)`), a zoom, a jump: the scroll comes round a world-wrap map and stays within the
    /// TileGroupMap; the ExploredRegion does not hold it (only panning asks restrictX / restrictY).
    func clampCamera() {
        guard let f = uncivScroll else { return }
        setScroll(f.set(currentScroll(f)), f)
    }
    /// Unciv keeps scrollX / scrollY themselves; ours is the camera's position. The scroll last set is kept beside the
    /// position it gave, so a scroll held at an edge (restrictX's `result = leftX`) reads back as exactly that edge while
    /// the camera has not moved since - recomputed from the position it could come back a hair inside or out.
    private var scrollMemo: (camera: CGPoint, scroll: CGPoint)? = nil
    private func currentScroll(_ f: UncivScroll) -> CGPoint {
        if let m = scrollMemo, m.camera == cam.position { return m.scroll }
        return f.scroll(of: cam.position)
    }
    private func setScroll(_ s: CGPoint, _ f: UncivScroll) {
        cam.position = f.scene(of: s)
        scrollMemo = (cam.position, s)
    }

    /// Unciv FlickScrollListener.pan and doKeyOrMousePanning: `scrollX = restrictX(deltaX); scrollY = restrictY(deltaY)`,
    /// the camera moved by (dx, dy) scene points. WorldMapHolder.restrictX / restrictY (WorldMapHolder.kt:711-745): a
    /// spectator goes anywhere; otherwise Y stays between the top and bottom of the viewing civ's ExploredRegion and X
    /// does not cross its left or right edge - off a world-wrap map always, on one until it has been explored all the
    /// way round (shouldRestrictX). EditorMapHolder restricts nothing.
    func panCamera(dx: CGFloat, dy: CGFloat) {
        guard let f = uncivScroll else { cam.position.x += dx; cam.position.y += dy; return }
        let u = MapScene.uncivWorldUnit
        let scroll = currentScroll(f)
        // ZoomableScrollPane's deltaX moves the content: positive scrolls left; its deltaY is the stage's, up
        let deltaX = -dx / u, deltaY = -dy / u
        var x = scroll.x - deltaX, y = scroll.y + deltaY
        if !isMapEditor, let state = controller?.state, !state.player.isSpectator, let i = state.civIndex(state.playerId) {
            let region = state.civs[i].exploredRegion
            let c = region.stageCoords(mapMaxX: Float(f.maxX), mapMaxY: Float(f.maxY), state.map.exploredRegionParameters)
            if region.shouldRestrictX {
                let leftX = CGFloat(c.left), rightX = CGFloat(c.right)
                if deltaX < 0 && scroll.x <= rightX && x > rightX { x = rightX }
                else if deltaX > 0 && scroll.x >= leftX && x < leftX { x = leftX }
            }
            let topY = CGFloat(c.top), bottomY = CGFloat(c.bottom)
            if y < topY { y = topY } else if y > bottomY { y = bottomY }
        }
        setScroll(f.set(CGPoint(x: x, y: y)), f)
    }

    /// Unciv's (fractional) column and latitude of a scene point.
    static func uncivColumn(sceneX x: CGFloat, _ map: GameMap) -> CGFloat {
        let extra = (map.width / 2) % 2 == 0 ? 0 : 1
        return x / HexCoord.colStep - CGFloat(map.width / 2 + extra)
    }
    static func uncivLatitude(sceneY y: CGFloat, _ map: GameMap) -> CGFloat {
        let maxRow = -((map.height - 1) / 2) + map.height - 2
        return CGFloat(2 * maxRow + 2) + 2 * y / HexCoord.rowStep
    }

    /// Unciv WorldMapHolder.onViewportChanged's worldViewport: the part of the world the camera is looking at, in scene
    /// points, so the minimap can draw the camera frame over it (Minimap.updateScrollPosition).
    var viewportRect: CGRect {
        let halfW = size.width * cam.xScale / 2, halfH = size.height * cam.yScale / 2
        return CGRect(x: cam.position.x - halfW, y: cam.position.y - halfH, width: halfW * 2, height: halfH * 2)
    }

    /// Unciv ZoomableScrollPane.onViewportChanged, which every scroll, zoom and scrollTo step calls: once a frame, after
    /// the gestures, the zoom buttons, the panning keys and the scrollTo action have moved the camera, a changed viewport
    /// goes out - at most one publish a frame
    /// 2.5D: the map seen from 45 degrees up - the camera squeezes it vertically by sin 45 (the Tiles25D art is rendered
    /// for exactly that); 1 without the 2.5D art
    static var tilt: CGFloat { Art.shared.p25 ? 0.7071 : 1 }
    /// The camera's zoom: its x scale, the y scale `tilt` times taller, so the ground is foreshortened
    func setCameraScale(_ s: CGFloat) {
        cam.xScale = s; cam.yScale = s / MapScene.tilt
    }
    /// What stands up on the map (units, city banners, icons, effects) is not foreshortened: its y scale undoes the
    /// camera's squeeze
    static func upright(_ n: SKNode) {
        let want = abs(n.xScale) / MapScene.tilt
        if abs(n.yScale - want) > 0.0001 { n.yScale = want }
    }

    /// Every frame, before it is drawn: what stands on the map gets the y scale that undoes the camera's squeeze
    /// (RefreshUnitsSelfTest calls it on its scene drawn from nothing, which never runs a frame)
    func uprightStanding() {
        for layer in [unitLayer, labelLayer, fxLayer, yieldLayer] { for n in layer.children { MapScene.upright(n) } }
    }

    override func didFinishUpdate() {
        super.didFinishUpdate()
        if abs(cam.yScale * MapScene.tilt - cam.xScale) > 0.0001 { setCameraScale(cam.xScale) }   // the setting changed, or a scale action ran
        uprightStanding()
        viewport.update(viewportRect)
        naturalGround?.zoom(pixelsPerUnit: (view?.contentScaleFactor ?? 3) * (view?.bounds.width ?? size.width) / max(1, size.width) / cam.xScale)
        renderFrameDone()
    }

    /// Unciv WorldMapHolder.setCenterPosition's scroll and blink: ZoomableScrollPane.scrollTo returns `false` - nothing
    /// moves and nothing blinks - when the camera is already there or already on its way there (scrollingDestination);
    /// otherwise the camera goes there, at once or with a ScrollToAction, and the tile blinks.
    @discardableResult
    func center(on hex: HexCoord, animated: Bool = true) -> Bool {
        if StoreShots.lockCamera { return false }   // promo recordings (StoreShots grow/siege) keep their framing
        requestRendering()
        var p = hex.pixelCenter
        if wraps {
            // Take the copy of the hex nearest to the current camera position.
            let w = mapWidthPx
            for k in [-1.0, 1.0] { let alt = p.x + k * w; if abs(alt - cam.position.x) < abs(p.x - cam.position.x) { p.x = alt } }
        }
        let destination = cam.action(forKey: "scrollTo") != nil ? (scrollingTo ?? cam.position) : cam.position
        if abs(destination.x - p.x) < 0.01 && abs(destination.y - p.y) < 0.01 { return false }
        // Unciv ZoomableScrollPane.scrollTo: a ScrollToAction of 0.4s with Interpolation.sine
        cam.removeAction(forKey: "scrollTo")
        if animated { scrollingTo = p; let a = SKAction.move(to: p, duration: 0.4); a.timingFunction = MapScene.sine; cam.run(a, withKey: "scrollTo") } else { cam.position = p }
        blinkTile(hex)
        return true
    }
    /// Unciv WorldScreen.switchToNextUnit with no unit left: `mapHolder.removeAction(mapHolder.blinkAction)`
    func stopBlink() { fxLayer.childNode(withName: "centerBlink")?.removeFromParent(); requestRendering() }
    /// Unciv EditorMapHolder init (every new holder: the editor opening, a map loaded or generated, the ruleset applied,
    /// world wrap switched): `scrollPercentX = .5f; scrollPercentY = .5f` - the middle of the map, at once, no blink;
    /// the zoom stays (`mapHolder.zoom(savedScale)`)
    func scrollToMiddle() {
        requestRendering()
        guard let tiles = controller?.state.map.tiles, !tiles.isEmpty else { return }
        var minX = CGFloat.infinity, maxX = -CGFloat.infinity, minY = CGFloat.infinity, maxY = -CGFloat.infinity
        for t in tiles { let p = t.coord.pixelCenter; minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        cam.removeAction(forKey: "scrollTo")
        cam.position = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
    }
    /// Unciv WorldMapHolder.setCenterPosition: the tile's highlight blinks three times (0.3s off, 0.3s on) - also when a
    /// rebuilt world screen then restores its old scroll, so the camera ends up elsewhere
    func blinkTile(_ hex: HexCoord) {
        requestRendering()
        fxLayer.childNode(withName: "centerBlink")?.removeFromParent()
        let blink = highlightOverlay(at: hex, color: .white, alpha: 0.3); blink.name = "centerBlink"
        blink.run(.sequence([.repeat(.sequence([.hide(), .wait(forDuration: 0.3), .unhide(), .wait(forDuration: 0.3)]), count: 3), .removeFromParent()]))
        fxLayer.addChild(blink)
    }

    /// Forget every rendered tile (used when the viewing player changes and fog differs).
    /// Unciv TileLayerImprovement's icon, named for updateTiles' fading: a barbarian camp's or ancient ruins' (`!isBarbarianCampEquivalent()
    /// && !isAncientRuinsEquivalent()`, WorldMapTileUpdater.kt:72-77) and a city centre's (updateTilesForSelectedSpy) apart
    static func improvementIconName(_ improvement: String, cityCenter: Bool, rs: Ruleset) -> String {
        let uniques = rs.improvements[improvement]?.uniques ?? []
        if improvement == Names.barbarianCamp || uniques.hasUniqueIgnoringConditionals("Marks a barbarian camp") || uniques.hasUniqueIgnoringConditionals("Provides a random bonus when entered") { return "impicon-camp" }
        return cityCenter ? "impicon-center" : "impicon"
    }
    /// dimImprovement: 0.5 (TileLayerMisc.kt:216) - for a military unit every icon but a camp's or ruins', for a spy every one off a city centre
    static func improvementIconAlpha(_ name: String?, dim: Int) -> CGFloat {
        switch dim {
        case 1: return name == "impicon-camp" ? 1 : 0.5
        case 2: return name == "impicon-center" ? 1 : 0.5
        default: return 1
        }
    }
    /// The fading for a new selection on the icons already drawn (the tiles and overlays built later take it at once)
    private func applySelectionDim() {
        for n in Array(tileNodes.values) + tileCopies.values.flatMap({ $0 }) {
            for c in n.children where c.name?.hasPrefix("impicon") == true { c.alpha = MapScene.improvementIconAlpha(c.name, dim: selectionDim) }
        }
        for n in yieldLayer.children { n.childNode(withName: "workedicon")?.alpha = selectionDim == 1 ? 0.4 : 1 }
    }

    func resetTiles() {
        requestRendering()
        tileLayer.removeAllChildren(); tileNodes.removeAll(); tileKeys.removeAll(); tileBaseImages.removeAll(); tileCopies.removeAll()
        if editorOverlayImage != nil { layoutEditorOverlay() }   // newMapHolder: addOverlayToMapHolder on the new map
    }

    /// Unciv MapEditorScreen.addOverlayToMapHolder: the overlay image, untouchable, filling the TileGroupMap (setFillParent)
    /// as its last child - over every tile - at overlayAlpha. The TileGroupMap spans the tile groups (groupSize 50 each,
    /// placed at hex2WorldCoords * 0.8 * groupSize) from the lowest x and y to the highest x + groupSize + 4 and y + groupSize
    /// (TileGroupMap.kt:74-100)
    private var editorOverlayImage: UIImage?
    private var editorOverlay: SKSpriteNode?
    func setEditorOverlay(_ image: UIImage?, alpha: CGFloat) {
        requestRendering()
        editorOverlayImage = image
        layoutEditorOverlay()
        editorOverlay?.alpha = alpha
    }
    /// MapEditorScreen.overlayAlphaChanged: `imageOverlay?.color?.a = value`
    func setEditorOverlayAlpha(_ alpha: CGFloat) { requestRendering(); editorOverlay?.alpha = alpha }
    private func layoutEditorOverlay() {
        let alpha = editorOverlay?.alpha ?? 0.33
        editorOverlay?.removeFromParent(); editorOverlay = nil
        guard let image = editorOverlayImage, let map = controller?.state.map else { return }
        // the TileGroupMap spans the map's real tile groups - a hexagonal map's filler cells ("missing") have none
        let tiles = map.tiles.enumerated().filter { !map.missing.contains($0.offset) }.map { $0.element }
        guard !tiles.isEmpty else { return }
        let u = MapScene.uncivWorldUnit, half = 25 * u
        var minX = CGFloat.infinity, maxX = -CGFloat.infinity, minY = CGFloat.infinity, maxY = -CGFloat.infinity
        for t in tiles { let p = t.coord.pixelCenter; minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        let rect = CGRect(x: minX - half, y: minY - half, width: maxX - minX + 2 * half + 4 * u, height: maxY - minY + 2 * half)
        let node = SKSpriteNode(texture: SKTexture(image: image), size: rect.size)
        node.position = CGPoint(x: rect.midX, y: rect.midY)
        node.zPosition = 3000   // over the tiles, units and labels; under the effects
        node.alpha = alpha
        node.isUserInteractionEnabled = false
        mapNode.addChild(node)
        editorOverlay = node
    }
    /// Unciv MapPanning keys: shift the camera by a few tiles.
    func pan(dx: CGFloat, dy: CGFloat) {
        requestRendering()
        let speed = CGFloat(UserSettings.mapPanningSpeed) / 2   // Unciv "Map panning speed" 1…12, default 6 = three tiles per key press
        panCamera(dx: dx * HexCoord.colStep * speed * cam.xScale, dy: dy * HexCoord.rowStep * speed * cam.yScale)
    }
    /// Unciv ZoomButtonPair: scale the camera by a factor within the pinch limits.
    func zoom(by factor: CGFloat) {
        requestRendering()
        let s = min(maxZoomOutScale, max(0.18, cam.xScale * factor))
        setCameraScale(s); lastCameraScale = s
        clampCityButtonSize()
        clampCamera()
    }
    /// The yield and worked-tile overlays alone, for the viewing civ - what a city's worked tiles change on the map
    func refreshYieldOverlay() {
        requestRendering()
        guard let ctrl = controller else { return }
        let viewerId = ctrl.viewCivId
        refreshYieldOverlay(ctrl.state, explored: (ctrl.state.civ(viewerId) ?? ctrl.state.player).explored, viewerId: viewerId)
    }
    /// Unciv WorldMapHolder yield / worked-tile overlays, rebuilt on full refreshes only.
    private func refreshYieldOverlay(_ state: GameState, explored: Set<HexCoord>, viewerId: Int) {
        yieldLayer.removeAllChildren()
        let showYields = UserSettings.showTileYields, showWorked = UserSettings.showWorkedTiles
        let showCoords = UserSettings.debugShowTileCoords, showSettler = UserSettings.debugShowSettlerScores
        if showCoords || showSettler {
            // Unciv DebugTab overlays: hex coordinates and settler-site scores on every explored tile.
            for tile in state.map.tiles where explored.contains(tile.coord) {
                let node = SKNode(); node.position = tile.coord.pixelCenter; node.zPosition = MapScene.zFor(tile.coord) + 0.5
                if showCoords { let l = SKLabelNode(text: "\(tile.coord.q),\(tile.coord.r)"); l.fontSize = 4; l.fontName = "AvenirNext-Bold"; l.fontColor = .white; l.verticalAlignmentMode = .center; l.position = CGPoint(x: 0, y: -9); node.addChild(l) }
                if showSettler, tile.isLand, let score = state.settlerBaseTileMap[viewerId]?[tile.coord] { let l = SKLabelNode(text: String(format: "%.0f", score)); l.fontSize = 4; l.fontName = "AvenirNext-Bold"; l.fontColor = .yellow; l.verticalAlignmentMode = .center; l.position = CGPoint(x: 0, y: 9); node.addChild(l) }
                addWrapped(node, to: yieldLayer)
            }
        }
        guard showYields || showWorked else { return }
        let viewer = state.civ(viewerId) ?? state.player
        let forceVisible = UserSettings.debugVisibleMap || state.isMapRevealed(viewer)
        let visible = state.visibleTiles(for: viewerId)
        let workedBy: [HexCoord: Int] = Dictionary(state.cities.filter { $0.civId == viewerId }.flatMap { c in c.workedTiles.map { ($0, c.id) } }, uniquingKeysWith: { a, _ in a })
        // Unciv TileLayerYield.updateYieldIcon: every explored tile, city centres included (only the setting gates it)
        for tile in state.map.tiles where explored.contains(tile.coord) {
            let node = SKNode(); node.position = tile.coord.pixelCenter; node.zPosition = MapScene.zFor(tile.coord)
            var added = false
            if showYields {
                let y = state.yields(of: tile, for: viewerId)
                // Unciv YieldGroup.setStats: `for ((stat, amount) in stats) if (amount > 0f) ... amount.toInt()`, in Stat
                // order - Production, Food, Gold, Science, Culture, Happiness, Faith
                // YieldGroup's stat-icon clusters (our StatIcons art), where the emoji text stood
                let amounts: [(String, Int)] = [("Production", Int(y.production)), ("Food", Int(y.food)), ("Gold", Int(y.gold)), ("Science", Int(y.science)),
                                                ("Culture", Int(y.culture)), ("Happiness", Int(y.happiness)), ("Faith", Int(y.faith))]
                if let g = YieldGroupArt.node(amounts) {
                    g.position = CGPoint(x: 0, y: naturalGround == nil || UserSettings.showPlaceNames && tile.naturalWonder != nil ? -4 : -8.5)   // (the natural ground) one line for all, low on the tile, clear of what stands in its middle
                    if naturalGround != nil { g.setScale(0.95) }
                    node.addChild(g); added = true
                }
            }
            // Unciv WorldTileGroup.updateWorkedIcon: with the overlay on, a tile we see (isViewable: isForceVisible, canSeeTile or
            // a spectator) whose owning city is ours and which is worked - the Locked icon on a locked tile, else the Worked one
            // (a worked tile always providesYield), 20 wide, centred and 20 to the right of the tile's centre (WorldTileGroup.kt:20-45)
            if showWorked, let cityId = workedBy[tile.coord], forceVisible || visible.contains(tile.coord) {
                let locked = state.city(cityId)?.lockedTiles.contains(tile.coord) == true
                // the painted Population or Lock icon (Unciv's TileIcons Worked / Locked)
                let w = SKSpriteNode(texture: locked ? Art.shared.texture("Lock", folder: "OtherIcons") : Art.shared.texture("Population", folder: "StatIcons"))
                w.size = CGSize(width: 7, height: 7)
                w.position = CGPoint(x: 8, y: 0)
                w.name = "workedicon"; w.alpha = selectionDim == 1 ? 0.4 : 1   // dimPopulation (TileLayerMisc.kt:484)
                node.addChild(w); added = true
            }
            if added { addWrapped(node, to: yieldLayer) }
        }
    }

    /// Adds a node and, on wrapping maps, shifted copies to the left and right.
    /// Unciv TileLayerFeatures.updateRoadImages: no road is drawn in a direction when neither the tile nor its neighbour is visible.
    private func roadMask(for tile: Tile, state: GameState, visible: Set<HexCoord>) -> Int {
        var mask = 0
        if tile.railroad { mask |= 1 << 7 }
        if tile.roads { mask |= 1 << 6 }
        let selfVisible = visible.contains(tile.coord)
        for (i, d) in HexCoord.directions.enumerated() {
            let n = state.map.normalize(HexCoord(tile.coord.q + d.q, tile.coord.r + d.r))
            guard selfVisible || visible.contains(n) else { continue }
            if let nt = state.map[n], nt.roads { mask |= 1 << i; if nt.railroad { mask |= 1 << (8 + i) } }
        }
        return mask
    }
    private func addWrapped(_ node: SKNode, to layer: SKNode) {
        layer.addChild(node)
        guard wraps else { return }
        for k in [-1.0, 1.0] { if let dup = node.copy() as? SKNode { dup.position.x += k * mapWidthPx; layer.addChild(dup) } }
    }

    // MARK: rendering
    func refreshAll() {
        let umT = UIMeasure.start(); defer { UIMeasure.stop("scene.refreshAll", umT) }
        requestRendering()
        longPressRecognizer?.minimumPressDuration = UserSettings.longPressSeconds
        guard let ctrl = controller else { return }
        let state = ctrl.state
        // Unciv WorldScreen.update: mapHolder.updateTiles(getGameViewConsideringForOfWar().civView) - a spectator sees the
        // selected civ's map (its fog), or its own with Fog of War off; everyone else always their own
        let playerId = ctrl.viewCivId
        let viewer = state.civ(playerId) ?? state.player
        let explored = viewer.explored
        noteCityChanges(state, viewerId: playerId)
        let visible = state.visibleTiles(for: playerId)
        let cityEra: [Int: String] = Dictionary(uniqueKeysWithValues: state.civs.map { ($0.id, $0.eraName) })
        let uncivFrame = UncivSave.Frame.forMap(state.map)   // the tiles' Unciv positions (a mod tileset's numbered variants)
        // tileBaseImages only feeds the Debug page's "Show tile image locations"; turning it on rebuilds the tiles (resetTiles)
        if !debugShowTileImageLocations && !tileBaseImages.isEmpty { tileBaseImages.removeAll() }

        // Unciv draws a resource and an improvement twice over: "Show pixel improvements" puts the viewable resource and the
        // shown improvement into the terrain art (TileLayerTerrain.getTileBaseImageLocations), "Show resources and
        // improvements" adds their icons (TileLayerResource / TileLayerImprovement). Only with both off do they vanish.
        // The editor's tile groups are not WorldTileGroups: `if (tileGroup is WorldTileGroup) settings.showResourcesAndImprovements else true`.
        let pix = UserSettings.showPixelImprovements
        let icons = isMapEditor || UserSettings.showResourcesAndImprovements
        // Unciv TileView.isForceVisible: `DebugUtils.VISIBLE_MAP || getCivView()?.isMapRevealed() == true` - a defeated
        // single-player human watching the game out. TileLayerTerrain then asks getViewableResource(null) and
        // TileLayerMisc shows the resource icon whatever the viewer's techs.
        let forceVisible = UserSettings.debugVisibleMap || state.isMapRevealed(viewer)
        let natural = NaturalGround.isOn
        if natural {
            let g = naturalGround ?? NaturalGround()
            if g.node.parent == nil { mapNode.addChild(g.node) }
            naturalGround = g
            g.update(state.map, state.rs, explored: explored, visible: visible)
        } else if let g = naturalGround { g.node.removeFromParent(); naturalGround = nil }
        for var tile in state.map.tiles {
            let c = tile.coord
            guard explored.contains(c) else { continue }
            let isVisible = visible.contains(c)
            // Unciv TileLayerTerrain.updateTileImage (TileLayerTerrain.kt:197-200): every tile with an owningCity - the city
            // centre and the rest of its borders alike - takes getOwnedTileImageLocation(baseLocation, getOwner()), the owner
            // being owningCity.civ (Tile.getOwner, Tile.kt:411); ours is ownerCivId. The bundled and HD sets read the era
            // only on the city centre, a mod set's owner variants on every owned tile.
            let owner = tile.ownerCivId.flatMap { state.civ($0) }
            let era = owner.flatMap { cityEra[$0.id] }
            // Unciv TileLayerTerrain / TileLayerResource draw a resource only once the viewing civ has the
            // technology that reveals it - otherwise every iron and horse deposit is legible from turn one.
            if !forceVisible && !state.canSeeResource(tile.resource, civId: playerId) { tile.resource = nil }
            if !isVisible, !tile.isCityCenter { tile.improvement = viewer.lastSeenImprovement[c] }   // Unciv getShownImprovement: the fog shows what we last saw
            let shownImprovement: String? = tile.isCityCenter ? nil : tile.improvement
            // Unciv TileLayerOverlay: the red highlight follows getShownImprovement, whatever the two settings say
            let barbCamp = shownImprovement == Names.barbarianCamp
            // Unciv TileLayerResource: the icon (with its amount and the "provided" star) whenever the setting is on
            var resourceIcon: String? = icons ? tile.resource : nil
            // Unciv TileLayerResource.shouldResourceProvidedBeDisplayed: our own tile, and Tile.providesResources(viewingCiv) -
            // asked of the real tile, not of this copy whose improvement is the fog's or the settings'
            let provides = resourceIcon != nil && tile.ownerCivId == playerId && (state.map[c].map { state.tileProvidesResources($0, civ: viewer) } ?? false)
            // Unciv TileLayerTerrain: without pixel improvements neither the resource nor the improvement is in the art
            if !pix { tile.resource = nil }
            // Unciv TileLayerImprovement.doUpdate (TileLayerMisc.kt:209-213): the portrait follows showResourcesAndImprovements
            // alone - with pixel improvements on as well it is drawn over the art, not instead of it
            // 2.5D: each thing once - the improvement as the drawing on the tile (no portrait over it), the resource as its
            // portrait (no badge in the drawing as well)
            let p25 = Art.shared.p25
            let iconImprovement: String? = icons && !(p25 && pix) ? shownImprovement : nil
            if !pix, !tile.isCityCenter { tile.improvement = nil }
            // 2.5D: a resource with a drawing (Tiles25D Res-<name>) stands on the tile as itself - sheep, wheat, a vein of
            // ore; its portrait stays only to carry an amount (a strategic resource)
            // (20 Oct: not under an improvement - the farm, camp or mine already says what is worked there, and the two
            // drawings together crowded the tile; the resource's portrait stays to name it)
            let improvedHere = tile.improvement != nil && !tile.isCityCenter
            let resource25D: String? = p25 && pix && !improvedHere ? tile.resource.flatMap { Art.shared.has25D("Res-" + $0) ? $0 : nil } : nil
            if resource25D != nil, tile.resourceAmount == 0 { resourceIcon = nil }
            if p25, resourceIcon != nil || resource25D != nil { tile.resource = nil }
            var terrainLayers = MapScene.tileArtLayers(tile, at: c, cityEra: era, owner: owner, state: state, explored: explored, frame: uncivFrame)
            // 2.5D: a soft shadow along each north-facing edge whose explored neighbour stands higher, over the slab
            if natural, let first = terrainLayers.first, first.hasPrefix("p25:") {
                // the ground is NaturalGround's; what stands on it stays
                terrainLayers = Art.shared.naturalLayers(terrainLayers, at: c)
                if let r = resource25D { terrainLayers.append(Art.shared.has25D("N-Res-" + r) ? "p25:N-Res-" + r : "p25:Res-" + r) }
            } else if Art.shared.p25, terrainLayers.first?.hasPrefix("p25:") == true {
                let own = Art.shared.elevation25D(tile)
                var shades: [String] = []
                for (d, edge) in [(HexCoord.dirNW, "NW"), (HexCoord.dirN, "N"), (HexCoord.dirNE, "NE")] {
                    let dd = HexCoord.directions[d], n = state.map.normalize(HexCoord(c.q + dd.q, c.r + dd.r))
                    guard explored.contains(n), let nt = state.map[n], Art.shared.elevation25D(nt) > own else { continue }
                    shades.append("p25:Shade-" + edge)
                }
                // (4 Dec) a land tile's beaches: a band of sand along every edge toward water (Beach-<direction>), the
                // same on every side; the water tile's Shore- slopes below were half hidden by the land in front of them
                let beaches = Art.shared.has25D("Beach-0")
                if beaches, state.rs.terrains[tile.baseTerrain]?.type != .water, tile.baseTerrain != "Mountain" {
                    for d in 0..<6 {
                        let dd = HexCoord.directions[d], n = state.map.normalize(HexCoord(c.q + dd.q, c.r + dd.r))
                        guard explored.contains(n), let nt = state.map[n], state.rs.terrains[nt.baseTerrain]?.type == .water else { continue }
                        shades.insert("p25:Beach-\(d)", at: 0)
                    }
                }
                // a water tile's beaches: a sand slope toward every land neighbour (Shore-<direction>), under the shadows
                if !beaches, state.rs.terrains[tile.baseTerrain]?.type == .water {
                    for d in 0..<6 where Art.shared.has25D("Shore-\(d)") {
                        let dd = HexCoord.directions[d], n = state.map.normalize(HexCoord(c.q + dd.q, c.r + dd.r))
                        guard explored.contains(n), let nt = state.map[n], state.rs.terrains[nt.baseTerrain]?.type != .water else { continue }
                        shades.insert("p25:Shore-\(d)", at: 0)
                    }
                }
                // the ground of each explored northern neighbour of the same kind (land with land, water with water)
                // carried a little way across the edge, so tiles join without a hexagon's straight border: its own
                // terrain from Tiles25D Blend-<terrain>-<d>, or the short Seam-<terrain>-<d> where it is ours
                // (blend25d.py; the tile drawn later covers the join, so the southern edges need none)
                let ownWater = state.rs.terrains[tile.baseTerrain]?.type == .water
                let mountain = tile.baseTerrain == "Mountain" && Art.shared.has25D("Mountain-Peak")
                if mountain || Art.shared.has25D("Seam-\(tile.baseTerrain)-\(HexCoord.dirN)") {
                    // a mountain's ground is only a bed for its peak: its neighbours' grounds come in from every side
                    // to its middle (Under-); a mountain's own ground goes to nobody
                    for d in mountain ? Array(0..<6) : [HexCoord.dirNE, HexCoord.dirN, HexCoord.dirNW] {
                        let dd = HexCoord.directions[d], n = state.map.normalize(HexCoord(c.q + dd.q, c.r + dd.r))
                        guard explored.contains(n), let nt = state.map[n], nt.baseTerrain != "Mountain",
                              (state.rs.terrains[nt.baseTerrain]?.type == .water) == ownWater else { continue }
                        let name = (mountain ? "Under-" : nt.baseTerrain == tile.baseTerrain ? "Seam-" : "Blend-") + "\(nt.baseTerrain)-\(d)"
                        if Art.shared.has25D(name) { shades.insert("p25:" + name, at: 0) }
                    }
                }
                terrainLayers.insert(contentsOf: shades, at: 1)
                if let r = resource25D { terrainLayers.append("p25:Res-" + r) }
            }
            let layers = terrainLayers
                + (iconImprovement.map { ["icon:" + $0] } ?? [])
                + (resourceIcon.map { ["resicon:" + $0] } ?? [])
            if debugShowTileImageLocations { tileBaseImages[c] = layers.filter { !$0.hasPrefix("icon:") && !$0.hasPrefix("resicon:") } }
            let ownerColor = tile.ownerCivId.flatMap { state.civ($0)?.nationDef?.outerColor } ?? []
            let roadBits = roadMask(for: tile, state: state, visible: visible)
            let startsHere = editorStartingNations(at: c)
            // 2.5D: a unit standing here fades the tile's buildings, crops and resources, so it reads over them
            let underUnit = Art.shared.p25 && isVisible && state.units(at: c).contains { !$0.def.isAir }
            unitOnTile = underUnit
            // 2.5D: the edges toward an explored neighbour whose sight differs from ours (bit d for direction d)
            var fogCut = 0
            if Art.shared.p25, !natural {
                for (d, dd) in HexCoord.directions.enumerated() {
                    let n = state.map.normalize(HexCoord(c.q + dd.q, c.r + dd.r))
                    if explored.contains(n), visible.contains(n) != isVisible { fogCut |= 1 << d }
                }
            }
            // 2.5D: the northern edges toward a different ground of the same kind (coast and ocean, plains and grassland):
            // there the neighbour's ground comes in over ours (Blend-), and our ground's margin past the edge left a
            // straight sliver of it beside the corners - our ground stops at the edge instead
            var groundCut = 0
            if Art.shared.p25, !natural {
                let ownWater = state.rs.terrains[tile.baseTerrain]?.type == .water
                for d in [HexCoord.dirNE, HexCoord.dirN, HexCoord.dirNW] {
                    let dd = HexCoord.directions[d], n = state.map.normalize(HexCoord(c.q + dd.q, c.r + dd.r))
                    guard explored.contains(n), let nt = state.map[n], nt.baseTerrain != tile.baseTerrain, nt.baseTerrain != "Mountain",
                          tile.baseTerrain != "Mountain", (state.rs.terrains[nt.baseTerrain]?.type == .water) == ownWater else { continue }
                    groundCut |= 1 << d
                }
            }
            let key = (natural ? "n|" : "") + layers.joined(separator: ",") + "|\(fogCut)|\(groundCut)|\(underUnit)|\(isVisible)|\(ownerColor)|\(borderSegments(for: tile, state: state, explored: explored))|\(tile.improvementInProgress ?? "")|\(tile.pillaged)|\(tile.roadPillaged)|\(roadBits)|\(resourceIcon == nil ? 0 : tile.resourceAmount)|\(provides)|\(barbCamp)|\(startsHere.joined(separator: ","))"
            if tileKeys[c] == key { continue }
            tileKeys[c] = key
            tileNodes[c]?.removeFromParent()
            tileCopies[c]?.forEach { $0.removeFromParent() }
            let node = buildTileNode(tile, layers: layers, visible: isVisible, state: state, explored: explored, roads: roadBits,
                                     resourceIcon: resourceIcon, provides: provides, barbCamp: barbCamp, startingNations: startsHere,
                                     fogCut: fogCut, groundCut: groundCut)
            tileNodes[c] = node
            tileLayer.addChild(node)
            if wraps {
                var copies: [SKNode] = []
                for k in [-1.0, 1.0] {
                    guard let dup = node.copy() as? SKNode else { continue }
                    dup.position.x += k * mapWidthPx
                    tileLayer.addChild(dup); copies.append(dup)
                }
                tileCopies[c] = copies
            }
        }
        refreshYieldOverlay(state, explored: explored, viewerId: playerId)
        refreshUnits()
    }

    /// Unciv TileLayerBorders.updateBorders: per direction 0 for no border, else 1 | 2 when the end at corner d-1 is
    /// concave | 4 when the end at corner d is. A border runs along every edge towards an explored neighbour
    /// (TileView.getVisibleNeighbors: the tile's own neighbours, so none off the map's edge) owned by someone else; an
    /// end is concave when the tile sharing that corner with both (getLeft/RightSharedNeighbor) is the owner's own, or
    /// does not exist or is unexplored ("we act as if it's our tile").
    private func borderSegments(for tile: Tile, state: GameState, explored: Set<HexCoord>) -> [Int] {
        guard let owner = tile.ownerCivId else { return [] }
        func neighbour(_ i: Int) -> Tile? {
            let d = HexCoord.directions[(i + 6) % 6]
            let n = state.map.normalize(HexCoord(tile.coord.q + d.q, tile.coord.r + d.r))
            guard explored.contains(n) else { return nil }
            return state.map[n]
        }
        var out = [Int](repeating: 0, count: 6)
        for i in 0..<6 {
            guard let n = neighbour(i), n.ownerCivId != owner else { continue }
            let before = neighbour(i - 1), after = neighbour(i + 1)
            out[i] = 1 | ((before == nil || before?.ownerCivId == owner) ? 2 : 0) | ((after == nil || after?.ownerCivId == owner) ? 4 : 0)
            // 2.5D (4 Dec): where our land meets another nation's, one line in our colour centred on the edge; where two
            // other nations meet, each a thin line in its own colour on its own side (8)
            if Art.shared.p25, let other = n.ownerCivId {
                let me = state.playerId
                if other == me { out[i] = 0 } else if owner != me { out[i] |= 8 }
            }
        }
        return out
    }

    private static let corners: [CGPoint] = HexCoord.corners
    // direction index -> (cornerA, cornerB): edge d spans corners d-1 and d
    private static let edgeCorners: [(Int, Int)] = (0..<6).map { (($0 + 5) % 6, $0) }
    /// The turn that carries the bottom edge (Unciv's border images face the tile below) onto edge d
    private static let edgeRotation: [CGFloat] = edgeCorners.map { e in
        let a = corners[e.0], b = corners[e.1]
        return atan2((a.y + b.y) / 2, (a.x + b.x) / 2) + .pi / 2
    }
    private static func zFor(_ c: HexCoord) -> CGFloat { -c.pixelCenter.y / HexCoord.rowStep }
    /// 2.5D: the flat ground of every tile is drawn this far under the tiles' standing art (zFor spans only the rows)
    static let groundBand: CGFloat = -1000

    /// Unciv TileLayerTerrain: an unseen tile is tinted Color.WHITE.lerp(fogOfWarColor = CHARCOAL #111111, 0.6), i.e. its
    /// colours times 0.44; blending towards black by 0.56 gives the same product
    static let fogBlend: CGFloat = 1 - (1 - 0.6 * (1 - 17.0 / 255))
    /// Unciv TileLayer.setHexagonSize (TileLayer.kt:68-79): the image is the hexagon's width, its origin the hexagon's centre
    /// (hexagonImageOriginY = width * sqrt(3) / 4 above its bottom, TileGroup.kt:40-43), and it is scaled about that origin by
    /// `scale` (the tileset's tileScales entry for the image, else its tileScale)
    static func placeHexImage(_ s: SKSpriteNode, _ tex: SKTexture, scale: Double) {
        s.size = MapScene.hexImageSize(tex)
        let originY = HexCoord.imageWidth * sqrt(3) / 4
        s.anchorPoint = CGPoint(x: 0.5, y: originY / s.size.height)
        s.position = CGPoint(x: 0, y: -HexCoord.imageHeight / 2 + originY)
        if scale != 1 { s.setScale(CGFloat(scale)) }
    }

    /// 2.5D: where a tile's portraits stand, in one row along the tile's upper left edge, the same on every tile (0 the
    /// resource, 1 the improvement when its portrait is shown) - clear of the unit in the middle and the city banner above
    static func iconSlot(_ i: Int, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPoint { CGPoint(x: -8 + CGFloat(i) * 7.5 + dx * slotScale, y: 5.5 + dy * slotScale) }
    /// The portraits' size there: smaller on the natural ground, which they would crowd
    static var slotScale: CGFloat { NaturalGround.isOn ? 0.82 : 1 }
    /// The round dark disc a 2.5D portrait sits in, ringed in white
    static func iconDisc(at p: CGPoint, z: CGFloat) -> SKShapeNode {
        let d = SKShapeNode(circleOfRadius: 3.3 * slotScale)
        d.fillColor = UIColor(red: 0.11, green: 0.09, blue: 0.07, alpha: 0.72); d.strokeColor = UIColor(red: 0.85, green: 0.74, blue: 0.5, alpha: NaturalGround.isOn ? 0.4 : 0.6); d.lineWidth = 0.3 * slotScale
        d.position = p; d.zPosition = z
        upright(d)
        return d
    }

    /// A Tiles25D image (tiles25d.py: 32 x 59 points, the hexagon's centre 21 points above the bottom), its hexagon on the
    /// tile's
    /// Cuts a 2.5D picture away past some edges of its hexagon: `a_cut` bit d for edge d (between corners d-1 and d),
    /// `a_size` the sprite's size in points, `a_lift` how far the hexagon's centre lies above the anchor (a water slab's
    /// lies lower). One shader for all; the fog's tint and alpha still come from the sprite (SKDefaultShading)
    static let edgeCutShader: SKShader = {
        var edges = ""
        for d in 0..<6 {
            let (a, b) = HexCoord.edgeCorners(d)
            let ux = b.x - a.x, uy = b.y - a.y, l = hypot(ux, uy)
            let nx = uy / l, ny = -ux / l   // outward: the corners run anticlockwise
            let dist = nx * a.x + ny * a.y
            edges += "    if (mod(floor(a_cut / \(pow(2.0, Double(d)))), 2.0) > 0.5 && dot(p, vec2(\(nx), \(ny))) > \(dist) + 0.12) { c = vec4(0.0); }\n"
        }
        let src = """
        void main() {
            vec4 c = SKDefaultShading();
            vec2 p = vec2((v_tex_coord.x - 0.5) * a_size.x, (v_tex_coord.y - \(168.0 / 472.0)) * a_size.y - a_lift);
        \(edges)    gl_FragColor = c;
        }
        """
        let sh = SKShader(source: src)
        sh.attributes = [SKAttribute(name: "a_cut", type: .float), SKAttribute(name: "a_size", type: .vectorFloat2),
                         SKAttribute(name: "a_lift", type: .float)]
        return sh
    }()

    static func place25DImage(_ s: SKSpriteNode, _ tex: SKTexture) {
        s.size = MapScene.hexImageSize(tex)
        s.anchorPoint = CGPoint(x: 0.5, y: 168.0 / 472.0)
        s.position = .zero
    }

    /// Unciv TileLayerTerrain.updateTileColor: baseTerrainColor for the first image, `color` for the rest. Nil = white (no tint).
    /// Color.lerp(c, t) = this + (c - this) * t; BROWN 0x8b4513, RED; the fog colour is the tileset's fogOfWarColor
    static func tileTint(base: Bool, visible: Bool, pillaged: Bool, terrain: String, config: TileSetConfig) -> UIColor? {
        typealias RGB = (Double, Double, Double)
        func lerp(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t) }
        func ui(_ c: RGB) -> UIColor { UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1) }
        let white: RGB = (1, 1, 1), brown: RGB = (139.0 / 255, 69.0 / 255, 19.0 / 255), red: RGB = (1, 0, 0)
        let fog = config.fogRGB
        let colorPillaged = visible && pillaged
        if base {
            let rgb = Ruleset.shared.terrains[terrain]?.rgb ?? [128, 128, 128]
            let terrainColor: RGB = rgb.count >= 3 ? (Double(rgb[0]) / 255, Double(rgb[1]) / 255, Double(rgb[2]) / 255) : (1, 215.0 / 255, 0)   // Terrain.getColor: GOLD without RGB
            switch true {
            case colorPillaged && config.useColorAsBaseTerrain: return ui(lerp(terrainColor, brown, 0.6))
            case colorPillaged: return ui(lerp(white, brown, 0.6))
            case config.useColorAsBaseTerrain && !visible: return ui(lerp(terrainColor, fog, 0.6))
            case config.useColorAsBaseTerrain: return ui(terrainColor)
            case !visible: return ui(lerp(white, fog, 0.6))
            default: return nil
            }
        }
        if colorPillaged { return ui(lerp(white, red, 0.5)) }
        if !visible { return ui(lerp(white, fog, 0.6)) }
        return nil
    }

    /// HexCoord direction -> Unciv's clock position of that neighbour (TileMap.getNeighborTileClockPosition; RiverGenerator's map)
    /// Art.layers with a mod tileset's extras - the owner's style, the tile's Unciv position (numbered variants) and
    /// Unciv TileLayerTerrain.getEdgeTileLocations: the set's edge images toward the explored neighbours (TileView.
    /// getVisibleNeighbors), each at its clock position, matched on both tiles' terrain names and base terrain type.
    /// Shared by the map and the city screen's tiles (Unciv CityTileGroup is a TileGroup drawing the same layers).
    static func tileArtLayers(_ tile: Tile, at c: HexCoord, cityEra: String?, owner: Civilization?, state: GameState, explored: Set<HexCoord>, frame: UncivSave.Frame) -> [String] {
        let ownerStyle = owner?.nationDef?.styleOrCivName
        var edges: [String] = []
        if Art.shared.hasEdgeImages && Art.shared.activeTileSet != Art.defaultSet {
            func terrainKey(_ t: Tile) -> (names: Set<String>, type: String) {
                (Set([t.baseTerrain] + (t.naturalWonder.map { [$0] } ?? []) + t.features), state.rs.terrains[t.baseTerrain]?.type.rawValue ?? "")
            }
            let neighbors: [(clock: Int, names: Set<String>, type: String)] = state.map.neighbors(of: c).compactMap { n in
                guard explored.contains(n), let nt = state.map[n], let d = c.wrappedDirection(to: n), let clock = MapScene.clockOfDirection[d] else { return nil }
                let k = terrainKey(nt); return (clock, k.names, k.type)
            }
            edges = Art.shared.edgeLocations(ours: terrainKey(state.map[c] ?? tile), neighbors: neighbors)
        }
        return Art.shared.layers(for: tile, cityEra: cityEra, ownerStyle: ownerStyle,
                                 uncivPosition: Art.shared.activeTileSet == Art.defaultSet ? nil : frame.unciv(col: c.offsetCol, row: c.offsetRow),
                                 edges: edges)
    }
    static let clockOfDirection: [Int: Int] = [HexCoord.dirN: 12, HexCoord.dirNE: 2, HexCoord.dirSE: 4, HexCoord.dirS: 6, HexCoord.dirSW: 8, HexCoord.dirNW: 10]

    /// Set by refreshTiles for the tile buildTileNode is about to build: a unit stands on it (2.5D fades what is on it)
    private var unitOnTile = false
    private func buildTileNode(_ tile: Tile, layers: [String], visible: Bool, state: GameState, explored: Set<HexCoord>, roads: Int,
                               resourceIcon: String?, provides: Bool, barbCamp: Bool, startingNations: [String], fogCut: Int = 0, groundCut: Int = 0) -> SKNode {
        let node = SKNode()
        node.position = tile.coord.pixelCenter
        node.zPosition = MapScene.zFor(tile.coord)
        var z: CGFloat = 0
        var blendZ: CGFloat = 0
        let natural = NaturalGround.isOn && (layers.isEmpty || layers.first != Art.shared.slabLayer(tile))
        var isBaseLayer = !natural   // Unciv TileLayerTerrain: taban zemin gorseli ustteki katmanlardan farkli renklenir
        // 2.5D (4 Dec): the z of the first drawing that stands up from the ground (a forest, a mine, a farm's barn): the
        // roads and railways lie under it, on the ground, where they ran over rocks, fences and trees
        var uprightZ: CGFloat? = nil
        let config = Art.shared.tileSetConfig
        // 2.5D: the slab has its height baked in; everything over it stands on its top
        let lift = Art.shared.elevation25D(tile)
        for name in layers {
            if name.hasPrefix("icon:") {
                guard let tex = Art.shared.texture(String(name.dropFirst(5)), folder: "ImprovementIcons") else { continue }
                let icon = SKSpriteNode(texture: tex); icon.size = CGSize(width: 12, height: 12); icon.position = Art.shared.p25 ? MapScene.iconSlot(1) : CGPoint(x: 0, y: -4); icon.zPosition = z; z += 0.01
                if Art.shared.p25 { icon.size = CGSize(width: 4.6 * MapScene.slotScale, height: 4.6 * MapScene.slotScale); node.addChild(MapScene.iconDisc(at: icon.position, z: z - 0.005)) }
                MapScene.upright(icon)
                if !visible { icon.color = .black; icon.colorBlendFactor = MapScene.fogBlend }
                icon.name = MapScene.improvementIconName(String(name.dropFirst(5)), cityCenter: tile.isCityCenter, rs: state.rs)
                icon.alpha = MapScene.improvementIconAlpha(icon.name, dim: selectionDim)
                node.addChild(icon); continue
            }
            if name.hasPrefix("resicon:") { continue }   // the resource portrait, drawn over the roads below
            guard let tex = Art.shared.texture(name) else { continue }
            var cutHere = false
            let cut = isBaseLayer ? fogCut | groundCut : fogCut
            // 2.5D (4 Dec): the ground reaches a little past the hexagon over its neighbours; toward a neighbour in or out of
            // sight where we are not, it stops at the edge, so the fog's dark ends on the edge (and on the border line)
            if cut != 0, name.hasPrefix("p25:"), isBaseLayer || ["p25:Blend-", "p25:Seam-", "p25:Under-", "p25:Shore-", "p25:Beach-", "p25:Shade-"].contains(where: name.hasPrefix) {
                cutHere = true
            }
            let s = SKSpriteNode(texture: tex)
            if name.hasPrefix("City center") { s.name = "cityicon" }   // Unciv layerImprovement.improvementIcon, used by battleAnimation
            let scaleKey = name.split(separator: ":", maxSplits: 1).last.map(String.init) ?? name   // the file name, as takeLastWhile { it != '/' }
            if name.hasPrefix("p25:") {
                MapScene.place25DImage(s, tex)
                s.setScale(NaturalGround.artScale(name))
                if cutHere {
                    s.shader = MapScene.edgeCutShader
                    s.setValue(SKAttributeValue(float: Float(cut)), forAttribute: "a_cut")
                    s.setValue(SKAttributeValue(vectorFloat2: vector_float2(Float(s.size.width), Float(s.size.height))), forAttribute: "a_size")
                    s.setValue(SKAttributeValue(float: Float(isBaseLayer ? lift : 0)), forAttribute: "a_lift")
                }
            }
            else { MapScene.placeHexImage(s, tex, scale: config.tileScales.isEmpty ? config.tileScale : config.tileScales[scaleKey] ?? config.tileScale) }
            if !isBaseLayer { s.position.y += lift }
            if natural, name.hasPrefix("p25:Res-") || name.hasPrefix("p25:N-Res-") { let o = Art.resourceOffset(tile.coord); s.position.x += o.x; s.position.y += o.y }
            // (4 Dec) the painted tile art stays solid, as objects in a 3D scene: no see-through building or resource under a
            // unit (it ghosted as units came near) and no faint forest under an improvement; the unit stands in front of it
            if unitOnTile, name.hasPrefix("hd:improvement:") { s.alpha = 0.45 }
            // 2.5D: a neighbour's ground over the edge (Blend- / Seam-) lies just over our base, under everything else and
            // under the rivers the row above draws across our top; fog darkens it like the ground, pillaging does not
            if name.hasPrefix("p25:Blend-") || name.hasPrefix("p25:Seam-") || name.hasPrefix("p25:Under-") {
                blendZ += 0.001
                s.zPosition = blendZ + MapScene.groundBand
                if !visible { s.color = .black; s.colorBlendFactor = MapScene.fogBlend }
                node.addChild(s); continue
            }
            if uprightZ == nil, !isBaseLayer, name.hasPrefix("p25:"),
               !Map3DPrototype.isFlat(name) || name.hasPrefix("p25:Imp-Pasture") {   // fields (farms, plantations) count as ground: a road runs over them; a pasture's fence stands over it
                uprightZ = z
            }
            s.zPosition = z; z += 0.01
            // 2.5D (4 Dec): the flat ground (the slab's top, a shore's sand, a shade) lies in a band under every tile's
            // standing art, so the rim of the tile in front no longer covers the foot of a city or a building behind it
            if Art.shared.p25, name.hasPrefix("p25:"), isBaseLayer || ["p25:Shore-", "p25:Beach-", "p25:Shade-"].contains(where: name.hasPrefix) {
                s.zPosition += MapScene.groundBand
            }
            // Unciv TileLayerTerrain.updateTileColor (TileLayerTerrain.kt:235-259): the first image gets baseTerrainColor, the
            // others `color`; Image.color multiplies the texture, which is SpriteKit's colour at blend factor 1
            let tint = MapScene.tileTint(base: isBaseLayer, visible: visible, pillaged: tile.pillaged || tile.roadPillaged,   // Unciv Tile.isPillaged: improvement or road
                                         terrain: tile.baseTerrain, config: config)
            if let t = tint { s.color = t; s.colorBlendFactor = 1 }
            isBaseLayer = false
            node.addChild(s)
            // 2.5D: a drawing's parts in the nation's colours (a city's banners) - its "-outer" / "-inner" masks, tinted
            // with the tile owner's colours
            if let rest = name.hasPrefix("p25:") ? String(name.dropFirst(4)) : nil, let owner = tile.ownerCivId.flatMap({ state.civ($0)?.nationDef }) {
                for (suffix, rgb) in [("-outer", owner.outerColor), ("-inner", owner.innerColor ?? [255, 255, 255])] where Art.shared.has25D(rest + suffix) {
                    guard let mtex = Art.shared.texture("p25:" + rest + suffix) else { continue }
                    let m = SKSpriteNode(texture: mtex)
                    MapScene.place25DImage(m, mtex)
                    m.position = s.position
                    m.color = UIColor(rgb: rgb); m.colorBlendFactor = 1; m.zPosition = 0.001
                    s.addChild(m); m.position = .zero
                }
            }
        }
        for d in tile.riverEdges where !NaturalGround.isOn {   // the natural ground's shader draws the rivers
            let edge = d == HexCoord.dirS ? "Bottom" : d == HexCoord.dirSE ? "BottomRight" : "BottomLeft"
            // 2.5D: a channel along the edge (Tiles25D River-<d>) laid over both tiles it divides: drawn above the southern
            // neighbour's ground (drawn after this tile) and under what stands on it
            if Art.shared.p25, Art.shared.has25D("River-\(d)"), let tex = Art.shared.texture("p25:River-\(d)") {
                let s = SKSpriteNode(texture: tex)
                MapScene.place25DImage(s, tex)
                s.position.y += lift
                s.zPosition = d == HexCoord.dirS ? 1.005 : 0.505
                if !visible { s.color = .black; s.colorBlendFactor = MapScene.fogBlend }
                node.addChild(s)
                // (4 Dec) a river end at the sea: its water carried on from the corner across the beaches into the water
                // (RiverMouth), where it stopped short on the sand. Corner k is shared with neighbours k and k + 1.
                if lift == 0, let mtex = Art.shared.texture("p25:RiverMouth") {
                    let (a, b) = HexCoord.edgeCorners(d)
                    for (corner, other) in [(a, (d + 5) % 6), (b, (d + 1) % 6)] {
                        let dd = HexCoord.directions[other], n = state.map.normalize(HexCoord(tile.coord.q + dd.q, tile.coord.r + dd.r))
                        guard let nt = state.map[n], state.rs.terrains[nt.baseTerrain]?.type == .water else { continue }
                        let o = HexCoord(dd.q, dd.r).pixelCenter, z0 = HexCoord(0, 0).pixelCenter
                        let dir = CGVector(dx: o.x - z0.x - corner.x, dy: o.y - z0.y - corner.y)
                        let len = max(0.01, hypot(dir.dx, dir.dy))
                        let m = SKSpriteNode(texture: mtex)
                        m.size = mtex.size(); m.anchorPoint = CGPoint(x: 0, y: 0.5)
                        m.position = CGPoint(x: corner.x - dir.dx / len * 1.2, y: corner.y - dir.dy / len * 1.2)
                        m.zRotation = atan2(dir.dy, dir.dx)
                        m.zPosition = 1.006
                        if !visible { m.color = .black; m.colorBlendFactor = MapScene.fogBlend }
                        node.addChild(m)
                    }
                }
                continue
            }
            let name = Art.shared.hd ? "hd:river:" + edge : "River-" + edge
            guard let tex = Art.shared.texture(name) else { continue }
            let s = SKSpriteNode(texture: tex)
            MapScene.placeHexImage(s, tex, scale: config.tileScale)   // Unciv updateRiver: setHexagonSize() - the config's tileScale
            s.position.y += lift
            s.zPosition = z; z += 0.01
            if !visible { s.color = .black; s.colorBlendFactor = MapScene.fogBlend }
            node.addChild(s)
        }
        // Unciv TileLayerFeatures.updateRoadImages: toward every neighbour where both tiles have a road, the tileset's Road
        // (Railroad when both are railroads) image, 10 x 6 world units, starting halfway to the neighbour (0.8 x 25 along
        // the neighbour's world vector) and pointing back at this tile's centre. The neighbour draws the other half.
        if tile.roads, natural, Art.shared.has25D("Path-0") {
            // (the natural ground) one bend from edge to edge where the way passes through (Path-<a><b>, Track-<a><b> for a
            // railway), else its arms meeting in the middle (Path-<a>)
            var arms: [(d: Int, rail: Bool)] = []
            for (i, d) in HexCoord.directions.enumerated() where roads & (1 << i) != 0 {
                guard let nt = state.map[state.map.normalize(HexCoord(tile.coord.q + d.q, tile.coord.r + d.r))], nt.roads else { continue }
                arms.append((i, tile.railroad && nt.railroad))
            }
            let through = arms.count == 2 && arms[0].rail == arms[1].rail && !tile.isCityCenter
            let names = through ? [(arms[0].rail ? "Track-" : "Path-") + "\(arms[0].d)\(arms[1].d)"] : arms.sorted { !$0.rail && $1.rail }.map { ($0.rail ? "Track-" : "Path-") + "\($0.d)" }
            for (k, n) in names.enumerated() {
                guard let tex = Art.shared.texture("p25:" + n) else { continue }
                let s = SKSpriteNode(texture: tex)
                MapScene.place25DImage(s, tex)
                s.zPosition = -0.01 + CGFloat(k) * 0.0001   // on the ground, under all that stands on the tile: not over a barn's roof
                if !visible { s.color = .black; s.colorBlendFactor = MapScene.fogBlend }
                node.addChild(s)
            }
        } else if tile.roads {
            for (i, d) in HexCoord.directions.enumerated() {
                guard roads & (1 << i) != 0 else { continue }   // no road where neither this tile nor the neighbour is visible
                let n = state.map.normalize(HexCoord(tile.coord.q + d.q, tile.coord.r + d.r))
                guard let nt = state.map[n], nt.roads else { continue }
                let rail = tile.railroad && nt.railroad
                // 2.5D: this tile's half of the road toward that neighbour (Tiles25D Road-<d> / Rail-<d>, centre to edge)
                let key25 = (rail ? "Rail-" : "Road-") + "\(i)"
                if Art.shared.p25, Art.shared.has25D(key25), let tex = Art.shared.texture("p25:" + key25) {
                    let s = SKSpriteNode(texture: tex)
                    MapScene.place25DImage(s, tex)
                    s.position.y += lift
                    s.zPosition = (uprightZ.map { $0 - 0.006 } ?? z) + 0.005 + CGFloat(i) * 0.0001
                    if !visible { s.color = .black; s.colorBlendFactor = MapScene.fogBlend }
                    node.addChild(s)
                    // toward a southern neighbour: the half's last stretch again (Road-/Rail-<d>-end), over the ground
                    // that neighbour carries across the edge (its Blend-/Seam- layers lie at +0.001...0.006 of its own z,
                    // a row (+1) or half a row (+0.5) above ours) and under everything else it draws
                    if i == HexCoord.dirS || i == HexCoord.dirSE || i == HexCoord.dirSW, Art.shared.has25D(key25 + "-end"),
                       let endTex = Art.shared.texture("p25:" + key25 + "-end") {
                        let e = SKSpriteNode(texture: endTex)
                        MapScene.place25DImage(e, endTex)
                        e.position.y += lift
                        e.zPosition = (i == HexCoord.dirS ? 1 : 0.5) + 0.008
                        if !visible { e.color = .black; e.colorBlendFactor = MapScene.fogBlend }
                        node.addChild(e)
                    }
                    continue
                }
                guard let tex = Art.shared.texture(Art.shared.hd ? (rail ? "hd:railroad" : "hd:road") : (rail ? "Railroad" : "Road"), folder: "Roads") else { continue }
                let target = HexCoord(tile.coord.q + d.q, tile.coord.r + d.r).pixelCenter
                let mid = CGPoint(x: (target.x - tile.coord.pixelCenter.x) / 2, y: (target.y - tile.coord.pixelCenter.y) / 2)
                let s = SKSpriteNode(texture: tex)
                s.anchorPoint = CGPoint(x: 0, y: 0.5)
                s.size = CGSize(width: 10 * MapScene.uncivWorldUnit, height: 6 * MapScene.uncivWorldUnit)
                s.position = CGPoint(x: mid.x, y: mid.y + lift)
                s.zRotation = atan2(-mid.y, -mid.x)
                s.zPosition = z + 0.05 + CGFloat(i) * 0.001
                if !visible { s.color = .black; s.colorBlendFactor = MapScene.fogBlend }
                node.addChild(s)
            }
        }
        // Unciv draws no marker for an improvement in progress, and a pillaged tile is only tinted (TileLayerTerrain.updateTileColor)
        // Unciv TileLayerResource: ImageGetter.getResourcePortrait, left of and above the centre, dimmed to 0.5 out of sight -
        // drawn whenever showResourcesAndImprovements is on, whether or not pixel improvements also put it in the art
        // (TileLayerMisc.kt:120-122, 191-195)
        if let r = resourceIcon, layers.contains("resicon:" + r), let tex = Art.shared.texture(r, folder: "ResourceIcons") {
            let icon = SKSpriteNode(texture: tex); icon.size = CGSize(width: 8, height: 8); icon.position = Art.shared.p25 ? MapScene.iconSlot(0) : CGPoint(x: -4, y: 3.5); icon.zPosition = z + 0.09
            MapScene.upright(icon)
            if !visible { icon.alpha = 0.5 }
            if Art.shared.p25 {
                icon.size = CGSize(width: 4.6 * MapScene.slotScale, height: 4.6 * MapScene.slotScale)
                let disc = MapScene.iconDisc(at: icon.position, z: z + 0.085); if !visible { disc.alpha = 0.5 }
                node.addChild(disc)
            }
            node.addChild(icon)
        }
        // Unciv PortraitResource: a resource icon with amount > 0 carries an amount badge in a circle (part of the icon layer)
        if resourceIcon != nil, tile.resourceAmount > 0 {
            let badge = SKShapeNode(circleOfRadius: 3.4)
            badge.fillColor = UIColor(white: 0.1, alpha: 0.85); badge.strokeColor = UIColor(white: 0.85, alpha: 0.7); badge.lineWidth = 0.3
            badge.position = Art.shared.p25 ? MapScene.iconSlot(0, dx: -3.4, dy: 2.4) : CGPoint(x: -8.5, y: 5.5); badge.zPosition = z + 0.1
            let amt = SKLabelNode(fontNamed: "AvenirNext-Bold")
            amt.text = "\(tile.resourceAmount)"; amt.fontSize = 4.5; amt.fontColor = .white; amt.verticalAlignmentMode = .center
            amt.position = badge.position; amt.zPosition = z + 0.11
            if !visible { badge.alpha = 0.55; amt.alpha = 0.55 }
            if Art.shared.p25 { badge.setScale(0.6 * MapScene.slotScale); amt.setScale(0.6 * MapScene.slotScale) }
            MapScene.upright(badge); MapScene.upright(amt)
            node.addChild(badge); node.addChild(amt)
        }
        // Unciv TileLayerResource: a resource of our own tile that the empire gets (Tile.providesResources) carries a
        // 12-unit black OtherIcons/Star under a 10-unit gold one, jutting out of the portrait's top right; not dimmed
        if resourceIcon != nil, provides, let star = Art.shared.texture("Star", folder: "OtherIcons") {
            let back = SKSpriteNode(texture: star); back.size = CGSize(width: 5, height: 5); back.color = .black; back.colorBlendFactor = 1
            back.position = Art.shared.p25 ? MapScene.iconSlot(0, dx: 2.8, dy: 3.0) : CGPoint(x: -1, y: 8); back.zPosition = z + 0.115
            let gold = SKSpriteNode(texture: star); gold.size = CGSize(width: 4.2, height: 4.2); gold.color = UIColor(red: 1, green: 0.843, blue: 0, alpha: 1); gold.colorBlendFactor = 1   // Color.GOLD
            gold.position = back.position; gold.zPosition = z + 0.116
            if Art.shared.p25 { back.setScale(0.6 * MapScene.slotScale); gold.setScale(0.6 * MapScene.slotScale) }
            MapScene.upright(back); MapScene.upright(gold)
            node.addChild(back); node.addChild(gold)
        }
        // Unciv TileLayerOverlay: a tile with an improvement equivalent to a barbarian encampment is highlighted red - it looks at
        // getShownImprovement, even when the settings hide the improvement.
        if barbCamp, let hl = Art.shared.texture("Highlight") {   // showHighlight(Color.RED): the Highlight outline at 0.3
            let highlight = MapScene.highlightSprite(hl, at: .zero, color: .red, alpha: 0.3); highlight.zPosition = z + 0.12
            node.addChild(highlight)
        }
        if let owner = tile.ownerCivId, let nation = state.civ(owner)?.nationDef {
            // A border along every edge facing someone else's land, in the nation's own colour (Unciv TileLayerBorders draws
            // two images in its two colours; one colour reads cleaner over the painted map). Drawn at full strength in sight
            // or out of it: no tint over the territory and no fading in the fog
            let outer = UIColor(rgb: nation.outerColor)
            let m = OverlayArt.stripMargin, unit = HexCoord.imageWidth / 81
            let size = CGSize(width: (81 + 2 * m) * unit, height: (15 + m) * unit)
            for (i, seg) in borderSegments(for: tile, state: state, explored: explored).enumerated() where seg != 0 {
                // (4 Dec) over every tile's ground art, not only this tile's: the southern neighbour, drawn later, laid its
                // ground and its edge blend over this tile's southern strips and broke the line; over the fog hatch (300),
                // so a line along a tile out of sight is the same colour as the rest of it.
                // On a water tile the line lies on the lowered water top.
                let edge = SKNode(); edge.zPosition = Art.shared.p25 ? 310 : z + 0.19
                let s = SKSpriteNode(texture: OverlayArt.borderStrip(leftConcave: seg & 2 != 0, rightConcave: seg & 4 != 0, half: seg & 8 != 0))
                // the strip's edge row on the tile's edge (its centred line reaches a little past it)
                s.size = size; s.anchorPoint = CGPoint(x: 0.5, y: m / (15 + m))
                if Art.shared.p25 {
                    // (4 Dec) on the edge's own two corners: the hexagon is a little flattened (slanted edges 13.9 from the
                    // centre, 16.1 long; flat ones 14 and 16), so the flat edge's strip turned onto a slanted edge lay past
                    // it - the two halves of a two-nation line overlapped, one thin and one thick
                    let (a0, b0) = HexCoord.edgeCorners(i)
                    // (4 Dec) on a water tile, a corner that touches land is at the land top's height (where the land's
                    // own line and the beach are): lowered with the water, the line ran on past the land's corner and
                    // crossed the land's line; a corner among water only stays on the water (where the fog's dark ends)
                    func cornerLift(_ k: Int) -> CGFloat {
                        guard lift != 0 else { return 0 }
                        for d in [k, (k + 1) % 6] {
                            let dd = HexCoord.directions[d], n = state.map.normalize(HexCoord(tile.coord.q + dd.q, tile.coord.r + dd.r))
                            if let nt = state.map[n], state.rs.terrains[nt.baseTerrain]?.type != .water { return 0 }
                        }
                        return lift
                    }
                    let a = CGPoint(x: a0.x, y: a0.y + cornerLift((i + 5) % 6)), b = CGPoint(x: b0.x, y: b0.y + cornerLift(i))
                    let len = hypot(b.x - a.x, b.y - a.y)
                    edge.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                    edge.zRotation = atan2(b.y - a.y, b.x - a.x)
                    if (a.x + b.x) * -sin(edge.zRotation) + (a.y + b.y) * cos(edge.zRotation) > 0 { edge.zRotation += .pi }
                    s.size.width = size.width * len / 16
                } else {
                    edge.zRotation = MapScene.edgeRotation[i]
                    s.position = CGPoint(x: 0, y: -HexCoord.imageHeight / 2)
                }
                s.color = outer; s.colorBlendFactor = 1
                edge.addChild(s)
                node.addChild(edge)
            }
        }
        // Unciv TileLayerOverlay.setFog: an explored tile out of sight carries the tileset's CrosshatchHexagon at white
        // alpha 0.2, in the overlay layer over the terrain, borders and unit sprites
        if !visible, !NaturalGround.isOn {   // (the natural ground darkens and cools it without a hexagon's edge)
            let fog = SKSpriteNode(texture: OverlayArt.crosshatchHexagon)
            fog.size = CGSize(width: HexCoord.imageWidth, height: HexCoord.imageHeight); fog.alpha = 0.2
            fog.zPosition = 300
            node.addChild(fog)
        }
        // (6 Dec) a natural wonder's name under it, as an option (UserSettings.showPlaceNames); rivers have no names in the rules
        if UserSettings.showPlaceNames, NaturalGround.isOn, let nw = tile.naturalWonder,
           // once for a wonder of several tiles: on the one no explored neighbour of it comes before
           !state.map.neighbors(of: tile.coord).contains(where: { n in explored.contains(n) && state.map[n]?.naturalWonder == nw && (n.r, n.q) > (tile.coord.r, tile.coord.q) }) {
            for (color, d, zz) in [(UIColor(red: 0.04, green: 0.07, blue: 0.10, alpha: 0.75), CGFloat(0.22), CGFloat(0)), (UIColor(red: 0.98, green: 0.93, blue: 0.80, alpha: 1), CGFloat(0), CGFloat(0.1))] {
                let l = SKLabelNode(fontNamed: "AvenirNext-DemiBold")
                l.text = Translations.shared.tr(nw); l.fontSize = 36; l.setScale(0.1); l.fontColor = color; l.alpha = visible ? 1 : 0.6
                l.verticalAlignmentMode = .center; l.position = CGPoint(x: d, y: -12.2 - d); l.zPosition = 320 + zz
                MapScene.upright(l)
                node.addChild(l)
            }
        }
        // Unciv TileLayerMisc.updateStartingLocationIcon: up to three nation portraits, 20 units at alpha 0.6, the third
        // drawn first at ((n-1)*4, (n-1)*2) from the centre and each next one (-8, -4) further, so the first sits on top;
        // more than three add the count in FIREBRICK over a CHARCOAL (0.7) shadow
        if !startingNations.isEmpty {
            let u = MapScene.uncivWorldUnit
            let shown = min(startingNations.count, 3)
            var ox = CGFloat(shown - 1) * 4, oy = CGFloat(shown - 1) * 2
            var sz = z + 0.3
            for name in startingNations.prefix(3).reversed() {
                let portrait = MapScene.nationPortrait(name, size: 20 * u)
                portrait.position = CGPoint(x: ox * u, y: oy * u); portrait.alpha = 0.6; portrait.zPosition = sz; sz += 0.01
                MapScene.upright(portrait)
                node.addChild(portrait)
                ox -= 8; oy -= 4
            }
            if startingNations.count > 3 {
                for (color, dx, dy) in [(UIColor(white: 17.0 / 255, alpha: 0.7), 14.4, -9.0), (UIColor(red: 0.698, green: 0.133, blue: 0.133, alpha: 1), 14.0, -8.4)] {
                    let l = SKLabelNode(fontNamed: "AvenirNext-Bold"); l.text = "\(startingNations.count)"; l.fontSize = 14 * u; l.fontColor = color
                    l.verticalAlignmentMode = .center; l.position = CGPoint(x: CGFloat(dx) * u, y: CGFloat(dy) * u); l.zPosition = sz; sz += 0.01
                    node.addChild(l)
                }
            }
        }
        return node
    }

    /// Unciv TileMapView.getStartingLocationNationNames and updateStartingLocationIcon's list: the nations starting on the
    /// tile (the editor's "Any Civ" entry is Spectator), those the ruleset lacks dropped, sorted by (isCityState, name)
    private func editorStartingNations(at c: HexCoord) -> [String] {
        guard isMapEditor, !editorStartingLocations.isEmpty else { return [] }
        let rs = Ruleset.shared
        var names: [String] = []
        for sl in editorStartingLocations where sl.position == c {
            let name = sl.nation.isEmpty ? "Spectator" : sl.nation
            if !names.contains(name) { names.append(name) }
        }
        return names.compactMap { n in rs.nations[n].map { (name: n, isCityState: $0.isCityState) } }
            .sorted { a, b in a.isCityState != b.isCityState ? !a.isCityState : a.name < b.name }
            .map { $0.name }
    }

    /// Unciv PortraitNation: the nation's icon (NationIcons/CityState for a city-state without its own) on a disc of its
    /// outer colour ringed in its inner colour; a nation without any icon keeps the bare disc
    private static func nationPortrait(_ name: String, size: CGFloat) -> SKNode {
        let node = SKNode()
        let def = Ruleset.shared.nations[name]
        let ring = SKShapeNode(circleOfRadius: size / 2)
        ring.fillColor = def?.innerColor.map { UIColor(rgb: $0) } ?? .white; ring.strokeColor = .clear
        let disc = SKShapeNode(circleOfRadius: size / 2 * 0.9)
        disc.fillColor = def.map { UIColor(rgb: $0.outerColor) } ?? UIColor(white: 17.0 / 255, alpha: 1); disc.strokeColor = .clear
        node.addChild(ring); node.addChild(disc)
        let tex = Art.shared.texture(name, folder: "NationIcons")
            ?? ((def?.isCityState ?? false) ? Art.shared.texture("CityState", folder: "NationIcons") : nil)
        if let tex {
            // a nation's round flag fills the disc inside its inner-colour ring; the CityState symbol keeps 0.7
            let k: CGFloat = Art.shared.texture(name, folder: "NationIcons") != nil && name != "CityState" ? 0.86 : 0.7
            let icon = SKSpriteNode(texture: tex); icon.size = CGSize(width: size * k, height: size * k)
            node.addChild(icon)
        }
        return node
    }

    // MARK: city buttons and unit art, drawn again piece by piece
    /// A layer drawn in pieces - a city's button, a unit's art - each kept with the model it was drawn from and with its
    /// world-wrap copies. refreshUnits hands over every piece's model in the order the layer is filled: a piece whose
    /// model is unchanged keeps its nodes, any other is drawn again in its place, so the layer holds the very nodes a
    /// drawing from nothing gives, in the same order. Unciv draws them anew on every update (CityButton.update clears its
    /// table, TileLayerUnitFlag.clearSlots makes a new UnitIconGroup), which costs libGDX next to nothing; a city button
    /// of SKShapeNodes and SKLabelNodes does not come that cheap, and redrawing every one on every tap held the main
    /// thread for a tenth of a second late in a game. What a piece looks like is its model and nothing else.
    private final class PieceLayer<Model: Equatable> {
        let layer: SKNode
        private var order: [Int] = []
        private var pieces: [Int: (model: Model, nodes: [SKNode])] = [:]
        /// drawn again at the next sync whatever their model says (a battle animation moved and tinted their nodes)
        var redraw: Set<Int> = []
        init(_ layer: SKNode) { self.layer = layer }
        func sync(_ wanted: [(id: Int, model: Model)], build: (Model) -> [SKNode]) {
            let redraw = self.redraw
            self.redraw = []
            let ids = Set(wanted.map(\.id))
            for id in order where !ids.contains(id) { pieces.removeValue(forKey: id)?.nodes.forEach { $0.removeFromParent() } }
            // the layer's children are the nodes of `old` from `j` on, after the `cursor` nodes of the pieces already placed
            var old = order.filter { ids.contains($0) }
            var j = 0, cursor = 0
            var newOrder: [Int] = []
            newOrder.reserveCapacity(wanted.count)
            for (id, model) in wanted {
                func place(_ nodes: [SKNode]) { for (k, n) in nodes.enumerated() { layer.insertChild(n, at: cursor + k) } }
                if let p = pieces[id] {
                    let inPlace = j < old.count && old[j] == id
                    if inPlace { j += 1 } else if let k = old[j...].firstIndex(of: id) { old.remove(at: k) }
                    if p.model == model && !redraw.contains(id) {
                        if !inPlace { p.nodes.forEach { $0.removeFromParent() }; place(p.nodes) }
                    } else {
                        p.nodes.forEach { $0.removeFromParent() }
                        let nodes = build(model)
                        place(nodes)
                        pieces[id] = (model, nodes)
                    }
                } else {
                    let nodes = build(model)
                    place(nodes)
                    pieces[id] = (model, nodes)
                }
                cursor += pieces[id]?.nodes.count ?? 0
                newOrder.append(id)
            }
            order = newOrder
        }
    }
    /// A texture compared by identity: Art hands out one SKTexture per image, and a new one once its cache is emptied
    /// A unit flag's action image as a white SF Symbol (the symbol its unit action button shows), made once per name so
    /// the flag's model compares equal from one refresh to the next
    nonisolated(unsafe) private static var badgeSymbols: [String: SKTexture] = [:]
    private static func badgeSymbol(_ name: String) -> SKTexture? {
        if let t = badgeSymbols[name] { return t }
        guard let sym = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
        let side: CGFloat = 48
        let img = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            let s = sym.size, k = min(side / s.width, side / s.height) * 0.9
            let r = CGRect(x: (side - s.width * k) / 2, y: (side - s.height * k) / 2, width: s.width * k, height: s.height * k)
            sym.draw(in: r)
        }
        let t = SKTexture(image: img); t.filteringMode = .linear
        badgeSymbols[name] = t
        return t
    }
    private struct TextureRef: Equatable {
        let texture: SKTexture?
        static func == (a: Self, b: Self) -> Bool { a.texture === b.texture }
    }
    /// Everything a city button shows (Unciv CityButton: CityTable, DefenceTable, StatusTable, InfluenceTable, the health
    /// bar) and where it stands
    private struct CityButtonModel: Equatable {
        var id: Int
        var coord: HexCoord
        var wrap: CGFloat?          // the world's width on a world-wrap map: the button's two shifted copies
        var pop: Int
        var name: String
        var labelColor: [Int]       // the civ's inner colour: every label and tinted icon of the CityTable
        var fill: [Int]
        var frame: Int              // CityTable's border: 1 the selected civ's city, 2 at war with it, 0 the dark one
        var capital: Int            // CityTable.addCityText: 0 none, 1 OtherIcons/Capital, 2 NationIcons/CityState tinted
        var religionIcon: TextureRef?
        var religionIconTinted = true   // Unciv's white symbol takes the inner colour; our painted one stays as drawn
        var civIcon: TextureRef     // CityTable.addCivIcon beside a city that is not the viewer's
        var civIconTinted: Bool     // a city-state's white symbol takes the inner colour; a nation's painted flag stays as drawn
        var strength: String
        var strengthFrame: Int      // DefenceTable.bgBorderColor: 1 the viewer's city, 2 at war with the viewer, 0 none
        var growth: BarModel?       // CityTable isShowDetailedInfo: addCityGrowthBar
        var production: BarModel?   // and addCityConstruction
        var constructionIcon: TextureRef?
        var constructionPortrait: Bool  // a building's or unit's portrait (circled), not a perpetual's bare image
        var statusIcons: [TextureRef]   // StatusTable, in its order
        var air: Int                // AirUnitTable over the DefenceTable
        var influence: CGFloat?     // InfluenceTable: the influence, clamped to ±60
        var influenceLevel: Int     // its colour: 0 unforgivable, 1 enemy, 2 afraid, 3 neutral or friend, 4 ally, 5 other
        var health: CGFloat?        // the health bar of a hurt city, in sight or not (Unciv 5.0.4)
        var hiddenMarkers: [Int]    // updateHiddenUnitMarkers: HiddenUnitMarkerPosition ordinals (0 left, 1 centre, 2 right)
        var wasDown: Bool
        var isDown: Bool
    }
    /// ImageGetter.getProgressBarVertical with its setSemiProgress, and the turns label beside it
    private struct BarModel: Equatable {
        var fraction: CGFloat
        var next: CGFloat?
        var starving: Bool
        var turns: String
    }
    /// Everything a unit's art shows (Unciv TileLayerUnitSprite, and TileLayerUnitFlag's UnitIconGroup) and where it stands
    private struct UnitArtModel: Equatable {
        var id: Int
        var coord: HexCoord
        var wrap: CGFloat?
        var stack: Int              // its place among the units drawn on its tile
        /// 2.5D, a tile holding a civilian and a military unit: -1 the military one (left, a little back), +1 the civilian
        /// (right, a little in front), so neither covers the other; 0 a unit alone
        var side: CGFloat = 0
        var texture: TextureRef
        var outer: [Int]
        var inner: [Int]
        var flagAlpha: CGFloat
        var hd: Bool
        var health: Int
        var fortified: Bool
        var badgeIcon: TextureRef
        var badgeEmoji: String?
        var enemy: Bool
        var air: Int?
        var selected: Bool
        var glowing: Bool
        var walking: Bool
        // 2.5D: a low-poly figure with its nation-colour masks (Tiles25D Unit-<name>-outer/-inner), the art's scale (the
        // other units' sharp art is drawn smaller there, so a unit takes less of its tile) and the tile's height
        var outerMask = TextureRef(texture: nil)
        var innerMask = TextureRef(texture: nil)
        var scale: CGFloat = 1
        var lift: CGFloat = 0
        var p25 = false
        var lowPoly = false   // the figure is Tiles25D's (its masks are optional: a unit may have no nation-colour part)
        /// Unciv's "None" unit set: no unit art (TileLayerUnitSprite finds no image), only the flag (TileLayerUnitFlag's
        /// UnitIconGroup: the unit's UnitIcons image in the nation's inner colour on a disc in its outer colour); `texture`
        /// is then that icon
        var flagOnly = false
    }
    private lazy var cityButtons = PieceLayer<CityButtonModel>(labelLayer)
    private lazy var unitArt = PieceLayer<UnitArtModel>(unitLayer)

    /// A node and, on a world-wrap map, its copies shifted a world's width to the left and right (addWrapped)
    private static func wrapped(_ node: SKNode, _ wrap: CGFloat?) -> [SKNode] {
        guard let w = wrap else { return [node] }
        var out = [node]
        for k in [-1.0, 1.0] { if let dup = node.copy() as? SKNode { dup.position.x += k * w; out.append(dup) } }
        return out
    }

    private static func makeCityButton(_ m: CityButtonModel) -> [SKNode] {
        let banner = SKNode()
        banner.name = "citybanner\(m.id)"   // Unciv CityButton: its own touch target (handleTap)
        banner.position = m.coord.pixelCenter
        banner.zPosition = MapScene.zFor(m.coord)
        // Unciv's sizes are world units at zoom 1 (the button sits in the tile group): s for lengths, fs for font sizes
        let s: CGFloat = MapScene.uncivWorldUnit, fs: CGFloat = MapScene.uncivWorldUnit
        let charcoal = UIColor(white: 0.13, alpha: 1)   // ImageGetter.CHARCOAL
        let inner = UIColor(rgb: m.labelColor)
        func text(_ t: String, _ size: CGFloat, _ c: UIColor) -> SKLabelNode {
            let l = SKLabelNode(fontNamed: "AvenirNext-Bold"); l.text = t; l.fontSize = size; l.fontColor = c
            l.verticalAlignmentMode = .center; l.horizontalAlignmentMode = .center; return l
        }
        func icon(_ t: SKTexture?, _ size: CGFloat, tint: UIColor? = nil) -> SKSpriteNode {
            let i = SKSpriteNode(texture: t); i.size = CGSize(width: size, height: size)
            if let tint { i.color = tint; i.colorBlendFactor = 1 }
            return i
        }
        /// BorderedTable: the border shape drawn borderSize/2 beyond the background on every side, the background over it
        func bordered(_ size: CGSize, radius: CGFloat, topOnly: Bool, fill: UIColor, border: UIColor, borderSize: CGFloat) -> SKNode {
            func shape(_ sz: CGSize, _ r: CGFloat) -> SKShapeNode {
                let rect = CGRect(x: -sz.width / 2, y: -sz.height / 2, width: sz.width, height: sz.height)
                // UIKit's corner names are y-down: its "bottom" corners are the top ones on the map
                let corners: UIRectCorner = topOnly ? [.bottomLeft, .bottomRight] : .allCorners
                let n = SKShapeNode(path: UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: r, height: r)).cgPath)
                n.strokeColor = .clear; return n
            }
            let node = SKNode()
            let b = shape(CGSize(width: size.width + borderSize, height: size.height + borderSize), radius + borderSize / 2); b.fillColor = border
            let f = shape(size, radius); f.fillColor = fill
            node.addChild(b); node.addChild(f)
            return node
        }
        /// ImageGetter.getProgressBarVertical(4, 30, fraction, colour, CHARCOAL, 1) with setSemiProgress(colour.darken(0.4)),
        /// at 0.8 alpha; the bars fill from the bottom
        func bar(_ fraction: CGFloat, _ next: CGFloat?, _ color: UIColor) -> SKNode {
            let w = 4 * s, h = 30 * s, pad = 1 * s
            let node = SKNode(); node.alpha = 0.8
            let back = SKShapeNode(rectOf: CGSize(width: w, height: h)); back.fillColor = charcoal; back.strokeColor = .clear; node.addChild(back)
            func part(_ f: CGFloat, _ c: UIColor) {
                let ph = h * min(max(f, 0), 1); guard ph > 0 else { return }
                let r = SKShapeNode(rect: CGRect(x: -(w - 2 * pad) / 2, y: -h / 2, width: w - 2 * pad, height: ph)); r.fillColor = c; r.strokeColor = .clear; node.addChild(r)
            }
            var aa: CGFloat = 0, r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
            color.getRed(&r, green: &g, blue: &bl, alpha: &aa)
            if let next { part(next, UIColor(red: r * 0.6, green: g * 0.6, blue: bl * 0.6, alpha: 1)) }   // Color.darken(0.4)
            part(fraction, color)
            return node
        }

        // CityTable: one row - population, growth bar*, capital icon / name / religion icon, construction bar* and
        // portrait*, the civ icon (* only with isShowDetailedInfo)
        // CityButton is a Table packed from the bottom of its tile group (the wrapper sits at tileX/tileY, the button at
        // y 0, centerX): the StatusTable (padTop 3), the InfluenceTable (padTop 1), the CityTable, the DefenceTable and
        // the AirUnitTable (padBottom 5) above one another. The group's bottom lies 0.75 x hexagonImageOriginY
        // (TileGroup: the hexagon image at -originY/4, its centre originY above that) below the tile's centre.
        let groupBottom = -0.75 * (81.0 / 2 * 0.8660254) * s
        let statusBlock = (m.statusIcons.isEmpty ? 0 : 18 * s) + 3 * s
        let influenceBlock: CGFloat = m.influence == nil ? 0 : (5 + 2) * s + 1 * s
        let tableH = 34 * s, cy = groupBottom + statusBlock + influenceBlock + tableH / 2
        let row = SKNode(); var x: CGFloat = 4 * s   // pad(0, 4, 0, 4)
        func place(_ n: SKNode, width: CGFloat) { n.position.x = x + width / 2; row.addChild(n); x += width }
        let popLabel = text("\(m.pop)", 18 * fs, inner)
        place(popLabel, width: max(26 * s, popLabel.frame.width))
        let turnsFont = 13 * fs
        if let g = m.growth {
            x += 2 * s   // padLeft(2)
            let t = text(g.turns, turnsFont, inner); t.verticalAlignmentMode = .bottom
            let w = 4 * s + 2 * s + t.frame.width
            let b = bar(g.starving ? 1 : g.fraction, g.next, g.starving ? UIColor(Theme.danger) : UIColor(Theme.good))
            b.position.x = x + 2 * s; row.addChild(b)
            t.position = CGPoint(x: x + 6 * s + t.frame.width / 2, y: -15 * s); row.addChild(t)   // expandY().bottom()
            x += max(6 * s, w)
        }
        x += 10 * s   // padLeft(10)
        if m.capital != 0 {
            let c = m.capital == 2 ? icon(Art.shared.texture("CityState", folder: "NationIcons"), 20 * s, tint: inner)
                : icon(Art.shared.texture("Capital", folder: "OtherIcons"), 20 * s)
            place(c, width: 20 * s); x += 5 * s
        }
        let nameLabel = text(m.name, 18 * fs, inner)
        place(nameLabel, width: nameLabel.frame.width)
        if let r = m.religionIcon { x += 5 * s; place(icon(r.texture, 20 * s, tint: m.religionIconTinted ? inner : nil), width: 20 * s) }
        x += 10 * s   // padRight(10)
        if let p = m.production {
            let t = text(p.turns, turnsFont, inner); t.verticalAlignmentMode = .bottom
            t.position = CGPoint(x: x + t.frame.width / 2, y: -15 * s); row.addChild(t)
            let b = bar(p.fraction, p.next, UIColor(Theme.gold)); b.position.x = x + t.frame.width + 2 * s + 2 * s; row.addChild(b)
            x += max(6 * s, t.frame.width + 6 * s) + 2 * s   // padRight(2)
            // getConstructionPortrait(name, 24): the portrait's circle and thin outer circle; an empty queue leaves no cell
            // `add(icon).minWidth(26f)`: the cell stays when the icon is null
            do {
                let cell = SKNode()
                if let tex = m.constructionIcon?.texture, !m.constructionPortrait { cell.addChild(icon(tex, 24 * s)) }
                else if let tex = m.constructionIcon?.texture {
                    let disc = SKShapeNode(circleOfRadius: 12 * s); disc.fillColor = UIColor(Theme.panelDark); disc.strokeColor = .white; disc.lineWidth = 0.4
                    cell.addChild(disc); cell.addChild(icon(tex, 16 * s))
                }
                place(cell, width: 26 * s)
            }
        }
        if let civ = m.civIcon.texture { place(icon(civ, 20 * s, tint: m.civIconTinted ? inner : nil), width: 26 * s) }   // icon.color = getCivInnerColor()
        x += 4 * s
        let tableW = x
        for c in row.children { c.position.x -= tableW / 2 }
        let frameSize: CGFloat = m.frame != 0 ? 4 * s : 2 * s
        let frameColor = m.frame == 1 ? UIColor(red: 0.914, green: 0.914, blue: 0.675, alpha: 1)   // #E9E9AC
            : m.frame == 2 ? UIColor(red: 0.902, green: 0.196, blue: 0, alpha: 1) : charcoal         // #E63200, CHARCOAL
        let table = bordered(CGSize(width: tableW, height: tableH), radius: tableH * 0.4, topOnly: false,
                             fill: UIColor(rgb: m.fill).withAlphaComponent(0.9), border: frameColor, borderSize: frameSize)
        table.position.y = cy; row.position.y = cy
        banner.addChild(table); banner.addChild(row)

        // DefenceTable right above it: pad(2, 3, 0, 3), CHARCOAL, a border of 4
        let strength = text(m.strength, 12 * fs, .white)
        let dSize = CGSize(width: strength.frame.width + 6 * s, height: strength.frame.height + 2 * s)
        let dTop = cy + tableH / 2 + dSize.height
        let defence = bordered(dSize, radius: dSize.height * 0.4, topOnly: true, fill: charcoal,
                               border: m.strengthFrame == 1 ? UIColor(red: 1, green: 0.929, blue: 0.784, alpha: 1) : m.strengthFrame == 2 ? .red : charcoal,
                               borderSize: 4 * s)
        defence.position.y = cy + tableH / 2 + dSize.height / 2
        strength.position.y = defence.position.y - s
        banner.addChild(defence); banner.addChild(strength)
        // AirUnitTable over it, padBottom(5): the aircraft and the count in the civ's inner colour on its outer colour
        if m.air > 0 {
            let count = text("\(m.air)", 14 * fs, inner)
            let w = 14 * s + count.frame.width + 20 * s, h = max(14 * s, count.frame.height) + 4 * s
            let air = bordered(CGSize(width: w, height: h), radius: h / 2, topOnly: false, fill: UIColor(rgb: m.fill), border: UIColor(rgb: m.fill), borderSize: 0)
            air.position.y = dTop + 5 * s + h / 2
            let plane = icon(Art.shared.texture("Aircraft", folder: "OtherIcons"), 14 * s, tint: inner)
            plane.position = CGPoint(x: -w / 2 + 10 * s + 7 * s, y: air.position.y)
            count.position = CGPoint(x: plane.position.x + 7 * s + count.frame.width / 2, y: air.position.y)
            banner.addChild(air); banner.addChild(plane); banner.addChild(count)
        }
        var below = cy - tableH / 2
        // Hidden unit markers: little triangles just below the CityTable, pointing down until the button is moved
        for pos in m.hiddenMarkers {
            let t = icon(Art.shared.texture("Triangle", folder: "OtherIcons"), 1, tint: inner)
            t.size = CGSize(width: 12 * s, height: 8 * s)
            if !m.isDown { t.zRotation = .pi }
            t.position = CGPoint(x: CGFloat(pos - 1) * 60 * s, y: below - 4 * s)
            banner.addChild(t)
        }
        if let infl = m.influence {
            // InfluenceTable(influence, level, 100, 5): four quarter pieces, -60..-30, -30..0, 0..30, 30..60, filled away
            // from the middle, DARK_GRAY where empty, on a CHARCOAL background with 1 of padding
            let w = 100 * s, h = 5 * s, piece = w / 4
            below -= 1 * s
            let back = SKShapeNode(rectOf: CGSize(width: w + 8 * s, height: h + 2 * s)); back.fillColor = charcoal; back.strokeColor = .clear
            back.position.y = below - (h + 2 * s) / 2; banner.addChild(back)
            let color: UIColor = {
                switch m.influenceLevel {
                case 0: return .red
                case 1: return .orange
                case 2: return .yellow
                case 3: return UIColor(red: 0.6, green: 1, blue: 0, alpha: 1)      // Color.LIME
                case 4: return UIColor(red: 0.5, green: 0.72, blue: 1, alpha: 1)   // Color.SKY
                default: return UIColor(white: 0.35, alpha: 1)                     // Color.DARK_GRAY
                }
            }()
            let n = infl / 30
            var pct: [CGFloat] = [0, 0, 0, 0]
            if n < -1 { pct[0] = -n - 1; pct[1] = 1 } else if n < 0 { pct[1] = -n } else if n < 1 { pct[2] = n } else { pct[2] = 1; pct[3] = n - 1 }
            for i in 0..<4 {
                let left = -w / 2 - 3 * s + CGFloat(i) * (piece + 2 * s)
                let full = piece * pct[i], negative = i < 2
                let e = SKShapeNode(rect: CGRect(x: negative ? left : left + full, y: -h / 2, width: piece - full, height: h)); e.fillColor = UIColor(white: 0.25, alpha: 1); e.strokeColor = .clear
                let f = SKShapeNode(rect: CGRect(x: negative ? left + piece - full : left, y: -h / 2, width: full, height: h)); f.fillColor = color; f.strokeColor = .clear
                e.position.y = back.position.y; f.position.y = back.position.y
                banner.addChild(e); if full > 0 { banner.addChild(f) }
            }
            below -= h + 2 * s
        }
        if !m.statusIcons.isEmpty {
            // StatusTable: icons of 18, 2 apart, padTop(3)
            let size = 18 * s, gap = 2 * s
            let total = CGFloat(m.statusIcons.count) * size + CGFloat(m.statusIcons.count - 1) * gap
            for (i, t) in m.statusIcons.enumerated() {
                let ic = icon(t.texture, size)
                ic.position = CGPoint(x: -total / 2 + size / 2 + CGFloat(i) * (size + gap), y: below - 3 * s - size / 2)
                banner.addChild(ic)
            }
        }
        if let frac = m.health {
            // getHealthBar(health, maxHealth, 100, 3): pad 1 on a CHARCOAL background, just inside the CityTable's top
            let w = 100 * s, h = 3 * s
            let back = SKShapeNode(rectOf: CGSize(width: w + 2 * s, height: h + 2 * s)); back.fillColor = charcoal; back.strokeColor = .clear
            back.position.y = cy + tableH / 2 - (h + 2 * s) / 2 - 1 * s
            let fg = SKShapeNode(rect: CGRect(x: -w / 2, y: -h / 2, width: w * frac, height: h)); fg.fillColor = frac > 2.0 / 3 ? .green : frac > 1.0 / 3 ? .orange : .red; fg.strokeColor = .clear
            fg.position.y = back.position.y
            banner.addChild(back); banner.addChild(fg)
        }
        // Unciv CityButton.moveButtonDown / moveButtonUp: a tapped (selected) city's button drops by its own
        // height over 0.4s with Interpolation.swingOut, and rises back over 0.4s (sine) once deselected. The model holds
        // where it was and where it goes: the refresh after the move draws it again where it came to rest. Unciv moves
        // each button to its own tile group's x (`Actions.moveTo(tileGroup.x, tileGroup.y - height)`); the world-wrap
        // copies here are node copies that run the same action, so it moves y alone and each copy keeps its own x,
        // a world's width from the button, where move(to:) with the button's own point would carry them onto it.
        // The button moves inside its wrapper (TileLayerCityButton.cityButtonWrapper), which clampCityButtonSize scales
        // about the tile's centre - the drop shrinks with the button.
        banner.position = .zero
        let downY = -banner.calculateAccumulatedFrame().height
        banner.position.y = m.wasDown ? downY : 0
        if m.isDown != m.wasDown {
            let a = SKAction.moveTo(y: m.isDown ? downY : 0, duration: 0.4)
            a.timingFunction = m.isDown ? MapScene.swingOut : MapScene.sine
            banner.run(a)
        }
        let wrapper = SKNode()
        wrapper.name = banner.name; banner.name = nil
        wrapper.position = m.coord.pixelCenter; wrapper.zPosition = banner.zPosition; banner.zPosition = 0
        wrapper.addChild(banner)
        // no fireworks here: Unciv's WLTK day fireworks are the city screen's (CityScreen.kt:150), not the world map's
        return wrapped(wrapper, m.wrap)
    }

    private static func makeUnitArt(_ m: UnitArtModel) -> [SKNode] { wrapped(makeUnitSprite(m), m.wrap) }
    /// A unit's painted walk cycle in 2.5D (Tiles25D Unit-<name>~walk1...4 and their -outer / -inner masks), if it has one
    /// (4 Dec) a painted 2.5D unit's size on the map, by its drawing's frame (units25d.py): every drawing is fitted to
    /// the same height, so a figure stood two-thirds of a tile high, a ship as wide as the tile and a tank or a wagon
    /// as tall as a man; each kind is brought down to its own size beside the others (a soldier about a third of the
    /// tile's height, a rider a little taller, a machine about a soldier's height, a ship two-thirds of the tile wide)
    static func unitScale25D(_ size: CGSize, embarked: Bool) -> CGFloat {
        let w = size.width, h = size.height
        if embarked { return 0.55 }                    // a rowboat, under a ship's size
        if abs(w - h) < 1 { return 0.7 }               // ships (30 x 30)
        if w > h * 1.1 { return 0.55 }                 // machines, wagons, aircraft (26 x 22, 28 x 22)
        if w <= h * 0.75 { return h > 25 ? 0.62 : 0.7 } // a man (16 x 22); the giant robot (22 x 30)
        return h > 30 ? 0.58 : 0.66                    // a rider (24 x 26); an elephant (30 x 32)
    }

    static func walkFrames(_ unitName: String) -> (art: [SKTexture], outer: [SKTexture], inner: [SKTexture])? {
        guard Art.shared.p25 else { return nil }
        let art = (1...4).compactMap { i in Art.shared.has25D("Unit-\(unitName)~walk\(i)") ? Art.shared.texture("p25:Unit-\(unitName)~walk\(i)") : nil }
        guard art.count == 4 else { return nil }
        func masks(_ suffix: String) -> [SKTexture] {
            let m = (1...4).compactMap { i in Art.shared.has25D("Unit-\(unitName)~walk\(i)\(suffix)") ? Art.shared.texture("p25:Unit-\(unitName)~walk\(i)\(suffix)") : nil }
            return m.count == 4 ? m : []
        }
        return (art, masks("-outer"), masks("-inner"))
    }

    private static func makeUnitSprite(_ m: UnitArtModel) -> SKSpriteNode {
        let tex = m.flagOnly ? nil : m.texture.texture
        let texSize = m.flagOnly ? CGSize(width: 25, height: 25) : tex?.size() ?? .zero
        // Unciv ImagePacker: every atlas is filtered MipMapLinearLinear, so the art is drawn smoothed, not as square pixels.
        // A dark copy a pixel behind it lifts it off the terrain.
        let shadow = SKSpriteNode(texture: tex)
        shadow.size = CGSize(width: texSize.width * 0.8, height: texSize.height * 0.8)
        shadow.anchorPoint = CGPoint(x: 0.5, y: 0)
        shadow.color = .black; shadow.colorBlendFactor = 1; shadow.alpha = 0.45
        shadow.position = CGPoint(x: 0.7, y: -0.7)
        shadow.name = "shadow"   // part of the art: it walks and lunges with the unit, unlike the flag and badges
        let sprite = SKSpriteNode(texture: tex)
        sprite.name = "u\(m.id)"   // the battle animation finds the attacker by name, not by guessing at its position
        if m.flagOnly { sprite.color = .clear; shadow.color = .clear }   // no texture: a clear node the flag and bars hang on
        sprite.size = CGSize(width: texSize.width * 0.8 * (m.lowPoly ? m.scale : 1), height: texSize.height * 0.8 * (m.lowPoly ? m.scale : 1))
        shadow.size = sprite.size
        sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
        sprite.addChild(shadow); shadow.zPosition = -0.05
        // 2.5D (20 Oct): no dark copy behind the painted figure - offset and seen through a faded unit it read as a second
        // unit; the ground ring's soft disc grounds it instead (the node stays, hidden, for the walk code)
        if m.p25 { shadow.isHidden = true }
        for (mask, rgb) in [(m.outerMask.texture, m.outer), (m.innerMask.texture, m.inner)] {
            guard let mask else { continue }
            let tinted = SKSpriteNode(texture: mask)
            tinted.size = sprite.size; tinted.anchorPoint = sprite.anchorPoint
            tinted.color = m.p25 ? OverlayArt.clothTone(UIColor(rgb: rgb)) : UIColor(rgb: rgb); tinted.colorBlendFactor = 1; tinted.zPosition = 0.01
            tinted.name = "mask"   // part of the art, as the shadow: it walks with the unit
            sprite.addChild(tinted)
        }
        let n = CGFloat(m.stack)
        // the low-poly figure is smaller: the next unit on the tile stands closer
        let step: CGFloat = m.p25 ? 0.7 : 1
        // 2.5D: every unit stands with its feet just below the tile's centre, on the tile's top
        // (5 Dec) a little below the face centre, so a lone unit sits in the middle of its tile, not on its front edge
        let footY: CGFloat = m.p25 ? (m.lowPoly ? -3.5 : -3.0) : -9
        if m.p25 && m.side != 0 {
            sprite.position = CGPoint(x: m.coord.pixelCenter.x + m.side * 6.5, y: m.coord.pixelCenter.y + footY - m.side * 1.5 + m.lift)
            sprite.zPosition = MapScene.zFor(m.coord) + (m.side > 0 ? 0.1 : 0)
        } else {
            sprite.position = CGPoint(x: m.coord.pixelCenter.x + n * 6 * step, y: m.coord.pixelCenter.y + footY + n * 3 * step + m.lift)
            sprite.zPosition = MapScene.zFor(m.coord) + n * 0.1
        }
        // Civ colour flag
        let flag = SKShapeNode(circleOfRadius: m.flagOnly ? 8.5 : 3.2)
        flag.fillColor = UIColor(rgb: m.outer); flag.strokeColor = UIColor(rgb: m.inner); flag.lineWidth = m.flagOnly ? 1 : 0.6
        flag.alpha = m.flagAlpha   // Unciv "Unit icon opacity", half faded for a unit of ours out of movement (UnitIconGroup)
        flag.position = CGPoint(x: -11, y: 22); flag.zPosition = 0.5
        if m.flagOnly {
            // the "None" unit set: the flag alone, where the art would stand, the unit's icon on it in the inner colour
            shadow.isHidden = true
            flag.position = CGPoint(x: 0, y: 11); flag.name = "flagdisc"
            if let icon = m.texture.texture {
                let i = SKSpriteNode(texture: icon); i.size = CGSize(width: 11, height: 11)
                i.color = UIColor(rgb: m.inner); i.colorBlendFactor = 1
                flag.addChild(i)
            }
        }
        if m.hd {
            // the medallion is the flag: it takes the opacity and the out-of-movement fade, and the rings centre on it
            // (2.5D: the figure stays solid - a see-through figure showed the tile's art through it - and its ground ring fades)
            if !m.p25 { sprite.alpha = flag.alpha }
            flag.isHidden = true
            flag.position = CGPoint(x: 0, y: m.lowPoly ? 2.0 : m.p25 ? 2.6 : 10.2)   // 2.5D: the rings lie flat round the figure's base
        }
        sprite.addChild(flag)
        if m.health < 100 {
            let w: CGFloat = 18
            let back = SKShapeNode(rectOf: CGSize(width: w, height: 1.6)); back.fillColor = .darkGray; back.strokeColor = .clear; back.position = CGPoint(x: 0, y: -2)
            let frac = CGFloat(m.health) / 100
            let fg = SKShapeNode(rectOf: CGSize(width: w * frac, height: 1.6)); fg.fillColor = frac > 2.0 / 3 ? .green : frac > 1.0 / 3 ? .orange : .red; fg.strokeColor = .clear; fg.position = CGPoint(x: -(w - w * frac) / 2, y: -2)
            // Unciv UnitIconGroup: ImageGetter.getHealthBar, drawn as it stands (the animated bar is the BattleTable's)
            sprite.addChild(back); sprite.addChild(fg)
        }
        // Unciv UnitIconGroup.getBackgroundDrawableForUnit: a fortified or guarding unit's flag takes the UnitFlagFortify
        // shape, for every viewer - drawn here as a shield beside the flag, apart from the action image below.
        if m.fortified {
            if let tex = Art.shared.texture("Shield", folder: "OtherIcons") {   // our OtherIcons/Shield art, not the emoji
                let f = SKSpriteNode(texture: tex); f.size = CGSize(width: 6, height: 6); f.position = CGPoint(x: -11, y: 16.5); sprite.addChild(f)
            } else { let f = SKLabelNode(text: "🛡"); f.fontSize = 7; f.position = CGPoint(x: -11, y: 14); sprite.addChild(f) }
        }
        if let tex = m.badgeIcon.texture {
            let disc = SKShapeNode(circleOfRadius: 4); disc.fillColor = UIColor(white: 0.13, alpha: 0.9); disc.strokeColor = .white; disc.lineWidth = 0.4
            disc.position = CGPoint(x: 11, y: 22.5); sprite.addChild(disc)
            let icon = SKSpriteNode(texture: tex); icon.size = CGSize(width: 6, height: 6); disc.addChild(icon)
            if m.lowPoly {
                // beside the small painted figure's head: up there it stood over the next tile and seemed to be that one's
                disc.setScale(0.62); disc.strokeColor = UIColor(red: 0.85, green: 0.74, blue: 0.5, alpha: 0.7)
                disc.position = CGPoint(x: sprite.size.width * 0.32 + 1.6, y: sprite.size.height * 0.86)
            }
        } else if let e = m.badgeEmoji {
            let f = SKLabelNode(text: e); f.fontSize = 6; f.position = CGPoint(x: 11, y: 20); sprite.addChild(f)
        }
        if m.enemy {
            // Unciv UnitIconGroup.highlightRed: the flag's selection shape behind it turns red (`flagSelection.color =
            // colorFromRGB(230, 0, 0)`) - a red glow where the selected unit's is white, not a ring round it
            if m.p25 && !m.flagOnly {
                // 2.5D (4 Dec): a soft red glow on the ground round the figure's feet, where it was a hard red ring
                let red = SKSpriteNode(texture: OverlayArt.softLight)
                red.size = CGSize(width: 15, height: 7.5); red.color = UIColor(red: 0.95, green: 0.12, blue: 0.1, alpha: 1); red.colorBlendFactor = 1
                red.alpha = 0.55
                red.position = flag.position; red.zPosition = -0.42
                sprite.addChild(red)
            } else {
                let red = SKShapeNode(circleOfRadius: m.flagOnly ? 10 : m.lowPoly ? 5.5 : m.hd ? 11.5 : 5)
                // (Unciv 4X's own look, 20 Oct: a red ring with a faint fill, where it was a solid red disc)
                red.fillColor = UIColor(red: 0.85, green: 0.15, blue: 0.15, alpha: 0.18); red.strokeColor = UIColor(red: 0.92, green: 0.2, blue: 0.2, alpha: 0.95); red.lineWidth = 0.9
                red.position = flag.position; red.zPosition = m.hd ? -0.3 : flag.zPosition - 0.01   // behind the medallion
                sprite.addChild(red)
            }
        }
        if let air = m.air {
            if let tex = Art.shared.texture("Aircraft", folder: "OtherIcons") {   // our OtherIcons/Aircraft art, then the count
                let i = SKSpriteNode(texture: tex); i.size = CGSize(width: 4.5, height: 4.5); i.position = CGPoint(x: -13, y: 21.8); sprite.addChild(i)
                let a = SKLabelNode(text: "\(air)"); a.fontSize = 5; a.fontColor = .white; a.horizontalAlignmentMode = .left; a.position = CGPoint(x: -10.5, y: 20); sprite.addChild(a)
            } else {
                let a = SKLabelNode(text: "✈\(air)"); a.fontSize = 5; a.fontColor = .white; a.position = CGPoint(x: -11, y: 20); sprite.addChild(a)
            }
        }
        if m.selected {
            // Unciv UnitIconGroup.selectUnit: the flag's selection glow (1, 1, 0.9) behind the flag - 0.8 alpha, or
            // with continuous rendering fading to 0 over 1s and back over 1s, forever. The unit itself stays still.
            let glow: SKNode
            if m.p25 && !m.flagOnly {
                // 2.5D (4 Dec): a soft warm light on the ground round the feet, where it was a flat white disc
                let g = SKSpriteNode(texture: OverlayArt.softLight)
                g.size = CGSize(width: 17, height: 8.5); g.color = UIColor(red: 1, green: 0.95, blue: 0.75, alpha: 1); g.colorBlendFactor = 1
                g.blendMode = .add
                glow = g
            } else {
                let g = SKShapeNode(circleOfRadius: m.flagOnly ? 10 : m.lowPoly ? 5.5 : m.hd ? 11.5 : 5)
                g.fillColor = UIColor(red: 1, green: 1, blue: 0.9, alpha: 1); g.strokeColor = .clear
                glow = g
            }
            glow.position = flag.position; glow.zPosition = m.hd ? -0.3 : flag.zPosition - 0.01   // behind the medallion
            sprite.addChild(glow)
            if m.glowing {
                glow.alpha = 1
                glow.run(.repeatForever(.sequence([.fadeAlpha(to: 0, duration: 1), .fadeAlpha(to: 1, duration: 1)])))
            } else { glow.alpha = 0.8 }
        }
        // a unit whose art is still walking (Unciv animateMovement) is not drawn at its destination
        if m.walking {
            sprite.texture = nil; sprite.color = .clear; sprite.colorBlendFactor = 1
            sprite.childNode(withName: "shadow")?.isHidden = true
            sprite.children.filter { $0.name == "mask" }.forEach { $0.isHidden = true }
        }
        if m.p25 && !m.walking && !m.flagOnly {
            // a flat ring in the nation's colour on the ground under the unit, over a soft dark disc: the unit stands out
            // from the buildings and crops of its tile, and whose it is reads at a glance
            // (4 Dec: a soft painted-style contact shadow and a thin ring, where it was a dark disc with a thick ring)
            let ringW: CGFloat = 8.5
            // (4 Dec) with the painted figure's own size (it was set for the old 0.95), so a smaller unit has a smaller ring
            let k: CGFloat = m.lowPoly ? m.scale / 0.95 : 1 / max(0.01, m.scale)
            let shade = SKSpriteNode(texture: OverlayArt.softShadow)
            shade.size = CGSize(width: ringW * 1.25 * k, height: ringW * 0.55 * k)
            shade.position = CGPoint(x: 0.6 * k, y: 1.7 * k); shade.zPosition = -0.45
            shade.name = "groundshadow"
            sprite.addChild(shade)
            let ring = SKShapeNode(ellipseOf: CGSize(width: ringW * k, height: ringW * 0.5 * k))
            ring.fillColor = .clear
            ring.strokeColor = UIColor(rgb: m.outer).withAlphaComponent(0.85); ring.lineWidth = 0.6 * k
            ring.position = CGPoint(x: 0, y: 1.9 * k); ring.zPosition = -0.4
            ring.name = "groundring"
            ring.alpha = m.flagAlpha   // out of movement: the ring half faded, the figure solid
            sprite.addChild(ring)
        }
        if !m.lowPoly && m.scale != 1 { sprite.setScale(m.scale) }   // 2.5D: the sharp art, flag and bars drawn smaller
        return sprite
    }

    func refreshUnits() {
        let umT = UIMeasure.start(); defer { UIMeasure.stop("scene.refreshUnits", umT) }
        requestRendering()
        guard let ctrl = controller else { return }
        let state = ctrl.state
        // Unciv WorldMapTileUpdater.updateTiles: `when { selectedSpy != null -> ..; selectedCity != null -> ..; selectedUnit != null -> .. }`
        let dim = isMapEditor ? 0 : ctrl.selectedSpy != nil ? 2 : ctrl.selectedCity == nil && ctrl.selectedUnit?.def.isMilitaryUnit == true ? 1 : 0
        if dim != selectionDim { selectionDim = dim; applySelectionDim() }
        overlayLayer.removeAllChildren()
        for n in fxLayer.children where n.name == "attackMark" { n.removeFromParent() }   // the attack marks stand in fxLayer
        // Unciv TileGroup.update(viewingCiv): the civ of getGameViewConsideringForOfWar() (the selected civ's, or with Fog of
        // War off the spectator's own); CityTable's own checks read GUI.getSelectedPlayer() - worldScreen.selectedCiv
        let viewerId = ctrl.viewCivId
        let viewer = state.civ(viewerId) ?? state.player
        let selectedId = ctrl.selectedCivId
        let visible = state.visibleTiles(for: viewerId)
        let explored = viewer.explored
        let wrap: CGFloat? = wraps ? mapWidthPx : nil
        let shown = state.visibleUnits(for: viewerId)
        // Unciv CityButton's AirUnitTable: the air units we see in a city we see
        var airInCity: [HexCoord: Int] = [:]
        var unitsAt: [HexCoord: [Unit]] = [:]
        for u in shown { if u.def.isAir { airInCity[u.coord, default: 0] += 1 }; unitsAt[u.coord, default: []].append(u) }

        // Cities: banner with name, population and health bar
        var newBannersDown: Set<Int> = []
        defer { bannersDown = newBannersDown }
        var buttons: [(id: Int, model: CityButtonModel)] = []
        for city in state.cities where explored.contains(city.coord) {
            guard let nation = state.civ(city.civId)?.nationDef else { continue }
            let atWarWithUs = city.civId != selectedId && state.areAtWar(selectedId, city.civId)
            var civIcon: SKTexture? = nil, civIconTinted = false
            if city.civId != viewerId, let owner = state.civ(city.civId) {
                let isMajor = !owner.isCityState
                civIconTinted = !isMajor && !(owner.cityStateType.map { Art.shared.isPainted($0, folder: "CityStateIcons") } ?? false)
                civIcon = isMajor ? Art.shared.texture(nation.name, folder: "NationIcons")
                    : owner.cityStateType.flatMap { Art.shared.texture($0, folder: "CityStateIcons") }
            }
            // Unciv CityTable: isShowDetailedInfo = DebugUtils.VISIBLE_MAP || city.belongsTo(selectedCiv) || viewingCiv.isSpectator().
            // Its growth and construction turns read the city's stored stats (City.foodForNextTurn is
            // `cityStats.currentCityStats.food`, CityConstructions.turnsToConstruction its production) - the ones the last
            // CityStats.update left; recomputing them here took 6 ms a city late in a game, and computeStats(for:) is that
            // update, which may stop a city working a blockaded tile (updateTileStats) - not something drawing the map does.
            var growth: BarModel? = nil, production: BarModel? = nil
            var constructionIcon: SKTexture? = nil, constructionPortrait = false
            if city.civId == selectedId || viewer.isSpectator || UserSettings.debugVisibleMap {
                let cs = state.currentCityStats(city.id)
                // Unciv CityTable.addCityGrowthBar: isGrowing and isStarving read City.foodForNextTurn (the stored food,
                // rounded), and CityPopulationManager.getNumTurnsToNewPopulation counts it against the city's live
                // foodStored and getFoodToNextPopulation; 100 turns or more read ∞
                let food = cs.foodForNextTurn
                let cost = max(1, state.growthCost(city))
                func pct(_ f: Double) -> CGFloat { CGFloat(min(1, max(0, f / cost))) }
                let stored = Double(Int(city.foodStored))
                var turns = "-"
                if food < 0 {   // isStarving: getNumTurnsToStarvation, `foodStored / -foodForNextTurn + 1` in Ints
                    let starve = Int(city.foodStored) / max(1, Int(-food)) + 1
                    turns = starve < 100 ? "\(starve)" : "∞"
                } else if food > 0 {
                    let grow = max(1, Int(((state.growthCost(city) - city.foodStored) / food).rounded(.up)))
                    turns = grow < 100 ? "\(grow)" : "∞"
                }
                growth = BarModel(fraction: pct(stored), next: food > 0 ? pct(Double(Int(food.rounded())) + stored) : nil, starving: food < 0, turns: turns)
                // addCityConstruction: Idle "-", another perpetual "∞" (0%), an empty queue "-" with no portrait
                if let p = city.currentProduction {
                    let t = state.turnsToComplete(city)
                    let pcost = Double(max(1, state.productionCost(p, for: city.civId, city: city)))
                    let done = Double(state.workDone(p, in: city))
                    production = BarModel(fraction: CGFloat(min(1, done / pcost)), next: CGFloat(min(1, max(0, (done + cs.total.production) / pcost))),
                                          starving: false, turns: t.map { $0 < 100 ? "\($0)" : "-" } ?? "-")
                    constructionIcon = Art.shared.texture(p.name, folder: p.isUnit ? "UnitIcons" : "BuildingIcons"); constructionPortrait = true
                } else {
                    let conv = city.convertProductionTo
                    production = BarModel(fraction: 0, next: 0, starving: false, turns: conv.isEmpty || conv == City.idleConstruction ? "-" : "∞")
                    // OtherIcons/Convert<name> is not in our art: the stat's own icon stands for it
                    if !conv.isEmpty, conv != City.idleConstruction { constructionIcon = Art.shared.texture(conv, folder: "StatIcons") }
                }
            }
            let maxHP = state.cityMaxHealth(city)   // Unciv CityButton: foreignCityView.getMaxHealth() = City.getMaxHealth(), walls and all
            // Unciv StatusTable, in its order: Blockade, else CityConnection (both the viewer's own city only), Resistance,
            // Puppet, Fire, WLTKD (own city only)
            var status: [TextureRef] = []
            func st(_ n: String, _ f: String) { status.append(TextureRef(texture: Art.shared.texture(n, folder: f))) }
            if city.civId == viewerId {
                if state.isCityBlockaded(city) { st("Blockade", "OtherIcons") }
                else if !city.isCapital, state.cityIsConnectedToCapital(city) { st("CityConnection", "StatIcons") }
            }
            if city.resistanceTurns > 0 { st("Resistance", "StatIcons") }
            if city.isPuppet { st("Puppet", "OtherIcons") }
            if city.razing { st("Fire", "OtherIcons") }
            if city.civId == viewerId, city.isCelebrating { st("WLTKD", "OtherIcons") }
            // CityTable.addCityText: ReligionIcons/<religion.getIconName()> - a pantheon's is "Pantheon"
            var religionIcon: TextureRef? = nil, religionIconTinted = true
            if let r = state.majorityReligion(of: city) {
                let founded = state.civs.contains { $0.religionName == r }
                religionIcon = TextureRef(texture: Art.shared.texture(founded ? r : "Pantheon", folder: "ReligionIcons"))
                religionIconTinted = !Art.shared.isPainted(founded ? r : "Pantheon", folder: "ReligionIcons")
            }
            // Unciv CityButton: the AirUnitTable only for a city we see, counting the air units we see
            let air = visible.contains(city.coord) ? airInCity[city.coord] ?? 0 : 0
            var influence: CGFloat? = nil, influenceLevel = 5
            if let owner = state.civ(city.civId), owner.isCityState, city.civId != viewerId, viewer.metCivs.contains(city.civId) {
                influence = CGFloat(min(60, max(-60, state.influence(of: viewerId, with: city.civId))))
                switch state.relationshipLevel(city.civId, viewerId) {
                case .unforgivable: influenceLevel = 0
                case .enemy: influenceLevel = 1
                case .afraid: influenceLevel = 2
                case .neutral, .friend: influenceLevel = 3
                case .ally: influenceLevel = 4
                default: influenceLevel = 5
                }
            }
            // Unciv CityButton.moveButtonDown / moveButtonUp: down once its own tap lowered it (GameController.loweredCityButtons,
            // which keeps it down while its city is selected or a selected unit stands on its tile), and every button drops
            // while a spy is being moved (WorldMapTileUpdater: `layerCityButton.moveDown()`).
            let wasDown = bannersDown.contains(city.id)
            let isDown = ctrl.loweredCityButtons.contains(city.id) || ctrl.foreignCityTapped == city.coord || ctrl.selectedSpyId != nil
            if isDown { newBannersDown.insert(city.id) }
            // CityButton.updateHiddenUnitMarkers, for a city we see: a civilian on the city's tile (button up); our
            // neighbours' units the button covers - up: military to the lower left / right; down: a civilian lower left,
            // military straight below, a civilian lower right
            var markers: [Int] = []
            if visible.contains(city.coord) {
                func onTile(_ c: HexCoord, civilian: Bool) -> Bool {
                    (unitsAt[c] ?? []).contains { !$0.def.isAir && ($0.isCivilian == civilian) }
                }
                func nb(_ d: Int) -> HexCoord? {
                    let dd = HexCoord.directions[d]
                    let c = state.map.normalize(HexCoord(city.coord.q + dd.q, city.coord.r + dd.r))
                    return state.map.contains(c) && visible.contains(c) ? c : nil
                }
                if !isDown && onTile(city.coord, civilian: true) { markers.append(1) }
                let sw = nb(HexCoord.dirSW), s = nb(HexCoord.dirS), se = nb(HexCoord.dirSE)
                if isDown {
                    if let c = sw, onTile(c, civilian: true) { markers.append(0) }
                    if let c = s, onTile(c, civilian: false) { markers.append(1) }
                    if let c = se, onTile(c, civilian: true) { markers.append(2) }
                } else {
                    if let c = sw, onTile(c, civilian: false) { markers.append(0) }
                    if let c = se, onTile(c, civilian: false) { markers.append(2) }
                }
            }
            var capital = 0
            if city.isCapital { capital = state.civ(city.civId)?.isCityState == true ? 2 : 1 }
            buttons.append((city.id, CityButtonModel(
                id: city.id, coord: city.coord, wrap: wrap,
                pop: city.population, name: L(city.name),   // Unciv CityTable: city.name.toLabel() - translated
                labelColor: nation.innerColor ?? [255, 255, 255], fill: nation.outerColor,
                frame: city.civId == selectedId ? 1 : atWarWithUs ? 2 : 0,
                capital: capital, religionIcon: religionIcon, religionIconTinted: religionIconTinted,
                civIcon: TextureRef(texture: civIcon), civIconTinted: civIconTinted,
                strength: "⚔\(Int(state.cityStrength(city).rounded()))",
                strengthFrame: city.civId == viewerId ? 1 : state.areAtWar(viewerId, city.civId) ? 2 : 0,
                growth: growth, production: production,
                constructionIcon: TextureRef(texture: constructionIcon), constructionPortrait: constructionPortrait,
                statusIcons: status, air: air,
                influence: influence, influenceLevel: influenceLevel,
                // Unciv 5.0.4 (747df99b1): `if (foreignCityView.getHealth() < foreignCityView.getMaxHealth())` - "as in Civ V, a
                // known city shows its damage whether or not it is in sight" (5.0.1: `isCityViewable &&`)
                health: city.health < maxHP ? CGFloat(city.health) / CGFloat(maxHP) : nil,
                hiddenMarkers: markers,
                wasDown: wasDown, isDown: isDown)))
        }
        cityButtons.sync(buttons, build: MapScene.makeCityButton)
        clampCityButtonSize()

        // Units
        var perTile: [HexCoord: Int] = [:]
        // the tiles where a civilian and a military unit stand together (Unciv's two slots of a tile)
        var kinds: [HexCoord: (civ: Int, mil: Int)] = [:]
        for u in shown where visible.contains(u.coord) && !u.def.isAir {
            var k = kinds[u.coord] ?? (0, 0)
            if u.isCivilian { k.civ += 1 } else { k.mil += 1 }
            kinds[u.coord] = k
        }
        var arts: [(id: Int, model: UnitArtModel)] = []
        // Unciv UnitIconGroup.getActionImage starts with `unitView.tryGetMapUnitView() ?: return null`, and
        // ForeignMapUnitView.tryGetMapUnitView is null when `unit.civ != viewer && !viewer.isSpectator()`: a foreign
        // unit's flag shows only its shape (fortify/guard, embark, civilian), never an action image.
        let actionsOf = { (unit: Unit) in unit.civId == state.playerId || state.player.isSpectator }
        // Unciv TileLayerUnitSprite / TileLayerUnitFlag fill only the tile's civilianUnit and militaryUnit slots: the
        // tile's airUnits get no art and no flag - a city shows them as its AirUnitTable count, a carrier as its own.
        // Unciv updateTilesForSelectedUnit for every selected unit: `layerUnitFlag.selectFlag(unitView)`
        let selectedIds = Set(ctrl.selectedUnits.map(\.id))
        for unit in shown where visible.contains(unit.coord) && !unit.def.isAir {
            let embarked = state.isEmbarked(unit)
            let artName = embarked ? (unit.def.isSettler ? "EmbarkedUnit-Settler" : unit.isCivilian ? "EmbarkedUnit-Civilian" : "EmbarkedUnit-Military") : unit.name
            guard let nation = state.civ(unit.civId)?.nationDef else { continue }
            // HDTiles: a medallion in the nation's colours with the unit's icon, instead of the 32 px figure
            let hdKey = "hd:unit:\(unit.name)|\(nation.outerColor.map(String.init).joined(separator: ","))|\((nation.innerColor ?? [255, 255, 255]).map(String.init).joined(separator: ","))|\(embarked ? 1 : 0)"
            // 2.5D: a mod's own unit image (a unit set, or a mod's file) as it is, else the low-poly figure where there is one
            let modUnit = Art.shared.activeUnitSet != Art.defaultSet || Art.shared.modHas(artName, in: "Units")
            // Unciv's "None" unit set: no art, the flag alone (with the unit's UnitIcons image)
            let flagOnly = Art.shared.activeUnitSet == nil
            // (4 Dec) an embarked unit has its painted boat too (Tiles25D Unit-EmbarkedUnit-<kind>), as Unciv's EmbarkedUnit art
            let p25Name = embarked ? artName : unit.name
            let lowPoly = !flagOnly && Art.shared.p25 && !modUnit && Art.shared.has25D("Unit-" + p25Name)
            let useHD = !flagOnly && Art.shared.hd && !(Art.shared.p25 && modUnit)
            let flagIcon = flagOnly ? Art.shared.texture(unit.name, folder: "UnitIcons") ?? Art.shared.texture("CivilianLandUnit", folder: "Units") : nil
            guard let tex = flagOnly ? flagIcon : lowPoly ? Art.shared.texture("p25:Unit-" + p25Name) : useHD ? Art.shared.texture(hdKey, folder: "Units") : Art.shared.unitTexture(artName) else { continue }
            let n = perTile[unit.coord, default: 0]; perTile[unit.coord] = n + 1
            tex.filteringMode = .linear
            var flagAlpha = CGFloat(UserSettings.unitIconOpacity)   // Unciv "Unit icon opacity"
            if unit.civId == viewerId && unit.movementLeft <= 0 { flagAlpha *= 0.5 }   // Unciv UnitIconGroup: a unit out of movement is half faded
            let fortified: Bool
            switch unit.order {
            case .fortify, .fortifyUntilHealed, .guardPost: fortified = true
            default: fortified = false
            }
            // Unciv UnitIconGroup.getActionImage: one action image per flag, the first of isSleeping,
            // canBuildCurrentImprovement (MapUnitView: the tile's improvementInProgress, if the unit canBuildImprovement it -
            // drawn as ImprovementIcons/<improvementInProgress>), isEscorting, isMoving, isExploring, isAutomated (ConnectRoad
            // sets automated = true, so a road-connecting worker shows Automate) and isSetUpForSiege.
            var badgeTex: SKTexture? = nil, badgeEmoji: String? = nil
            if actionsOf(unit) {
                let here = state.map[unit.coord]
                // drawn with our OtherIcons/Sleep and, for the rest, the symbols the unit action buttons use for the same
                // actions (UnitActionsTable) - the emoji only when no image could be made
                if unit.order == .sleep || unit.order == .sleepUntilHealed {                                             // UnitActionIcons/Sleep
                    badgeTex = Art.shared.texture("Sleep", folder: "OtherIcons") ?? Self.badgeSymbol("moon.zzz.fill"); badgeEmoji = "💤"
                }
                else if let t = here, let imp = t.improvementInProgress, state.unitCanBuildImprovement(unit, imp, t) {
                    badgeTex = Art.shared.texture(imp, folder: "ImprovementIcons") ?? Self.badgeSymbol("hammer.fill"); badgeEmoji = "🔨"   // ImprovementIcons/<imp>
                }
                else if unit.escorting, state.isEscorting(unit) { badgeTex = Self.badgeSymbol("link"); badgeEmoji = "🔗" }          // UnitActionIcons/Escort
                else if case .moveTo = unit.order { badgeTex = Self.badgeSymbol("arrow.right"); badgeEmoji = "➡️" }                   // UnitActionIcons/MoveTo
                else if unit.order == .explore { badgeTex = Self.badgeSymbol("binoculars.fill"); badgeEmoji = "🔭" }                  // UnitActionIcons/Explore
                else if unit.isAutomated { badgeTex = Self.badgeSymbol("gearshape.2.fill"); badgeEmoji = "⚙️" }                       // UnitActionIcons/Automate
                else if case .connectRoad = unit.order { badgeTex = Self.badgeSymbol("gearshape.2.fill"); badgeEmoji = "⚙️" }         // automated -> Automate
                else if unit.isSetUp { badgeTex = Self.badgeSymbol("scope"); badgeEmoji = "🎯" }                                     // UnitActionIcons/SetUp
            }
            // Unciv TileLayerUnitFlag.newUnitIcon: `!tile.isCityCenter() && tile.airUnits.any { unit.isTransportTypeOf(it) }`
            // puts the getAirUnitTable on that unit's flag, counting `tile.airUnits.size` - every air unit on the tile
            let airHere = state.units(at: unit.coord).filter { $0.def.isAir }
            let carried = state.city(at: unit.coord) == nil && airHere.contains(where: { state.isTransportTypeOf(unit, $0) }) ? airHere.count : nil
            let selected = selectedIds.contains(unit.id)
            var model = UnitArtModel(id: unit.id, coord: unit.coord, wrap: wrap, stack: n, texture: TextureRef(texture: tex),
                                     outer: nation.outerColor, inner: nation.innerColor ?? [255, 255, 255], flagAlpha: flagAlpha,
                                     hd: useHD, health: unit.health, fortified: fortified,
                                     badgeIcon: TextureRef(texture: badgeTex), badgeEmoji: badgeEmoji,
                                     enemy: unit.civId != viewerId && state.areAtWar(viewerId, unit.civId), air: carried,
                                     selected: selected, glowing: selected && UserSettings.continuousRendering, walking: false)
            model.flagOnly = flagOnly
            if let k = kinds[unit.coord], k.civ == 1, k.mil == 1 { model.side = unit.isCivilian ? 1 : -1 }
            if Art.shared.p25, let t = state.map[unit.coord] {
                model.p25 = true
                model.lift = Art.shared.elevation25D(t)
                if lowPoly {
                    model.lowPoly = true
                    model.outerMask = TextureRef(texture: Art.shared.texture("p25:Unit-\(p25Name)-outer"))
                    model.innerMask = TextureRef(texture: Art.shared.texture("p25:Unit-\(p25Name)-inner"))
                    model.scale = MapScene.unitScale25D(tex.size(), embarked: embarked)
                } else if useHD {
                    model.scale = 0.64   // the sharp figure at the low-poly one's size (20 Oct: from 0.46)
                }
            }
            // Unciv animateMovement: the unit's art sprites (not its flag, which is another layer) are lifted into a
            // group of their own and moved tile by tile along the path, 0.5s / path length per step (linear); the art
            // standing at the destination is hidden until they arrive, so the unit is not drawn twice.
            if let k = moveAnimations.firstIndex(where: { $0.unitId == unit.id }) {
                let anim = moveAnimations.remove(at: k)
                if !anim.path.isEmpty {
                    let ghost = MapScene.makeUnitSprite(model)
                    let dy = ghost.position.y - unit.coord.pixelCenter.y
                    let dx = ghost.position.x - unit.coord.pixelCenter.x
                    ghost.removeAllActions()
                    for child in ghost.children where child.name != "shadow" && child.name != "mask" && child.name != "groundring" && child.name != "groundshadow" { child.removeFromParent() }
                    ghost.position = CGPoint(x: anim.from.pixelCenter.x + dx, y: anim.from.pixelCenter.y + dy)
                    ghost.zPosition = 10   // fxLayer sits above the units
                    // 2.5D: a unit with painted walk frames (Tiles25D Unit-<name>~walk1...4, their masks with them) steps
                    // through them on the way, a little slower per tile so a stride shows
                    let walk = embarked ? nil : MapScene.walkFrames(unit.name)
                    // every painted 2.5D unit keeps the stride's rhythm on the way; one with walk frames steps through them too
                    if walk != nil || model.lowPoly {
                        let frameTime = 0.13, period = frameTime * 4
                        // the nation-colour masks, outer then inner (makeUnitSprite adds them in that order)
                        let masks = ghost.children.filter { $0.name == "mask" }.compactMap { $0 as? SKSpriteNode }
                        if let walk {
                            let cycle = SKAction.repeatForever(SKAction.animate(with: walk.art, timePerFrame: frameTime, resize: false, restore: true))
                            ghost.run(cycle)
                            ghost.childNode(withName: "shadow")?.run(cycle)
                            for (mask, frames) in zip(masks, [walk.outer, walk.inner]) {
                                // a mask without frames of its own would stand still over the stride: hidden on the way
                                if frames.isEmpty { mask.isHidden = true; continue }
                                mask.run(SKAction.repeatForever(SKAction.animate(with: frames, timePerFrame: frameTime, resize: false, restore: true)))
                            }
                        }
                        // the stride's rhythm: the figure rises a little at each step and leans from side to side, its shadow
                        // staying on the ground (a rider's horse moves at an easier, smaller beat)
                        let rider = ghost.size.width > ghost.size.height * 0.85
                        let lift: CGFloat = rider ? 0.5 : 0.9, lean: CGFloat = rider ? 0.02 : 0.045, h = max(1, ghost.size.height)
                        ghost.run(SKAction.repeatForever(SKAction.customAction(withDuration: period) { node, elapsed in
                            let ph = Double(elapsed) / period
                            let up = lift * CGFloat(abs(sin(.pi * 2 * ph)))
                            (node as? SKSpriteNode)?.anchorPoint = CGPoint(x: 0.5, y: -up / h)
                            for mask in masks { mask.anchorPoint = CGPoint(x: 0.5, y: -up / h) }
                            node.zRotation = lean * CGFloat(sin(.pi * 2 * ph))
                        }))
                    }
                    let step = walk == nil && !model.lowPoly ? 0.5 / Double(anim.path.count) : max(0.5 / Double(anim.path.count), 0.6)
                    var steps: [SKAction]
                    if model.p25 {
                        // Unciv 4X's own walk (20 Oct): one smooth glide along the whole path - easing out of the start and
                        // into the end, where Unciv steps linearly tile by tile - a little dust at each tile left behind and
                        // a thin gold ring spreading where the unit arrives
                        let path = CGMutablePath()
                        path.move(to: ghost.position)
                        for c in anim.path { path.addLine(to: CGPoint(x: c.pixelCenter.x + dx, y: c.pixelCenter.y + dy)) }
                        let total = step * Double(anim.path.count)
                        let glide = SKAction.follow(path, asOffset: false, orientToPath: false, duration: total)
                        glide.timingFunction = MapScene.sine
                        steps = [glide]
                        for (i, c) in ([anim.from] + anim.path.dropLast()).enumerated() {
                            let dust = MapScene.dustPuff()
                            dust.position = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y + dy + 1.5)
                            dust.zPosition = 9
                            dust.alpha = 0
                            dust.run(.sequence([.wait(forDuration: total * Double(i) / Double(anim.path.count) + 0.08), dust.userData?["play"] as? SKAction ?? .wait(forDuration: 0), .removeFromParent()]))
                            addWrapped(dust, to: fxLayer)
                        }
                        if let last = anim.path.last {
                            let ring = MapScene.arrivalRing()
                            ring.position = CGPoint(x: last.pixelCenter.x, y: last.pixelCenter.y + dy + 1.9)
                            ring.zPosition = 9; ring.alpha = 0
                            ring.run(.sequence([.wait(forDuration: total * 0.85), ring.userData?["play"] as? SKAction ?? .wait(forDuration: 0), .removeFromParent()]))
                            addWrapped(ring, to: fxLayer)
                        }
                    } else {
                        steps = anim.path.map { c in
                            SKAction.move(to: CGPoint(x: c.pixelCenter.x + dx, y: c.pixelCenter.y + dy), duration: step)
                        }
                    }
                    // The walking art lives on fxLayer, which a refresh does not clear - a second refresh right after the
                    // move (the next unit being selected) used to wipe it and the unit simply jumped
                    let id = unit.id
                    walkingUnits.insert(id)
                    steps.append(SKAction.run { [weak self] in self?.walkingUnits.remove(id); self?.refreshUnits() })
                    steps.append(SKAction.removeFromParent())
                    ghost.run(SKAction.sequence(steps))
                    fxLayer.addChild(ghost)
                }
            }
            model.walking = walkingUnits.contains(unit.id)
            arts.append((unit.id, model))
        }
        unitArt.sync(arts, build: MapScene.makeUnitArt)

        // Unciv BattleTableHelpers.battleAnimation: the attacker's art (a city's centre icon, an air unit nothing) is
        // pushed moveActorsDisplacement = 10 world units towards the defender over 0.3s (sine) and back; at the turn
        // a red "-N" appears at the right edge of each tile that lost health, and whoever took damage is tinted
        // red over 0.2s and back while the attacker returns.
        if let b = battleAnimation {
            battleAnimation = nil
            playBattleAnimation(b)
            // the next refresh draws the units it moved and tinted again, as the full redraw did: whatever it caught
            // still under way ends there, and nothing of the lunge or the red is left on them
            unitArt.redraw.insert(b.attackerId)
            if let d = b.defenderId { unitArt.redraw.insert(d) }
        }
        // Unciv BattleTable: ImageGetter.getCircle() (white), 10 world units wide with its origin at the centre, placed
        // at the target tile group's corner; fadeOut(0), then fadeIn 1s pow2In with scaleTo 200 1s linear, delay
        // 1s, fadeOut 1s pow2Out, removed.
        if let t = nukeAnimation {
            nukeAnimation = nil
            let r = 5 * MapScene.uncivWorldUnit
            let circle = SKShapeNode(circleOfRadius: r)
            circle.fillColor = .white; circle.strokeColor = .clear; circle.zPosition = 4000
            circle.position = CGPoint(x: t.pixelCenter.x + (-25 + 5) * MapScene.uncivWorldUnit, y: t.pixelCenter.y + (-25 + 5) * MapScene.uncivWorldUnit)
            circle.alpha = 0
            let fadeIn = SKAction.fadeAlpha(to: 1, duration: 1); fadeIn.timingFunction = { t in t * t }                       // pow2In
            let fadeOut = SKAction.fadeAlpha(to: 0, duration: 1); fadeOut.timingFunction = { t in 1 - (1 - t) * (1 - t) }   // pow2Out
            circle.run(.sequence([.group([fadeIn, .scale(to: 200, duration: 1)]), .wait(forDuration: 1), fadeOut, .removeFromParent()]))
            addWrapped(circle, to: fxLayer)
        }
        // Unciv addTileOverlays: the units offered as icons on the tapped tile, known before its button is placed
        overlayRow = ctrl.unitIconsTile.map { t in (t, ctrl.unitIconUnits(at: t)) }
        overlayButtonTiles = []
        // Unciv WorldMapHolder.selectedTile: tapping a tile selects it, and the selection is drawn - without it
        // a tap on empty ground only fills the panel on the right and the map says nothing about where you tapped.
        // updateTiles ends in `tileGroups[selectedTile]?.layerOverlay?.showHighlight(Color.WHITE)` whether or not the tile
        // is explored: showHighlight's determineVisibility makes the overlay layer visible again even where TileGroup.update
        // had hidden every layer (TileLayerOverlay.kt:41-46, :122-124; TileLayer.kt:28-33), so an unknown tile shows it too.
        if let t = ctrl.infoTile, !isMapEditor {
            // (Unciv 4X's own look, 20 Oct: a thin gold edge, where Unciv draws its white highlight at 0.3)
            addWrapped(highlightOverlay(at: t, color: NaturalGround.isOn ? UIColor(red: 1, green: 0.85, blue: 0.42, alpha: 1) : UIColor(Theme.gold), alpha: 0.75), to: overlayLayer)
        }
        // Unciv MapEditorScreen.highlightTile: TileLayerOverlay.showHighlight(color), alpha 0.3, for each highlighted tile
        if isMapEditor {
            for h in ctrl.editorHighlight { addWrapped(highlightOverlay(at: h.coord, color: h.color, alpha: 0.3), to: overlayLayer) }
        }
        // Unciv WorldMapTileUpdater.updateTilesForSelectedSpy: every city the spy canMoveTo is highlighted CYAN at 0.7
        if let spy = ctrl.selectedSpy {
            for c in state.cities where state.spyCanMoveTo(spy, c, civId: state.playerId) { addWrapped(highlightOverlay(at: c.coord, color: .cyan, alpha: 0.7), to: overlayLayer) }
            // Unciv MoveSpyOverlayButtonData: a round button on the tapped tile - the movement icon over a city the spy may
            // move to, a red cross anywhere else - while the state may change
            if let t = ctrl.spyOverlayTile, ctrl.isMyTurn, !state.player.isSpectator {
                let button = SKNode(); button.position = t.pixelCenter; button.zPosition = 5
                let canMove = ctrl.spyOverlayCity(t) != nil
                button.addChild(canMove ? OverlayArt.medallionNode("Movement", folder: "StatIcons") : OverlayArt.medallionNode("Close", folder: "OtherIcons"))
                // Unciv 4.22.11 (29cf76a34): over a city it may move to, the spy icon at the button's top-left
                if canMove { MapScene.addCornerMedallion(button, "Spy_White", "OtherIcons") }
                addOverlayButton(button, over: t)
            }
        }
        // Unciv ConnectRoadOverlayButtonData: an actor of its own above the tapped tile, with the icon of the worker that raised
        // it - it stays when the tap selected another of our units there (unitActionOverlays outlive the selection change)
        if let ro = ctrl.roadOverlay, let worker = state.unit(ro.unitId), state.rs.improvements["Road"] != nil {
            addOverlayButton(overlayActionButton(at: ro.tile, "Road", "ImprovementIcons", unit: worker), over: ro.tile)
        }
        // Selection + reachable/attackable overlays
        if let sel = ctrl.selectedUnitId, let unit = state.unit(sel) {
            // Unciv updateTilesForSelectedUnit marks the selected unit by its flag (selectFlag) alone: its tile takes no
            // highlight of its own - only selectedTile's WHITE 0.3, drawn above when the tap or setCenterPosition put it there
            // Unciv WorldMapTileUpdater Z-0: swapping mode highlights the swappable tiles in PURPLE, road connecting mode the
            // valid road tiles in RED at 0.3 and the chosen path in ORANGE at 0.8 - and neither shows the other overlays.
            if ctrl.swapMode {
                let purple = UIColor(red: 0.63, green: 0.13, blue: 0.94, alpha: 1)
                for c in state.distanceToTiles(unit).keys where state.canUnitSwapTo(unit, c) {   // Unciv getUnitSwappableTiles: reachable this turn
                    addWrapped(highlightOverlay(at: c, color: purple, alpha: UserSettings.singleTapMove ? 0.7 : 0.3), to: overlayLayer)
                }
                if let t = ctrl.swapOverlayTile { addOverlayButton(overlayActionButton(at: t, "Swap", "UnitActionIcons", unit: unit), over: t) }
            } else if ctrl.connectRoadMode {
                if state.rs.improvements["Road"] != nil {   // Unciv: rulesetHasRoadImprovement
                    for c in state.map.tiles.map(\.coord) where state.isValidRoadPathTile(c, civId: unit.civId) { addWrapped(highlightOverlay(at: c, color: .red, alpha: 0.3), to: overlayLayer) }
                    // unitConnectRoadPaths[unitView]: the chosen path in ORANGE while that worker is selected and connecting
                    if let ro = ctrl.roadOverlay, ro.unitId == unit.id {
                        for c in ro.path { addWrapped(highlightOverlay(at: c, color: .orange, alpha: 0.8), to: overlayLayer) }
                    }
                }
            } else {
                // Unciv TileGroup.update hides every layer of an unexplored tile with no explored neighbour, but updateTiles
                // runs it before the unit's overlays (WorldMapTileUpdater.kt:21-22): showHighlight and overlayTerrain then add
                // their image and determineVisibility makes the layer visible again (TileLayerOverlay.kt:41-46, :122-124;
                // TileLayerMisc.kt:456-466, :493-499; TileLayer.kt:28-33). So the move highlight, the sky trail and the
                // destination mark are drawn deep in the dark too, like the Move here button.
                // Unciv WorldMapTileUpdater Z-1, air units (not preparing an air sweep): of getReachableTilesInCurrentTurn - the
                // tiles 1..getMaxMovementForAirUnits (range * 2) away, its own tile only when it cannotMove - those in a nuke's
                // blast radius round the selected tile overlayTerrain(FIREBRICK, 0.6), those within range overlayTerrain(RED),
                // the explored rest overlayTerrain(WHITE where it canMoveTo, else BLUE) - brighten(0.3) at 0.4 leaves them
                // pure; Z-2: an air unit that cannotMove shows its attack range as showHighlight(RED, 0.3)
                if unit.def.isAir && !ctrl.sweepMode {
                    let range = state.airRange(unit)
                    if state.unitCannotMove(unit) {
                        for raw in MapScene.hexRing(unit.coord, 1...max(1, range)) {
                            let c = state.map.normalize(raw); guard state.map.contains(c) else { continue }
                            addWrapped(highlightOverlay(at: c, color: .red, alpha: 0.3), to: overlayLayer)
                        }
                    } else {
                        let isNuke = state.unitHasUnique(unit, "Nuclear weapon of Strength []")
                        let blast = isNuke && ctrl.infoTile != nil && ctrl.infoTile != unit.coord ? state.nukeBlastRadius(unit) : -1
                        let firebrick = UIColor(red: 0xb2 / 255.0, green: 0x22 / 255.0, blue: 0x22 / 255.0, alpha: 1)
                        for raw in MapScene.hexRing(unit.coord, 1...(range * 2)) {
                            let c = state.map.normalize(raw); guard state.map.contains(c) else { continue }
                            let d = raw.distance(to: unit.coord)
                            if blast >= 0, let t = ctrl.infoTile, c.distance(to: t) <= blast {
                                addWrapped(hexOverlay(at: c, color: firebrick, alpha: 0.6), to: overlayLayer)
                            } else if d <= range {
                                addWrapped(hexOverlay(at: c, color: .red, alpha: 0.4), to: overlayLayer)
                            } else if explored.contains(c) && !(ctrl.reachable.contains(c) && !UserSettings.useCirclesToIndicateMovableTiles) {
                                addWrapped(hexOverlay(at: c, color: ctrl.reachable.contains(c) ? .white : .blue, alpha: 0.4), to: overlayLayer)
                            }
                        }
                    }
                }
                // Unciv WorldMapTileUpdater Z-1: moveTileOverlayColor is BLUE while the unit prepares a paradrop, WHITE otherwise.
                let moveColor: UIColor = ctrl.paradropMode ? .blue : .white
                if UserSettings.useCirclesToIndicateMovableTiles {
                    // Unciv "Use circles to indicate movable tiles": layerOverlay.showHighlight(moveTileOverlayColor, 0.7 with
                    // single-tap move, 0.3 otherwise) - the tile's Highlight image at hexagon size, the one the selected unit stands on
                    if let hl = Art.shared.texture("Highlight") {
                        for c in ctrl.reachable {
                            let n = SKSpriteNode(texture: hl); n.size = MapScene.hexImageSize(hl); n.anchorPoint = CGPoint(x: 0.5, y: 0)
                            n.position = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y - HexCoord.imageHeight / 2)
                            n.color = moveColor; n.colorBlendFactor = 1; n.alpha = UserSettings.singleTapMove ? 0.7 : 0.3
                            addWrapped(n, to: overlayLayer)
                        }
                    }
                } else if NaturalGround.isOn {
                    // the tiles it can reach as one lit field with a dashed rim, not a mark on each
                    addReach(ctrl.reachable, from: unit.coord, color: moveColor, state)
                } else {
                    // Unciv layerMisc.overlayTerrain(moveTileOverlayColor, 0.4f) washes the painted tile out; Unciv 4X's own
                    // look (20 Oct): a faint tint and a small soft dot at the tile's centre
                    for c in ctrl.reachable {
                        addWrapped(hexOverlay(at: c, color: moveColor, alpha: 0.07), to: overlayLayer)
                        let lift = state.map[c].map { Art.shared.elevation25D($0) } ?? 0
                        let dot = SKShapeNode(circleOfRadius: 1.0)   // on the ground: the camera's squeeze lays it flat
                        dot.fillColor = moveColor.withAlphaComponent(0.7); dot.strokeColor = UIColor.black.withAlphaComponent(0.25); dot.lineWidth = 0.3
                        dot.position = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y + lift); dot.zPosition = 3
                        addWrapped(dot, to: overlayLayer)
                    }
                }
                // Unciv WorldMapTileUpdater Z-3: unitMovementPaths, the tiles of the planned route, in Color.SKY at 0.8 - only the
                // selected unit's (WorldMapTileUpdater.kt:38-41, 163-167): a route planned by another unit is not drawn
                if let pm = ctrl.pendingMove, pm.unitId == unit.id {
                    let sky = UIColor(red: 135/255, green: 206/255, blue: 235/255, alpha: 1)
                    for c in pm.path + ctrl.pendingMoveOthers.flatMap(\.path) where !(NaturalGround.isOn && c == ctrl.infoTile) {   // (the chosen tile keeps its gold)
                        addWrapped(highlightOverlay(at: c, color: sky, alpha: 0.8), to: overlayLayer) }
                }
                // Unciv WorldMapTileUpdater: suggested city locations for units that can found cities (best three explored sites).
                // `unitView.hasUnique(UniqueType.FoundCity)`: the unit's own uniques, promotions and conditionals included
                // (not "Founds a new puppet city")
                if UserSettings.showSettlersSuggestedCityLocations && state.unitHasUnique(unit, "Founds a new city") {
                    let best = state.bestTilesToFoundCity(unit, distanceToSearch: 5, minimumValue: 50).tileRankMap
                    for (c, _) in best.filter({ explored.contains($0.key) }).sorted(by: { $0.value > $1.value }).prefix(3) {
                        // Unciv TileLayerOverlay.getGoodCityLocationIndicator: the bare OtherIcons/Cities image at a quarter of
                        // the hexagon's size (setHexagonSize(0.25f)) - no ring or tint round it
                        if let tex = Art.shared.texture("Cities", folder: "OtherIcons") {
                            let n = SKSpriteNode(texture: tex)
                            let full = MapScene.hexImageSize(tex)
                            n.size = CGSize(width: full.width * 0.25, height: full.height * 0.25)
                            n.position = c.pixelCenter; n.zPosition = 4
                            addWrapped(n, to: overlayLayer)
                        }
                    }
                }
                // Unciv MoveHereOverlayButtonData: a round button with the movement icon and the turn count on the target tile.
                if let pm = ctrl.pendingMove { addMoveHereButton(pm, ctrl) }
                // Unciv MoveHereOverlayButtonData with isParadrop (the paratrooper's own button)
                if let po = ctrl.paradropOverlay { addParadropButton(po, ctrl) }
                // Unciv WorldMapTileUpdater Z-6: the target tint is rgb(237,41,57) at showHighlight's default alpha, and
                // every target carries a crosshair - half strength when the unit must move before it can shoot.
                let attackColor = UIColor(red: 237/255, green: 41/255, blue: 57/255, alpha: 1)
                for c in ctrl.attackCrosshairs {
                    // Unciv 4X's own look (20 Oct): a thin red edge on the tile and a small sword in a dark disc over the
                    // target, where Unciv tints the tile and lays a large crosshair over it
                    addWrapped(highlightOverlay(at: c, color: attackColor, alpha: 0.4), to: overlayLayer)
                    let half = (ctrl.attackOrigins[c] ?? unit.coord) != unit.coord   // Unciv: tileToAttackFrom != the unit's tile
                    let lift = state.map[c].map { Art.shared.elevation25D($0) } ?? 0
                    // just over the target's head: a dark disc with a red target mark
                    let mark = SKNode(); mark.name = "attackMark"; mark.position = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y + lift + 11.5); mark.zPosition = 6
                    let disc = SKShapeNode(circleOfRadius: 2.8); disc.fillColor = UIColor(white: 0.08, alpha: 0.85); disc.strokeColor = attackColor; disc.lineWidth = 0.5
                    mark.addChild(disc)
                    if let img = UIImage(systemName: "scope", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .bold))?.withTintColor(attackColor, renderingMode: .alwaysOriginal) {
                        let i = SKSpriteNode(texture: SKTexture(image: img)); i.size = CGSize(width: 4, height: 4); mark.addChild(i)
                    }
                    mark.alpha = half ? 0.5 : 1
                    addWrapped(mark, to: fxLayer)   // stands up out of the tilted map, as the units do
                    // Unciv: `if (tileToAttack == selectedTile) tileGroups[tileToAttackFrom].showHighlight(Color.SKY, 0.7f)`
                    if c == ctrl.battleTarget, let from = ctrl.attackOrigins[c] {
                        addWrapped(highlightOverlay(at: from, color: UIColor(red: 0x87/255, green: 0xce/255, blue: 0xeb/255, alpha: 1), alpha: 0.7), to: overlayLayer)
                    }
                }
                // Unciv WorldMapTileUpdater Z-4: a worker already building a road connection shows the tiles of the route it
                // has not reached yet, in orange - not a destination marker.
                if case .connectRoad = unit.order, let here = unit.roadConnectionPath.firstIndex(of: unit.coord) {
                    let orange = UIColor(red: 1, green: 0.65, blue: 0, alpha: 1)
                    for c in unit.roadConnectionPath[(here + 1)...] {
                        addWrapped(highlightOverlay(at: c, color: orange, alpha: UserSettings.singleTapMove ? 0.7 : 0.3), to: overlayLayer)
                    }
                }
                // Unciv WorldMapTileUpdater Z-5: a unit under a multi-turn move order marks where it is headed, WHITE at 0.7.
                for m in ctrl.selectedUnits { if case .moveTo(let t) = m.order { addWrapped(highlightOverlay(at: t, color: .white, alpha: 0.7), to: overlayLayer) } }
            }
        }
        // Unciv WorldMapTileUpdater.updateBombardableTilesForSelectedCity: a selected city that can bombard marks each
        // bombardable tile with rgb(237,41,57) at showHighlight's 0.3 and a crosshair - nothing else of the city is drawn
        if ctrl.selectedUnitId == nil, let cityId = ctrl.selectedCityId, let city = state.city(cityId), city.civId == state.playerId || state.player.isSpectator, state.canBombard(city) {
            let attackColor = UIColor(red: 237/255, green: 41/255, blue: 57/255, alpha: 1)
            for c in state.bombardableTiles(city) {
                addWrapped(highlightOverlay(at: c, color: attackColor, alpha: 0.3), to: overlayLayer)
                if let tex = Art.shared.texture("Crosshair", folder: "Tiles") {
                    let x = SKSpriteNode(texture: tex); x.size = MapScene.hexImageSize(tex); x.position = c.pixelCenter; x.zPosition = 2
                    addWrapped(x, to: overlayLayer)
                }
            }
        }
        // Unciv WorldMapTileUpdater.updateTiles: a selected city keeps the unit action overlays of the tap that selected it -
        // the Move here (or Paradrop) button of the unit selected before (updateTilesForSelectedUnit, and so its sky path,
        // is not run)
        if ctrl.selectedUnitId == nil, ctrl.selectedCityId != nil {
            if let pm = ctrl.pendingMove { addMoveHereButton(pm, ctrl) }
            if let po = ctrl.paradropOverlay { addParadropButton(po, ctrl) }
        }
        addUnitIcons(state)
        // Unciv WorldMapHolder.updateMovementOverlay: arrows along each visible unit's remembered path (only the selected unit's when one is selected).
        if UserSettings.showUnitMovements {
            let visibleNow = visible   // Unciv updateMovementOverlay(getGameViewConsideringForOfWar(), ...)
            for u in state.units where !u.movementMemories.isEmpty && (ctrl.selectedUnitId == nil || ctrl.selectedUnitId == u.id) {
                // Unciv MapVisualization.isMovementVisible: every remembered position AND the current tile must be
                // visible, and the unit itself must be visible to us - an OR leaked the path a unit took through fog,
                // and an undetected submarine drew its arrow.
                guard u.civId == viewerId || (visibleNow.contains(u.coord)
                    && u.movementMemories.allSatisfy { visibleNow.contains($0.coord) }
                    && !(u.def.isInvisible && !state.canSeeInvisibleUnit(u, from: viewerId))) else { continue }
                var previous = u.movementMemories[0]
                for next in u.movementMemories.dropFirst() { addArrow(from: previous.coord, to: next.coord, type: next.type); previous = next }
                addArrow(from: previous.coord, to: u.coord, type: u.mostRecentMoveType)
            }
            // WorldMapHolder.updateMovementOverlay's targetVisibleUnits (selectedGameView.civView.getUnits(), with or without
            // a unit selected): each unit under a multi-turn move order (isMoving) gets a "UnitMoving" arrow to its destination
            for u in state.units(of: ctrl.selectedCivId) {
                if case .moveTo(let dest) = u.order { addArrow(from: u.coord, to: dest, type: "UnitMoving") }
            }
            // Unciv GameView.getVisibleAttacks: every civ's living units' attacks since their turn start (from where the
            // unit stands now), then each civ's own records - city bombardments, units since gone - each kept only when
            // MapVisualization.isAttackVisible: our own attack, or its source or target tile in our viewableTiles.
            func isAttackVisible(_ attacker: Int, _ source: HexCoord, _ target: HexCoord) -> Bool {
                attacker == viewerId || visibleNow.contains(source) || visibleNow.contains(target)
            }
            var attacks: [(from: HexCoord, to: HexCoord)] = []
            for c in state.civs {
                for u in state.units(of: c.id) {
                    for t in u.attacksSinceTurnStart where isAttackVisible(c.id, u.coord, t) { attacks.append((u.coord, t)) }
                }
            }
            for c in state.civs {
                for m in c.attacksSinceTurnStart where isAttackVisible(c.id, m.source, m.target) { attacks.append((m.source, m.target)) }
            }
            // WorldMapHolder.updateMovementOverlay: with a unit selected, only the attacks from or onto ITS TILE
            let selectedAt = ctrl.selectedUnitId.flatMap { state.unit($0)?.coord }
            for (from, to) in attacks {
                if let s = selectedAt, s != from, s != to { continue }
                addArrow(from: from, to: to, type: "UnitHasAttacked")
            }
        }
    }

    /// Unciv MoveHereOverlayButtonData: a round button with the movement icon and the turn count on the target tile.
    private func addMoveHereButton(_ pm: (tile: HexCoord, turns: Int, unitId: Int, path: [HexCoord]), _ ctrl: GameController) {
        let button = SKNode(); button.position = pm.tile.pixelCenter; button.zPosition = 5
        // Unciv MoveHereOverlayButtonData: half transparent when no unit on it can move any further.
        let movers = [pm.unitId] + ctrl.pendingMoveOthers.map(\.unitId)
        if !movers.contains(where: { (ctrl.state.unit($0)?.movementLeft ?? 0) > 0 }) { button.alpha = 0.5 }
        // (Unciv 4X's own look: a medallion with the painted boot, the turns on a gold coin at its lower right, where
        // Unciv draws a white disc)
        button.addChild(OverlayArt.medallionNode("Movement", folder: "StatIcons"))
        let coin = SKShapeNode(circleOfRadius: 3.7); coin.position = CGPoint(x: 7, y: -5.6); coin.zPosition = 0.2
        coin.fillColor = UIColor(red: 0.96, green: 0.8, blue: 0.42, alpha: 1); coin.strokeColor = UIColor(red: 0.3, green: 0.2, blue: 0.07, alpha: 1); coin.lineWidth = 0.5
        let n = SKLabelNode(fontNamed: "AvenirNext-Bold"); n.text = "\(pm.turns)"; n.fontSize = pm.turns > 9 ? 4.4 : 5.6; n.fontColor = UIColor(red: 0.16, green: 0.1, blue: 0.03, alpha: 1)
        n.verticalAlignmentMode = .center; n.zPosition = 0.1; coin.addChild(n)
        button.addChild(coin)
        // Unciv MoveHereOverlayButtonData: the icon of the unit the button would move, so a badge
        // belonging to a unit other than the selected one can still be told apart.
        if movers.count > 1, let mover = ctrl.state.unit(pm.unitId), let nation = ctrl.state.civ(mover.civId)?.nationDef {
            // with several units: their number in the civ's inner colour on its outer colour
            let disc = SKShapeNode(circleOfRadius: 4.2)
            disc.fillColor = UIColor(rgb: nation.outerColor); disc.strokeColor = UIColor(Theme.gold); disc.lineWidth = 0.6
            disc.position = CGPoint(x: -6.8, y: 6); disc.zPosition = 0.2
            let n = SKLabelNode(fontNamed: "AvenirNext-Bold"); n.text = Translations.shared.numberTr(movers.count); n.fontSize = 5.6; n.verticalAlignmentMode = .center
            n.fontColor = UIColor(rgb: nation.innerColor ?? [255, 255, 255]); n.zPosition = 0.1
            disc.addChild(n); button.addChild(disc)
        } else if let mover = ctrl.state.unit(pm.unitId) { MapScene.addCornerMedallion(button, mover.name, "UnitIcons") }
        if NaturalGround.isOn {   // the tile it goes to is lit, with a small ring where the button's tip stands
            let gold = UIColor(red: 1, green: 0.83, blue: 0.36, alpha: 1)
            addWrapped(hexOverlay(at: pm.tile, color: gold, alpha: 0.3), to: overlayLayer)
            let spot = SKShapeNode(circleOfRadius: 2.6); spot.position = pm.tile.pixelCenter; spot.zPosition = 3
            spot.fillColor = UIColor(white: 0, alpha: 0.22); spot.strokeColor = gold; spot.lineWidth = 0.7
            addWrapped(spot, to: overlayLayer)
        }
        addOverlayButton(button, over: pm.tile)
    }

    /// The small medallion at a round button's upper left: whose button it is
    private static func addCornerMedallion(_ button: SKNode, _ name: String, _ folder: String) {
        guard Art.shared.rawImage(name, folder: folder) != nil else { return }
        let m = OverlayArt.medallionNode(name, folder: folder, pointer: false, scale: 0.52)
        m.position = CGPoint(x: -7, y: 6); m.zPosition = 0.2
        button.addChild(m)
    }

    /// The tiles a unit can reach on the natural ground: a light over them all and one dashed rim round them
    private func addReach(_ tiles: Set<HexCoord>, from: HexCoord, color: UIColor, _ state: GameState) {
        guard !tiles.isEmpty else { return }
        let inside = tiles.union([from]), fill = CGMutablePath(), rim = CGMutablePath()
        for c in inside {
            let p = c.pixelCenter
            if c != from { fill.addLines(between: HexCoord.corners.map { CGPoint(x: p.x + $0.x, y: p.y + $0.y) }); fill.closeSubpath() }
            for d in 0..<6 where !inside.contains(state.map.normalize(c.neighbor(d))) {
                let (a, b) = HexCoord.edgeCorners(d), k: CGFloat = 0.97
                for i in 0..<3 {   // three short dashes an edge, the same from corner to corner
                    for (e, t) in [(0, 0.2), (1, 0.8)] as [(Int, CGFloat)] {
                        let f = (CGFloat(i) + t) / 3, q = CGPoint(x: p.x + (a.x + (b.x - a.x) * f) * k, y: p.y + (a.y + (b.y - a.y) * f) * k)
                        if e == 0 { rim.move(to: q) } else { rim.addLine(to: q) }
                    }
                }
            }
        }
        let light = SKShapeNode(path: fill); light.fillColor = color; light.strokeColor = .clear; light.lineWidth = 0; light.alpha = 0.15
        addWrapped(light, to: overlayLayer)
        let dots = SKShapeNode(path: rim); dots.zPosition = 1; dots.fillColor = .clear; dots.lineCap = .round; dots.lineWidth = 0.7
        dots.strokeColor = color == .white ? UIColor(red: 1, green: 0.95, blue: 0.74, alpha: 0.95) : color
        addWrapped(dots, to: overlayLayer)
    }

    /// Unciv MoveHereOverlayButtonData with isParadrop: the round button carries the Paradrop action portrait instead of
    /// the movement icon and no turn-count circle, the icon of the unit it drops on top; half transparent (and inert) when
    /// that unit has no movement left.
    private func addParadropButton(_ po: (tile: HexCoord, unitId: Int), _ ctrl: GameController) {
        guard let mover = ctrl.state.unit(po.unitId) else { return }
        let t = po.tile
        let button = SKNode(); button.position = t.pixelCenter; button.zPosition = 5
        if mover.movementLeft <= 0 { button.alpha = 0.5 }
        // the Paradrop action's own symbol (UnitActionsTable), as the portrait, in the move button's look
        button.addChild(OverlayArt.medallionNode("Paradrop", folder: "UnitActionIcons"))
        MapScene.addCornerMedallion(button, mover.name, "UnitIcons")
        addOverlayButton(button, over: t)
    }

    /// Unciv WorldMapHolder.addOverlayOnTileGroup: the button table is never packed, so its size is 0 - `center(group)`
    /// puts its origin on the tile's centre, `y += height` adds nothing, and the cells lay out centred on that origin; the
    /// button then rises 48 above the tile's centre - with "Animate Unit movement button" those 48 slide in while it
    /// fades in (0.15 s, smooth). Measured on the Unciv jar: button centre = tile centre + 48. It is its own touch target (handleTap: pressOverlayButton - a tap on the tile beneath only rebuilds it). When the
    /// tile also offers unit icons (addTileOverlays) the button is the first cell of that row, which stays centred.
    private func addOverlayButton(_ button: SKNode, over t: HexCoord) {
        overlayButtonTiles.insert(t)
        let icons = overlayRow.map { $0.tile == t ? $0.units.count : 0 } ?? 0
        placeOverlay(button, over: t, dx: -CGFloat(icons) * 44 * MapScene.uncivWorldUnit, name: "overlaybtn|\(t.q)|\(t.r)",
                     low: NaturalGround.isOn && icons == 0 && controller.map { $0.state.city(at: t) == nil && $0.state.units(at: t).isEmpty } == true)
    }
    private func placeOverlay(_ button: SKNode, over t: HexCoord, dx: CGFloat, name: String, low: Bool = false) {
        button.name = name
        let u = MapScene.uncivWorldUnit
        button.setScale(0.74); button.zPosition = 2500   // over the units and the city names: nothing may cover what is to be tapped
        MapScene.upright(button)   // it stands up out of the tilted map: round, not flattened
        let touch = SKSpriteNode(color: .clear, size: CGSize(width: 29, height: 29)); touch.zPosition = -0.1   // what a finger hits, a little more than the disc
        button.addChild(touch)
        // on a free tile the button stands on the tile itself, its tip on the tile's middle: 48 up its disc lies on the tile
        // behind, which then reads as the one meant
        let rise = low ? 12 * button.yScale : 48 * u
        let finalY = t.pixelCenter.y + rise
        let targetAlpha = button.alpha
        var nodes = [button]
        if wraps { for k in [-1.0, 1.0] { if let dup = button.copy() as? SKNode { dup.position.x = t.pixelCenter.x + dx + k * mapWidthPx; nodes.append(dup) } } }
        for (i, node) in nodes.enumerated() {
            if i == 0 { node.position.x = t.pixelCenter.x + dx }
            if UserSettings.animateUnitMovementButton {
                node.position.y = finalY - rise; node.alpha = 0
                let move = SKAction.moveTo(y: finalY, duration: 0.15); move.timingMode = .easeInEaseOut
                let fade = SKAction.fadeAlpha(to: targetAlpha, duration: 0.15); fade.timingMode = .easeInEaseOut
                node.run(.group([move, fade]))
            } else { node.position.y = finalY }
            overlayLayer.addChild(node)
        }
    }

    /// Unciv WorldMapHolder.addTileOverlays: every unit of ours seen on the tapped tile (a city centre, or a tile with our
    /// air units) gets a round icon in the row after the tile's action button - a UnitIconGroup of 48 in a grey circle of
    /// 68 at half alpha, the whole at 0.66 when the unit has no movement left. A tap selects the unit ("uniticon|<id>").
    private func addUnitIcons(_ state: GameState) {
        guard let row = overlayRow, !row.units.isEmpty else { return }
        let u = MapScene.uncivWorldUnit
        let n = CGFloat(row.units.count)
        let hasButton = overlayButtonTiles.contains(row.tile)
        for (i, unit) in row.units.enumerated() {
            // cells of 60 + 2 * 10 (the button) and 68 + 2 * 10 (each icon), the row centred on the tile
            let dx = ((hasButton ? 124 : 44) + 88 * CGFloat(i) - (hasButton ? 40 : 0) - 44 * n) * u
            let node = SKNode(); node.zPosition = 5
            let nation = state.civ(unit.civId)?.nationDef
            node.addChild(OverlayArt.medallionNode(unit.name, folder: "UnitIcons", rim: nation.map { UIColor(rgb: $0.outerColor) }))
            if unit.movementLeft <= 0 { node.alpha = 0.66 }
            placeOverlay(node, over: row.tile, dx: dx, name: "uniticon|\(unit.id)")
        }
    }

    /// Unciv SwapWithOverlayButtonData / ConnectRoadOverlayButtonData: a round button with the action's icon and the
    /// unit's icon on its upper left
    private func overlayActionButton(at t: HexCoord, _ name: String, _ folder: String, unit: Unit) -> SKNode {
        let button = SKNode(); button.position = t.pixelCenter; button.zPosition = 5
        button.addChild(OverlayArt.medallionNode(name, folder: folder))
        MapScene.addCornerMedallion(button, unit.name, "UnitIcons")
        return button
    }

    /// Unciv world units per our map unit: adjacent tiles lie sqrt(3) * 0.8 * groupSize = 69.28 apart there and
    /// rowStep apart here.
    private static let uncivWorldUnit = HexCoord.rowStep / (1.7320508 * 0.8 * 50)
    /// Unciv stage units (the virtual canvas, 600 high on Small) per screen point.
    private static var uncivStageUnit: CGFloat {
        let size = Theme.ScreenSize(rawValue: UserSettings.screenSize) ?? .small
        return Theme.screenShortSide / (size.referenceHeight / 393 * 600)
    }

    private func playBattleAnimation(_ b: (attackerId: Int, attacker: HexCoord, defender: HexCoord, toAttacker: Int, toDefender: Int,
                                           defenderId: Int?, attackerIsAir: Bool, defenderIsAir: Bool, hideDefenderDamage: Bool)) {
        // getMapActorsForCombatant: a city's improvementIcon, a non-air unit's sprites
        func actors(unitId: Int?, at c: HexCoord, isAir: Bool) -> [SKSpriteNode] {
            if let id = unitId, id >= 0 {
                // `slot.spriteGroup.children`: with the "None" unit set a unit has no sprites - only its flag, which
                // neither lunges nor flashes red
                if isAir || Art.shared.activeUnitSet == nil { return [] }
                return unitLayer.children.compactMap { $0.name == "u\(id)" ? $0 as? SKSpriteNode : nil }
            }
            return ([tileNodes[c]] + (tileCopies[c] ?? [])).compactMap { $0?.childNode(withName: "cityicon") as? SKSpriteNode }
        }
        let attackerActors = actors(unitId: b.attackerId, at: b.attacker, isAir: b.attackerIsAir)
        let defenderActors = actors(unitId: b.defenderId ?? -1, at: b.defender, isAir: b.defenderIsAir)
        var flashing: [SKSpriteNode] = []
        if b.toDefender != 0 { flashing += defenderActors }
        if b.toAttacker != 0 { flashing += attackerActors }

        var v = CGVector(dx: b.defender.pixelCenter.x - b.attacker.pixelCenter.x, dy: b.defender.pixelCenter.y - b.attacker.pixelCenter.y)
        if wraps, abs(v.dx) > mapWidthPx / 2 { v.dx -= (v.dx > 0 ? 1 : -1) * mapWidthPx }
        let len = max(0.0001, hypot(v.dx, v.dy)), disp = 10 * MapScene.uncivWorldUnit
        let out = CGVector(dx: v.dx / len * disp, dy: v.dy / len * disp), back = CGVector(dx: -out.dx, dy: -out.dy)
        func move(_ d: CGVector) -> SKAction { let a = SKAction.move(by: d, duration: 0.3); a.timingFunction = MapScene.sine; return a }
        // Only the unit art moves; the flag and the other badges drawn as children stay where they are
        func moveArt(_ node: SKSpriteNode, _ d: CGVector) {
            node.run(move(d))
            for child in node.children where child.name != "shadow" && child.name != "mask" { child.run(move(CGVector(dx: -d.dx, dy: -d.dy))) }
        }
        keepRendering(for: 1.6)   // a city's icon (tile layer) lunges and flashes; the figures rise until 1.5 s
        let flashUp = SKAction.colorize(with: .red, colorBlendFactor: 1, duration: 0.2); flashUp.timingFunction = MapScene.sine
        let flashDown = SKAction.colorize(withColorBlendFactor: 0, duration: 0.2); flashDown.timingFunction = MapScene.sine

        if MapScene.battleEffects { shotEffect(from: b.attacker, to: b.defender) }
        run(.sequence([
            .run { attackerActors.forEach { moveArt($0, out) } },
            .wait(forDuration: 0.3),
            .run { [weak self] in
                guard let self else { return }
                self.damageLabel(b.toAttacker, at: b.attacker)
                if !b.hideDefenderDamage { self.damageLabel(b.toDefender, at: b.defender) }
                attackerActors.forEach { moveArt($0, back) }
                flashing.forEach { $0.color = .red; $0.run(.sequence([flashUp, flashDown])) }
                if MapScene.battleEffects { self.blastEffect(from: b.attacker, to: b.defender) }
            }
        ]))
    }

    /// Unciv createDamageLabel: a ShadowedLabel "-N", font 40 on the stage, centred on the right edge of the tile,
    /// rising 90 stage units over 1.2s while its alpha follows Interpolation.fade(1 - percent). It lives on the
    /// stage, so it keeps its size and place on screen whatever the map does.
    private func damageLabel(_ damage: Int, at c: HexCoord) {
        guard damage != 0 else { return }
        let unit = MapScene.uncivStageUnit
        let world = CGPoint(x: c.pixelCenter.x + 25 * MapScene.uncivWorldUnit, y: c.pixelCenter.y)
        let start = convert(world, to: cam)
        let group = SKNode(); group.zPosition = 5000
        func label(_ color: UIColor, _ offset: CGPoint) -> SKLabelNode {
            let l = SKLabelNode(text: "\(-damage)"); l.fontName = "Helvetica-Bold"; l.fontSize = 40 * unit
            l.fontColor = color; l.verticalAlignmentMode = .center; l.horizontalAlignmentMode = .center; l.position = offset
            return l
        }
        group.addChild(label(.black, CGPoint(x: 1, y: -1)))
        group.addChild(label(.red, .zero))
        group.position = start   // a child of the camera: its units are screen points whatever the zoom
        let rise = 90 * unit
        let anim = SKAction.customAction(withDuration: 1.2) { node, t in
            let p = CGFloat(t) / 1.2
            let x = 1 - p
            node.alpha = x * x * x * (x * (x * 6 - 15) + 10)   // Interpolation.fade
            node.position = CGPoint(x: start.x, y: start.y + p * rise)
        }
        group.run(.sequence([anim, .removeFromParent()]))
        cam.addChild(group)
    }

    /// Unciv TileLayerMisc.updateArrows: the tileset's Arrows/<type> image (Generic when missing), starting at the tile
    /// centre, stretched to the distance to the target (tileScale × distance) and 60 world units high around its axis.
    private func addArrow(from a: HexCoord, to b: HexCoord, type: String) {
        guard a != b, let tex = Art.shared.texture(type, folder: "Arrows") ?? Art.shared.texture("Generic", folder: "Arrows") else { return }
        tex.filteringMode = .linear
        let p0 = a.pixelCenter, p1 = b.pixelCenter
        let arrow = SKSpriteNode(texture: tex)
        arrow.anchorPoint = CGPoint(x: 0, y: 0.5)
        arrow.size = CGSize(width: hypot(p1.x - p0.x, p1.y - p0.y), height: 60 * MapScene.uncivWorldUnit)
        arrow.position = p0
        arrow.zRotation = atan2(p1.y - p0.y, p1.x - p0.x)
        arrow.zPosition = 2
        addWrapped(arrow, to: overlayLayer)
    }

    /// Unciv sizes every tile image to the hexagon width, keeping its aspect ratio.
    static func hexImageSize(_ tex: SKTexture) -> CGSize {
        let sz = tex.size()
        return CGSize(width: HexCoord.imageWidth, height: sz.height * HexCoord.imageWidth / sz.width)
    }

    /// A walking unit's dust at a tile it leaves: a few soft flat puffs that spread and fade (2.5D walk, 20 Oct).
    /// `userData["play"]` holds the puff's own action, run after the walk's delay.
    static func dustPuff() -> SKNode {
        let node = SKNode()
        for (x, y, r) in [(-2.5, 0.0, 1.6), (2.2, 0.4, 1.4), (0.0, -0.6, 1.9)] as [(CGFloat, CGFloat, CGFloat)] {
            let p = SKShapeNode(ellipseOf: CGSize(width: r * 2, height: r))
            p.fillColor = UIColor(red: 0.86, green: 0.78, blue: 0.62, alpha: 0.55); p.strokeColor = .clear
            p.position = CGPoint(x: x, y: y)
            node.addChild(p)
        }
        let spread = SKAction.scale(to: 2.2, duration: 0.5); spread.timingFunction = swingOut
        node.userData = ["play": SKAction.sequence([.fadeAlpha(to: 1, duration: 0.06),
                                                    .group([spread, .moveBy(x: 0, y: 1.5, duration: 0.5), .sequence([.wait(forDuration: 0.15), .fadeOut(withDuration: 0.35)])])])]
        return node
    }

    /// The thin gold ring that spreads on the ground where a walking unit arrives (2.5D walk, 20 Oct)
    static func arrivalRing() -> SKNode {
        let ring = SKShapeNode(ellipseOf: CGSize(width: 9, height: 4.5))
        ring.fillColor = .clear; ring.strokeColor = UIColor(Theme.gold); ring.lineWidth = 0.8
        let spread = SKAction.scale(to: 1.8, duration: 0.45); spread.timingFunction = swingOut
        ring.userData = ["play": SKAction.sequence([.fadeAlpha(to: 0.9, duration: 0.05), .group([spread, .fadeOut(withDuration: 0.45)])])]
        return ring
    }

    /// Unciv ParticleEffectMapFireworks: a small emitter of coloured sparks bursting over a celebrating city. Unciv plays it
    /// on the city screen only (CityScreen.kt:150), not on the world map.
    static func fireworks() -> SKEmitterNode {
        let e = SKEmitterNode()
        let size = CGSize(width: 6, height: 6)   // a soft spark, readable over the painted map
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
        let img = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext()
        if let img { e.particleTexture = SKTexture(image: img) }
        e.particleBirthRate = 60; e.numParticlesToEmit = 0; e.particleLifetime = 1.2; e.particleLifetimeRange = 0.5
        e.particleSpeed = 34; e.particleSpeedRange = 18; e.emissionAngleRange = .pi * 2
        e.yAcceleration = -30; e.particleAlphaSpeed = -0.8; e.particleScale = 0.6; e.particleScaleRange = 0.3
        e.particleBlendMode = .add
        e.particleColorSequence = SKKeyframeSequence(keyframeValues: [UIColor.systemYellow, UIColor.systemRed, UIColor.systemBlue, UIColor.systemGreen], times: [0, 0.33, 0.66, 1])
        e.particleColorBlendFactor = 1
        return e
    }
    // MARK: map effects (5 Dec) - our own look, drawn over Unciv's battle animation and city drawings; they change
    // nothing in the rules or the timing (the lunge, the red flash and the damage figures run as before)

    /// The shot, blast, smoke, fire and sparkle effects drawn over the map
    static var battleEffects = true
    /// What `noteCityChanges` saw last: our cities' building counts, our era and the turn
    private var fxBuildings: [Int: (name: String, count: Int)] = [:]
    private var fxEra = "", fxTurn = -1
    /// A building finished in one of our cities (a new turn's, or one bought): golden sparkles over it; a city of ours
    /// we did not have before: fire when it was taken from someone (it changes hands once the player has chosen what
    /// to do with it), a burst when founded; a new era: a big burst over the capital. The first look at a game only
    /// remembers what is there.
    private func noteCityChanges(_ state: GameState, viewerId: Int) {
        guard MapScene.battleEffects, let civ = state.civ(viewerId) else { return }
        let mine = state.cities(of: viewerId)
        let fresh = fxTurn < 0 || state.turn < fxTurn || state.turn > fxTurn + 1
        if !fresh {
            for c in mine {
                if let old = fxBuildings[c.id] {
                    if old.name == c.name, c.buildings.count > old.count { builtEffect(at: c.coord) }
                } else if c.previousOwner >= 0 && c.previousOwner != viewerId {
                    burnEffect(at: c.coord)
                } else {
                    builtEffect(at: c.coord, big: true)
                }
            }
            if civ.eraName != fxEra, let cap = state.capital(of: viewerId) { builtEffect(at: cap.coord, big: true) }
        }
        fxBuildings = Dictionary(uniqueKeysWithValues: mine.map { ($0.id, (name: $0.name, count: $0.buildings.count)) })
        fxEra = civ.eraName; fxTurn = state.turn
    }
    private static var softDotTexture: SKTexture = {
        let size = CGSize(width: 16, height: 16)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let g = CGGradient(colorsSpace: cs, colors: [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
            ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 8, y: 8), startRadius: 0, endCenter: CGPoint(x: 8, y: 8), endRadius: 8, options: [])
        }
        return SKTexture(image: img)
    }()
    private static func emitter(count: Int, life: CGFloat, speed: CGFloat, scale: CGFloat, colors: [UIColor], add: Bool,
                                alpha: CGFloat = 1, rise: CGFloat = 0, spread: CGFloat = 0, grow: CGFloat = 0) -> SKEmitterNode {
        let e = SKEmitterNode(); e.particleTexture = softDotTexture
        e.particleBirthRate = CGFloat(count) * 12; e.numParticlesToEmit = count
        e.particleLifetime = life; e.particleLifetimeRange = life * 0.4
        e.particleSpeed = speed; e.particleSpeedRange = speed * 0.6; e.emissionAngleRange = .pi * 2
        e.particlePositionRange = CGVector(dx: spread, dy: spread * 0.5)
        e.yAcceleration = rise; e.particleAlpha = alpha; e.particleAlphaSpeed = -alpha / life
        e.particleScale = scale; e.particleScaleRange = scale * 0.4; e.particleScaleSpeed = grow
        e.particleBlendMode = add ? .add : .alpha; e.particleColorBlendFactor = 1
        e.particleColorSequence = SKKeyframeSequence(keyframeValues: colors, times: colors.indices.map { NSNumber(value: Double($0) / Double(max(1, colors.count - 1))) })
        return e
    }
    private func addFX(_ n: SKNode, at p: CGPoint, z: CGFloat = 3000, remove after: TimeInterval = 3) {
        n.position = p; n.zPosition = z; fxLayer.addChild(n)
        n.run(.sequence([.wait(forDuration: after), .removeFromParent()]))
        keepRendering(for: after); requestRendering()
    }
    private func glowFlash(at p: CGPoint, radius: CGFloat, color: UIColor) {
        let g = SKSpriteNode(texture: MapScene.softDotTexture); g.size = CGSize(width: radius * 2, height: radius * 2)
        g.color = color; g.colorBlendFactor = 1; g.blendMode = .add; g.setScale(0.4)
        g.run(.group([.scale(to: 1.3, duration: 0.35), .sequence([.wait(forDuration: 0.08), .fadeOut(withDuration: 0.3)])]))
        addFX(g, at: p, z: 3001, remove: 0.5)
    }
    /// A shot's fire at the attacker (ranged), a blast, sparks and a rising smoke where it lands
    func blastEffect(from a: HexCoord, to d: HexCoord) {
        let w = HexCoord.imageWidth, pd = CGPoint(x: d.pixelCenter.x, y: d.pixelCenter.y + w * 0.18)
        glowFlash(at: pd, radius: w * 0.42, color: UIColor(red: 1, green: 0.7, blue: 0.3, alpha: 1))
        addFX(MapScene.emitter(count: 70, life: 0.6, speed: w * 1.5, scale: 0.13,
                               colors: [UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1), UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1), UIColor(red: 0.6, green: 0.12, blue: 0.05, alpha: 1)],
                               add: true, rise: -w * 1.2, grow: -0.12), at: pd)
        addFX(MapScene.emitter(count: 22, life: 1.8, speed: w * 0.4, scale: 0.22,
                               colors: [UIColor(white: 0.3, alpha: 1), UIColor(white: 0.5, alpha: 1), UIColor(white: 0.7, alpha: 1)],
                               add: false, alpha: 0.45, rise: w * 0.6, spread: w * 0.15, grow: 0.22), at: pd, z: 2999, remove: 3.0)
    }
    /// A ranged shot leaving the attacker: the muzzle's fire and white smoke, then a cannonball flying an arc with a
    /// smoke trail, landing as the attack's 0.3 s lunge ends (where blastEffect goes off)
    func shotEffect(from a: HexCoord, to d: HexCoord) {
        guard a.distance(to: d) > 1 else { return }
        let w = HexCoord.imageWidth, pa = CGPoint(x: a.pixelCenter.x, y: a.pixelCenter.y + w * 0.18)
        let pd = CGPoint(x: d.pixelCenter.x, y: d.pixelCenter.y + w * 0.18)
        let dx = pd.x - pa.x, dy = pd.y - pa.y, len = max(1, hypot(dx, dy))
        let muzzle = CGPoint(x: pa.x + dx / len * w * 0.22, y: pa.y + dy / len * w * 0.22)
        glowFlash(at: muzzle, radius: w * 0.32, color: UIColor(red: 1, green: 0.8, blue: 0.4, alpha: 1))
        addFX(MapScene.emitter(count: 24, life: 0.35, speed: w * 0.9, scale: 0.1, colors: [UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1), UIColor(red: 1, green: 0.5, blue: 0.1, alpha: 1)],
                               add: true, grow: -0.1), at: muzzle, remove: 1)
        addFX(MapScene.emitter(count: 26, life: 1.6, speed: w * 0.35, scale: 0.2, colors: [UIColor(white: 0.96, alpha: 1), UIColor(white: 0.8, alpha: 1)],
                               add: false, alpha: 0.7, rise: w * 0.4, spread: w * 0.08, grow: 0.25), at: muzzle, z: 2999, remove: 2.5)
        let ball = SKShapeNode(circleOfRadius: w * 0.055); ball.fillColor = UIColor(white: 0.12, alpha: 1); ball.strokeColor = .clear
        let trail = MapScene.emitter(count: 0, life: 0.45, speed: 0, scale: 0.1, colors: [UIColor(white: 0.85, alpha: 1), UIColor(white: 0.6, alpha: 1)],
                                     add: false, alpha: 0.65, grow: 0.2)
        trail.particleBirthRate = 160; trail.numParticlesToEmit = 0; trail.targetNode = fxLayer; trail.zPosition = -1
        ball.addChild(trail)
        let flight: TimeInterval = 0.3, arc = max(w * 0.6, len * 0.35)
        ball.run(.customAction(withDuration: flight) { n, t in
            let k = CGFloat(t) / CGFloat(flight)
            n.position = CGPoint(x: muzzle.x + (pd.x - muzzle.x) * k, y: muzzle.y + (pd.y - muzzle.y) * k + sin(k * .pi) * arc)
        })
        ball.run(.sequence([.wait(forDuration: flight), .run { trail.particleBirthRate = 0; ball.fillColor = .clear }]))
        addFX(ball, at: muzzle, z: 3002, remove: flight + 0.6)
    }
    /// Smoke rising from a city under siege, for as long as the siege lasts
    func siegeSmokeEffect(at c: HexCoord, seconds: TimeInterval) {
        let w = HexCoord.imageWidth, p = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y + w * 0.25)
        let smoke = MapScene.emitter(count: 0, life: 2.6, speed: w * 0.2, scale: 0.22,
                                     colors: [UIColor(white: 0.3, alpha: 1), UIColor(white: 0.55, alpha: 1)], add: false, alpha: 0.38, rise: w * 0.6, spread: w * 0.35, grow: 0.2)
        smoke.particleBirthRate = 10; smoke.numParticlesToEmit = 0; smoke.emissionAngle = .pi / 2; smoke.emissionAngleRange = .pi / 4
        smoke.run(.sequence([.wait(forDuration: seconds), .run { smoke.particleBirthRate = 0 }]))
        addFX(smoke, at: p, z: 2998, remove: seconds + 3)
    }
    /// A conquered city burning: flames and a column of smoke for a few seconds
    func burnEffect(at c: HexCoord, seconds: TimeInterval = 5) {
        let w = HexCoord.imageWidth, p = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y + w * 0.2)
        let fire = MapScene.emitter(count: 0, life: 0.6, speed: w * 0.25, scale: 0.17,
                                    colors: [UIColor(red: 1, green: 0.9, blue: 0.5, alpha: 1), UIColor(red: 1, green: 0.45, blue: 0.05, alpha: 1), UIColor(red: 0.5, green: 0.08, blue: 0.02, alpha: 1)],
                                    add: true, rise: w * 1.2, spread: w * 0.4, grow: -0.12)
        fire.particleBirthRate = 110; fire.numParticlesToEmit = 0; fire.emissionAngle = .pi / 2; fire.emissionAngleRange = .pi / 3
        let smoke = MapScene.emitter(count: 0, life: 2.4, speed: w * 0.25, scale: 0.25,
                                     colors: [UIColor(white: 0.25, alpha: 1), UIColor(white: 0.5, alpha: 1)], add: false, alpha: 0.4, rise: w * 0.7, spread: w * 0.3, grow: 0.2)
        smoke.particleBirthRate = 16; smoke.numParticlesToEmit = 0; smoke.emissionAngle = .pi / 2; smoke.emissionAngleRange = .pi / 4
        for (n, z) in [(smoke, CGFloat(2999)), (fire, CGFloat(3000))] {
            n.run(.sequence([.wait(forDuration: seconds), .run { n.particleBirthRate = 0 }]))
            addFX(n, at: p, z: z, remove: seconds + 3)
        }
    }
    /// A building finished: golden sparkles rising round the city
    func builtEffect(at c: HexCoord, big: Bool = false) {
        let w = HexCoord.imageWidth, p = CGPoint(x: c.pixelCenter.x, y: c.pixelCenter.y + w * 0.2)
        glowFlash(at: p, radius: w * (big ? 0.9 : 0.5), color: UIColor(red: 1, green: 0.82, blue: 0.4, alpha: 1))
        let e = MapScene.emitter(count: big ? 80 : 36, life: 1.3, speed: w * (big ? 0.9 : 0.5), scale: big ? 0.14 : 0.11,
                                 colors: [UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1), UIColor(red: 1, green: 0.75, blue: 0.25, alpha: 1)],
                                 add: true, rise: w * 0.4, spread: w * 0.3, grow: -0.05)
        addFX(e, at: p, remove: 2.0)
    }

    /// Unciv TileLayerOverlay.showHighlight(color, alpha = 0.3): the tileset's Highlight image (an outline round the
    /// hexagon, setHexagonSize) in the colour - not the filled hexagon of TileLayerMisc.overlayTerrain
    private func highlightOverlay(at c: HexCoord, color: UIColor, alpha: CGFloat) -> SKNode {
        if NaturalGround.isOn {   // a soft-cornered ring that lights the tile's edge, clear on any ground
            let n = SKSpriteNode(texture: OverlayArt.tileRing); n.size = OverlayArt.tileRingSize; n.position = c.pixelCenter
            n.color = color; n.colorBlendFactor = 1; n.alpha = min(1, 0.5 + alpha * 0.6)
            return n
        }
        guard let hl = Art.shared.texture("Highlight") else { return hexOverlay(at: c, color: color, alpha: alpha) }
        return MapScene.highlightSprite(hl, at: c.pixelCenter, color: color, alpha: alpha)
    }
    static func highlightSprite(_ hl: SKTexture, at center: CGPoint, color: UIColor, alpha: CGFloat) -> SKSpriteNode {
        let n = SKSpriteNode(texture: hl); n.size = MapScene.hexImageSize(hl); n.anchorPoint = CGPoint(x: 0.5, y: 0)
        n.position = CGPoint(x: center.x, y: center.y - HexCoord.imageHeight / 2)
        n.color = color; n.colorBlendFactor = 1; n.alpha = alpha
        return n
    }
    /// The raw coordinates `radii` tiles from `c` (not normalized for world wrap)
    static func hexRing(_ c: HexCoord, _ radii: ClosedRange<Int>) -> [HexCoord] {
        let R = radii.upperBound
        var out: [HexCoord] = []
        for dq in -R...R { for dr in max(-R, -dq - R)...min(R, -dq + R) {
            let d = (abs(dq) + abs(dr) + abs(dq + dr)) / 2
            if radii.contains(d) { out.append(HexCoord(c.q + dq, c.r + dr)) }
        } }
        return out
    }
    /// Unciv TileLayerMisc.overlayTerrain: the filled Hexagon image in the colour
    private func hexOverlay(at c: HexCoord, color: UIColor, alpha: CGFloat) -> SKNode {
        let p = CGMutablePath(); p.addLines(between: MapScene.corners); p.closeSubpath()
        let shape = SKShapeNode(path: p)
        // Unciv's hexagon overlay image has no outline
        shape.fillColor = color; shape.strokeColor = .clear; shape.lineWidth = 0; shape.alpha = alpha
        shape.position = c.pixelCenter
        return shape
    }
}

// MARK: - Unciv EditorMapHolder: the drag-paint listener exists only when the holder belongs to the map editor
extension MapScene: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === paintDragRecognizer { return controller?.editorPaint != nil }
        // Unciv WorldMapHolder longPress: consumed (true) only with Move units with a long tap, a selected unit and a
        // WorldTileGroup under the finger - the editor's listener has no longPress at all. Unconsumed, the tap still
        // fires when the finger lifts (GestureDetector: `if (longPressFired) return false`), so the press must not begin.
        if g === longPressRecognizer {
            // a city button's own ActivationListener consumes a long press on it (its onRightClick), whatever the setting
            if !isMapEditor, let view, case .cityButton = mapHit(at: convertPoint(fromView: g.location(in: view))) { return true }
            guard !isMapEditor, UserSettings.longTapMove, let c = controller, c.selectedUnit != nil, let view else { InputTrace.log("long press not consumed (no unit selected / setting off) - lifting will tap"); return false }
            let p = convertPoint(fromView: g.location(in: view))
            guard mapHit(at: p) == nil else { return false }
            return c.state.map.contains(c.state.map.normalize(HexCoord.fromPixel(mapNode.convert(p, from: self))))
        }
        return true
    }
    /// The editor's hold is timed alongside the long-tap move; only the pan gives way to it. Unciv ZoomGestureListener:
    /// with two fingers the focus's movement pans while their spread zooms, so the pan and the pinch run together.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if g === traceRecognizer || other === traceRecognizer { return true }
        if g is RenderOnInputRecognizer || other is RenderOnInputRecognizer { return true }
        if (g === panRecognizer && other === pinchRecognizer) || (g === pinchRecognizer && other === panRecognizer) { return true }
        return (g === paintDragRecognizer && other !== panRecognizer) || (other === paintDragRecognizer && g !== panRecognizer)
    }
}

/// Unciv's GestureDetector tap: the finger may rest as long as it likes, and the tap fires on lifting it inside a square
/// of `halfSquare` points around where it came down (|dx| < half && |dy| < half); leaving the square, a second finger or
/// a cancelled touch ends it. UITapGestureRecognizer instead gives up after 1.5 s.
final class UncivTapRecognizer: UIGestureRecognizer {
    var halfSquare: CGFloat = 13
    private var start: CGPoint?
    private var lift: CGPoint?
    func liftLocation(in view: UIView?) -> CGPoint {
        guard let lift else { return location(in: view) }
        return view?.convert(lift, from: nil) ?? lift
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard state == .possible else { return }
        guard start == nil, touches.count == 1, let t = touches.first else { state = .failed; return }
        start = t.location(in: nil)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard state == .possible, let start, let t = touches.first else { return }
        let p = t.location(in: nil)
        if abs(p.x - start.x) >= halfSquare || abs(p.y - start.y) >= halfSquare { InputTrace.log("tap given up: finger moved out of the \(Int(halfSquare))pt square (a drag)"); state = .failed }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard state == .possible else { return }
        guard start != nil, let t = touches.first else { state = .failed; return }
        lift = t.location(in: nil)
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if state == .possible { state = .failed }
    }
    override func reset() {
        super.reset()
        start = nil; lift = nil
    }
}

/// libGDX with continuous rendering off draws a frame for every input event (the backends call requestRendering on each);
/// this recognizer never recognizes anything, it only asks the map for a frame at every touch it sees and lets every other
/// recognizer run beside it.
final class RenderOnInputRecognizer: UIGestureRecognizer {
    weak var scene: MapScene?
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { super.touchesBegan(touches, with: event); scene?.requestRendering() }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { super.touchesMoved(touches, with: event); scene?.requestRendering() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event); scene?.requestRendering()
        if numberOfTouches == 0 || (event.allTouches ?? []).allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) { state = .failed }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { super.touchesCancelled(touches, with: event); scene?.requestRendering(); state = .failed }
}
