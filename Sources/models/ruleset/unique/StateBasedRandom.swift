// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// =====================================================================================
// The counterpart of Unciv's `GameContext.stateBasedRandom`.
//
//   Kotlin: fun stateBasedRandom(caller: String, seed: Int = 31) =
//               Random(hashOf(caller.hashCode(), seed, this.hashCode()))
//
// `Random(seed: Int)` = kotlin.random.XorWowRandom (NOT java.util.Random).
// The generator already exists as `SeededRandom`; the three missing parts are completed here:
//   1) the semantics of Java's `String.hashCode()` (Swift's `hashValue` is seeded randomly per
//      process and can NEVER be used),
//   2) `hashOf` / `withHash` from Unciv's `utils/Randomness.kt`,
//   3) `GameContext.hashCode()` field by field, and the seed derived from it.
//
// All arithmetic wraps as Int32 (`&*`, `&+`) - the same as Java/Kotlin `Int`.
// =====================================================================================

// MARK: - Java hash ilkelleri

/// Java `String.hashCode()`: `s[0]*31^(n-1) + s[1]*31^(n-2) + ... + s[n-1]`, wrapping as Int32.
/// It walks UTF-16 code units (as Java's `String` does), so `utf16` is used, not
/// `unicodeScalars` - the two differ for characters outside the BMP.
@inline(__always)
func javaStringHash(_ s: String) -> Int32 {
    var h: Int32 = 0
    for u in s.utf16 { h = h &* 31 &+ Int32(u) }
    return h
}

/// Java `Long.hashCode()`: `(int)(value ^ (value >>> 32))`
@inline(__always)
func javaLongHash(_ v: Int64) -> Int32 {
    Int32(truncatingIfNeeded: v ^ Int64(bitPattern: UInt64(bitPattern: v) >> 32))
}

/// Java `Boolean.hashCode()`: true → 1231, false → 1237
@inline(__always)
func javaBoolHash(_ b: Bool) -> Int32 { b ? 1231 : 1237 }

/// The table a `java.util.HashMap` holds `n` entries in once grown from its default 16 slots - doubled while `n`
/// passes three quarters of it - which is also the table `HashSet(Collection)` builds on the reference's JDK 19:
/// `HashMap.newHashMap(max(n, 12))`, tableSizeFor(ceil(n / 0.75)). A set only ever sits in a LARGER table than this
/// when entries left it without the table shrinking (Unciv `withoutItem`: the copy is sized before the removal).
/// java.util.HashMap.putMapEntries on a map with no table yet (a fresh `HashMap()` given `putAll`, JDK 19):
/// `tableSizeFor(ceil(n / 0.75))` - 2, 4 or 8 for a few entries, where puts one by one start at 16. No entries, no table:
/// the first put later makes the default 16.
func javaPutAllTableLength(_ n: Int) -> Int {
    guard n > 0 else { return 16 }
    let need = Int((Double(n) / 0.75).rounded(.up))
    var t = 1
    while t < need { t <<= 1 }
    return t
}
/// java.util.HashMap.tableSizeFor: the power of two at or above `c`, 1 for 0 - the table `HashMap(initialCapacity)` gets on
/// its first put (MapUnit.clone's `HashMap((n * 4 + 2) / 3)`: one bucket for an empty statusMap, two for one status)
func javaTableSizeFor(_ c: Int) -> Int {
    var t = 1
    while t < c { t <<= 1 }
    return t
}
func javaHashTableLength(_ n: Int) -> Int {
    var t = 16
    while n > (t * 3) / 4 { t <<= 1 }
    return t
}

/// The iteration order of `java.util.HashMap`. Kotlin's `hashMapOf` maps walk bucket order, NOT
/// insertion order, and calls such as `values.random(rng)` / `values.first()` work in that
/// order; it is reproduced here to stay identical.
///
/// The bucket index is `spread(hash) & (capacity - 1)`, and insertion order is kept inside a bucket - `resize`
/// keeps the relative order when it splits a bucket in two, so the final order is the insertion sequence
/// STABLY sorted by final bucket index. The capacity starts at 16 and doubles when the number of entries
/// passes the load factor `capacity * 3 / 4`.
///
/// `tableLength`: the table the map holds when it once held more than it does now - a `java.util.HashMap` grows on a
/// put and never shrinks on a remove (removeNode), so a map that passed 12 entries walks 32 buckets from then on, until
/// a clone or a load puts its keys in a new one.
/// Kotlin's `Iterable.toHashSet()` - `HashSet(mapCapacity(size))`: the table java.util.HashMap(initialCapacity) starts with,
/// tableSizeFor(mapCapacity(n)) (mapCapacity: n + 1 under 3, else n / 0.75 + 1) - 8 for five names, not 16
func kotlinToHashSetTableLength(_ n: Int) -> Int {
    let capacity = n < 3 ? n + 1 : Int(Float(n) / 0.75 + 1)
    var t = 1
    while t < capacity { t <<= 1 }
    return t
}

/// The order a java.util.HashMap or HashSet got its keys in - what its walk keeps inside a bucket (javaHashMapOrder) -
/// carried beside one of our unordered Sets or Dictionaries: from `old` to `new`, the keys still there keep their place
/// and the new ones go to the end (several at once sorted, so a bulk assignment comes out the same on every launch); a
/// key removed and put again goes to the end, as HashMap.remove then put does. Unciv keeps that order for its own maps;
/// ours sorted the keys, which is the walk's order only while no two of them share a bucket.
func javaInsertionOrder<K: Hashable>(_ order: [K], old: Set<K>, new: Set<K>, by less: (K, K) -> Bool) -> [K] {
    if old == new { return order }
    let added = new.subtracting(old)
    return order.filter { new.contains($0) && !added.contains($0) } + added.sorted(by: less)
}
func javaInsertionOrder<K: Hashable & Comparable>(_ order: [K], old: Set<K>, new: Set<K>) -> [K] {
    javaInsertionOrder(order, old: old, new: new, by: <)
}
/// javaInsertionOrder for a Dictionary's keys - nothing to do while only the values change
func javaInsertionOrder<K: Hashable & Comparable, V>(_ order: [K], old: [K: V], new: [K: V]) -> [K] {
    if old.count == new.count && new.keys.allSatisfy({ old[$0] != nil }) { return order }
    return javaInsertionOrder(order, old: Set(old.keys), new: Set(new.keys), by: <)
}
/// javaInsertionOrder for a map of maps (DiplomacyManager.flagsCountdown per civ, QuestManager.unitsKilledFromCiv's inner
/// maps): each inner map's own order
func javaInsertionOrders<K: Hashable, K2: Hashable & Comparable, V>(_ orders: [K: [K2]], old: [K: [K2: V]], new: [K: [K2: V]]) -> [K: [K2]] {
    var out = orders
    for (k, inner) in new {
        let was = old[k] ?? [:]
        if was.count == inner.count && inner.keys.allSatisfy({ was[$0] != nil }) { continue }
        out[k] = javaInsertionOrder(orders[k] ?? [], old: Set(was.keys), new: Set(inner.keys), by: <)
    }
    for k in old.keys where new[k] == nil { out[k] = nil }
    return out
}
/// `keys` in the order the map got them: a key the order never saw first, sorted (a game read from a file, or saved before
/// the order was kept, had them before anything put since), then the order's (javaInsertionOrder) - what the writer hands
/// javaHashMapOrder
func javaInsertionKeys<K: Hashable & Comparable, S: Sequence>(_ order: [K], _ keys: S) -> [K] where S.Element == K {
    let present = Set(keys)
    var seen = Set<K>(), known: [K] = []
    for k in order where present.contains(k) && seen.insert(k).inserted { known.append(k) }
    return present.subtracting(seen).sorted() + known
}

/// `grownFor`: the most keys the map has held in this table (a HashMap never shrinks its table when keys leave)
func javaHashMapOrder(_ keys: [String], tableLength: Int = 16, grownFor: Int = 0) -> [String] {
    var capacity = max(1, tableLength)   // a table sized by putAll on a fresh map can be smaller than 16 (2, 4, 8)
    while max(keys.count, grownFor) > capacity * 3 / 4 { capacity <<= 1 }
    let mask = Int32(capacity - 1)
    @inline(__always) func bucket(_ k: String) -> Int32 {
        let h = javaStringHash(k)
        return (h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 16)) & mask
    }
    return keys.enumerated()
        .map { (bucket($0.element), $0.offset, $0.element) }
        .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        .map { $0.2 }
}

/// Java `Float.hashCode()` == `floatToIntBits` - Kotlin's `Float.hashCode()` calls it.
@inline(__always)
func javaFloatHash(_ f: Float) -> Int32 { Int32(bitPattern: f.bitPattern) }

/// Java `java.time.LocalDate.hashCode()`:
///   `(year & 0xFFFFF800) ^ ((year << 11) + (month << 6) + day)`
/// Unciv's `HolidayDates.getHolidayByDate` uses this hash as the seed of `Random(...)`.
/// Measured on a real JDK (identical for all 7 dates tried).
@inline(__always)
func javaLocalDateHash(year: Int, month: Int, day: Int) -> Int32 {
    let y = Int32(truncatingIfNeeded: year)
    return (y & Int32(bitPattern: 0xFFFFF800)) ^ ((y << 11) &+ (Int32(truncatingIfNeeded: month) << 6) &+ Int32(truncatingIfNeeded: day))
}

/// Unciv `utils/Randomness.kt`: `fun Int.withHash(hash: Int) = this * 31 + hash`
@inline(__always)
func withHash(_ acc: Int32, _ h: Int32) -> Int32 { acc &* 31 &+ h }

/// Unciv `utils/Randomness.kt`: `fun hashOf(vararg hashes: Int): Int` - starts from 0 and
/// folds each hash in with `withHash`. `hashOf(a, b, c) == ((a*31)+b)*31+c`.
@inline(__always)
func hashOf(_ hashes: Int32...) -> Int32 { hashOfList(hashes) }

@inline(__always)
func hashOfList(_ hashes: [Int32]) -> Int32 {
    var f: Int32 = 0
    for h in hashes { f = withHash(f, h) }
    return f
}

/// The counterpart of Unciv's `Tile.position.hashCode()`. Unciv `HexMath.kt:391`:
/// `data class HexCoord(val x: Int = 0, val y: Int = 0)` - `hashCode()` is not overridden,
/// so it is the Kotlin data class's generated `x.hashCode() * 31 + y.hashCode()` = `31*x + y`.
/// (Verified by running it on the real Unciv.jar.)
@inline(__always)
func hexHash(_ c: HexCoord) -> Int32 {
    Int32(truncatingIfNeeded: c.q) &* 31 &+ Int32(truncatingIfNeeded: c.r)
}

// MARK: - Hashes over Unciv's own tile coordinate

extension GameState {
    /// A fixed order for coordinates that reached us through a `Set`.
    ///
    /// Unciv walks `city.tiles` and friends as Kotlin `HashSet`s - an order fixed by the hashes of what is in
    /// them - and then sorts with the stable `sortedBy`, so two candidates with the same score always come out
    /// the same way round. A Swift `Set` is seeded afresh in every process and `sorted(by:)` is not stable, so
    /// without a tie-break of our own the winner is decided by the run.
    ///
    /// This is a canonical order, not Unciv's, and it costs at most a tie. Use it only where Unciv's own walk
    /// cannot be derived - a `HashSet<Tile>` or `HashMap<Tile, _>`, since `Tile` overrides no `hashCode` and so
    /// buckets by the JVM identity hash. Where the collection is keyed on `HexCoord`, `uncivTileWalk` below
    /// reproduces the real walk instead.
    func uncivTileOrder<S: Sequence>(_ tiles: S) -> [HexCoord] where S.Element == HexCoord {
        tiles.sorted { a, b in
            let p = uncivPosition(a), q = uncivPosition(b)
            return (p.x, p.y) < (q.x, q.y)
        }
    }

    /// The order Unciv walks a city's tiles.
    ///
    /// `City.tiles` there is a Kotlin `HashSet<HexCoord>` and `HexCoord` is a data class, so its hash is
    /// `31 * x + y` over UNCIV's coordinates - a real hash, not the JVM identity hash that makes the tile
    /// purchase unmirrorable. `java.util.HashMap` walks bucket 0..n-1 and keeps insertion order inside a bucket,
    /// and Java 8's resize splits a bin into a low and a high half without reordering either, so the walk is
    /// exactly a STABLE sort of the insertion sequence by the final bucket index.
    ///
    /// The table is the one the set sits in: `tilesTable` when a `withoutItem` copy left it larger than the size
    /// implies (a city down to 12 tiles from 13 keeps 32 slots, see City.tilesWithoutItem), else the one the size
    /// implies. Not modelled, and out of reach of a city: a bin that treeifies (8 entries in one bucket of a table
    /// of 64 or more).
    func uncivTileWalk(_ city: City) -> [HexCoord] {
        var order = city.tilesOrder.filter { city.tiles.contains($0) }
        if order.count != city.tiles.count {   // an old save, or a site that added a tile without the order
            order += city.tiles.subtracting(order).sorted { ($0.q, $0.r) < ($1.q, $1.r) }
        }
        return javaHashSetOrder(order, table: city.tilesTable)
    }

    /// The walk of Unciv's City.workedTiles, a HashSet<HexCoord> (see uncivTileWalk): `workedTiles` in the order the
    /// tiles went into the set now held, over the table `workedTilesTable` records.
    func workedTilesWalk(_ city: City) -> [HexCoord] {
        javaHashSetOrder(city.workedTiles, table: city.workedTilesTable)
    }

    /// The walk of Unciv's City.lockedTiles, a HashSet<HexCoord> changed in place (see City.lockedTiles).
    func lockedTilesWalk(_ city: City) -> [HexCoord] {
        var order = city.lockedTilesOrder.filter { city.lockedTiles.contains($0) }
        if order.count != city.lockedTiles.count {   // a save from before the order was kept
            order += city.lockedTiles.subtracting(order).sorted { ($0.q, $0.r) < ($1.q, $1.r) }
        }
        return javaHashSetOrder(order, table: city.lockedTilesTable)
    }

    /// A HashSet<HexCoord> filled in `coords` order, over a table of `table` slots when that is larger than the one
    /// its size implies (javaHashTableLength).
    func javaHashSetOrder(_ coords: [HexCoord], table: Int = 0) -> [HexCoord] {
        let n = max(table, javaHashTableLength(coords.count))   // HashMap's default 16, doubled past three quarters
        let mask = Int32(n - 1)
        return coords.enumerated().sorted { a, b in
            let ba = javaBucket(a.element, mask), bb = javaBucket(b.element, mask)
            return ba != bb ? ba < bb : a.offset < b.offset
        }.map { $0.element }
    }

    /// HashMap.hash's spread over Unciv's own tile hash, then the bucket index.
    private func javaBucket(_ c: HexCoord, _ mask: Int32) -> Int32 {
        let h = uncivPositionHash(c)
        return (h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 16)) & mask
    }

    /// The counterpart of Unciv's `Tile.position`: our offset (col, row) coordinate as (x, y) in Unciv's
    /// hex space. The conversion is `UncivSave.Frame.unciv(col:row:)` - the same conversion that
    /// `MapGenerator.mirror`, `CityPopulationManager` and `MapRegions` use.
    /// It depends only on the map's width / height, so it is fully deterministic.
    func uncivPosition(_ c: HexCoord) -> (x: Int, y: Int) {
        UncivSave.Frame.forMap(map).unciv(col: c.offsetCol, row: c.offsetRow)
    }

    /// Unciv `tile.position.hashCode()`. `HexCoord` is a Kotlin `data class` (`HexMath.kt:391`),
    /// so the generated hashCode is `x.hashCode() * 31 + y.hashCode()` = `31*x + y`, wrapping as Int32.
    /// (Measured on `com.unciv.logic.map.HexCoord` inside Unciv.jar.)
    func uncivPositionHash(_ c: HexCoord) -> Int32 {
        let p = uncivPosition(c)
        return Int32(truncatingIfNeeded: p.x) &* 31 &+ Int32(truncatingIfNeeded: p.y)
    }

    /// Unciv `tile.position.toVector2().hashCode()`. libGDX `Vector2.hashCode()`:
    ///   `result = 1; result = 31*result + floatToIntBits(x); result = 31*result + floatToIntBits(y)`
    /// that is, `961 + 31*bits(x) + bits(y)`, wrapping as Int32 - NOT THE SAME as `HexCoord.hashCode()`.
    /// (Measured on gdx-1.14.2.jar.)
    func uncivPositionVector2Hash(_ c: HexCoord) -> Int32 {
        let p = uncivPosition(c)
        return 961 &+ 31 &* javaFloatHash(Float(p.x)) &+ javaFloatHash(Float(p.y))
    }
}

// MARK: - Map generation context: `GameContext(tile = tile)` (NO gameInfo)

/// In Unciv's `GameContext` constructor the default of `gameInfo` is **not derived** from `tile`
/// (`GameContext.kt:32-33`: "tile and region do not deduce gameInfo because that field is not set
/// during MapGeneration"). `TileMap.gameInfo` is `lateinit` anyway and unassigned during map generation.
/// So the ONLY filled field in `GameContext(tile = tile).hashCode()` is
/// `relevantTile.position.hashCode()` = `31 * x + y` (`HexCoord` is a data class):
///
///   hashOf(0, 0, 0, 0, 0, 31*x + y, 0, 0, 0, 0, 0, 0, false.hashCode() /* 1237 */)
///
/// So the map seed (`mapParameters.seed`) **never enters** this stream - it does not in Unciv either;
/// the same tile position gives the same stream on every map. This is not an assumption: in the real
/// `Unciv.jar`, `GameContext(tile = Tile(position = HexCoord(x, y)))` was built and the outputs of
/// `hashCode()` and `stateBasedRandom(...)` were measured against this code.
@inline(__always)
func uncivMapGenTileContextHash(x: Int, y: Int) -> Int32 {
    hashOf(0, 0, 0, 0, 0,
           Int32(truncatingIfNeeded: x) &* 31 &+ Int32(truncatingIfNeeded: y),
           0, 0, 0, 0, 0, 0,
           javaBoolHash(false))
}

/// Unciv `GameContext(tile = tile).stateBasedRandom(caller)` - the per-tile stream of map generation.
/// The `caller` strings must be taken from Unciv's source exactly (they go into the hash).
/// `x`/`y` are Unciv's own tile position; from our (column, row) grid they are obtained with
/// `UncivSave.Frame.forExport(...).unciv(col:row:)`.
func mapGenTileRandom(_ caller: String, x: Int, y: Int, seed: Int32 = 31) -> SeededRandom {
    SeededRandom(kotlinSeed: hashOf(javaStringHash(caller), seed, uncivMapGenTileContextHash(x: x, y: y)))
}

// MARK: - Map generation context: `GameContext(gameInfo = tileMap.gameInfo[, region])`

/// The 1st field of Unciv's `GameContext.hashCode()`:
///   `gameInfo?.gameId?.hashCode() ?: gameInfo?.tileMap?.mapParameters?.seed?.hashCode() ?: 0`
///
/// MEASURED (on the real `Unciv.jar`):
///   * `GameInfo.gameId` starts **filled** by `randomGameId()` (`GameInfo.kt:117`) - a random 36-character
///     UUID; `GameStarter` builds `GameInfo()` before the map (`GameStarter.kt:47`) and
///     `MapGenerator.generateMap` assigns `map.gameInfo = gameInfo` just before the region stage
///     (`MapGenerator.kt:210`). So in these contexts `gameInfo` is set and `turns == 0`.
///   * `gameId` is a **non-nullable** `String` in Kotlin; `?.hashCode()` never returns null, so the
///     `?:` chain never reaches its second branch - the `mapParameters.seed` branch is **dead code** in Unciv.
///     (Measured: even with `gameId = ""` the hash takes the `"".hashCode() = 0` branch, not the seed's.)
///   * The result: in Unciv these streams are **random in every game** (the comment at `GameStarter.kt:33`
///     says so too: "random ... based on the gameId, which is fully random per game").
///
/// This port has to be repeatable (the regression gate: 25 turns identical). So **exactly the same expression**
/// as the 1st field of `GameState.contextHash` is used: `settings.gameId`, which is set in an online game,
/// else the map seed. Both are kept in the save and do not change from process to process.
func uncivMapGenGameHash(gameId: String?, seed: UInt64) -> Int32 {
    gameId.map(javaStringHash) ?? javaLongHash(Int64(bitPattern: seed))
}

/// libGDX `Rectangle.hashCode()` - exactly what `fun Region?.hash() = this?.rect?.hashCode() ?: 0`
/// inside Unciv's `GameContext.hashCode()` calls.
/// The field order is **height, width, x, y** with a `result = 1` shell:
///   `((((1*31 + bits(h))*31 + bits(w))*31 + bits(x))*31 + bits(y))`
/// through `floatToRawIntBits`, wrapping as Int32. (Measured on the gdx-1.14.2 class -
/// `Rect(0,0,0,0) -> 923521`, `Rect(3,5,20,7) -> -181528703`.)
/// Our `Rect` fields are `Double`; Unciv keeps `Float`, so they are narrowed to `Float` before hashing.
func gdxRectangleHash(x: Double, y: Double, width: Double, height: Double) -> Int32 {
    var r: Int32 = 1
    r = r &* 31 &+ javaFloatHash(Float(height))
    r = r &* 31 &+ javaFloatHash(Float(width))
    r = r &* 31 &+ javaFloatHash(Float(x))
    r = r &* 31 &+ javaFloatHash(Float(y))
    return r
}

/// `GameContext(gameInfo = tileMap.gameInfo[, region = region]).hashCode()`.
/// Only two of the 13 fields are filled: the 1st, `gameHash`, and the 11th, `region.rect.hashCode()`.
/// (`turns == 0`, `civInfo`/`city`/`unit`/`tile`/the combatants all null, `ignoreConditionals == false`.)
/// Measured on the real `Unciv.jar`: 886565208 for `gameId = "FIXED-GAME-ID"`, and identical to the
/// prediction for five rectangles with a region.
@inline(__always)
func uncivMapGenGameContextHash(gameHash: Int32, regionRectHash: Int32 = 0) -> Int32 {
    hashOf(0, gameHash, 0, 0, 0, 0, 0, 0, 0, 0, 0, regionRectHash, javaBoolHash(false))
}

/// `GameContext(gameInfo = ...).stateBasedRandom(caller)` - the "game-wide" stream of map generation.
func mapGenGameRandom(_ caller: String, gameHash: Int32, regionRectHash: Int32 = 0, seed: Int32 = 31) -> SeededRandom {
    SeededRandom(kotlinSeed: hashOf(javaStringHash(caller), seed,
                                    uncivMapGenGameContextHash(gameHash: gameHash, regionRectHash: regionRectHash)))
}

/// `civ.state.stateBasedRandom(caller)` - during map generation.
/// `Civilization.state` starts as `@Transient var state = GameContext.EmptyState`
/// (`Civilization.kt:89`) and changes only through `CivInfoTransientCache.updateState()`, which is
/// called from `GameInfo.setTransients()` (`GameInfo.kt:758-760`), that is, **after** the map
/// (`GameStarter.kt:122`). So during map generation the context hash is `EmptyState`'s:
/// `hashOf(0×12, false.hashCode()) == 1237` (measured on Unciv.jar).
/// The direct consequence: **every civ gets the same seed**. It is so in Unciv too; copied exactly.
func mapGenCivStateRandom(_ caller: String, seed: Int32 = 31) -> SeededRandom {
    SeededRandom(kotlinSeed: hashOf(javaStringHash(caller), seed,
                                    hashOf(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, javaBoolHash(false))))
}

// MARK: - Kotlin-compatible shortcuts on SeededRandom

extension SeededRandom {
    /// Kotlin `Random.nextInt(until)` - an Int wrapper (a separate label so it is not confused with
    /// the existing `nextInt(until: Int32)`).
    mutating func nextInt(below until: Int) -> Int {
        until <= 0 ? 0 : Int(nextInt(until: Int32(clamping: until)))
    }

    /// Unciv's `<with []% chance>` and interception checks use `nextFloat()`,
    /// not `nextDouble()` - the two streams give different numbers from the same seed.
    mutating func chanceFloat(_ p: Double) -> Bool { Double(nextFloat()) < p }

    /// Kotlin `Collection<T>.random(rng)` = `elementAt(rng.nextInt(size))`.
    mutating func randomElement<T>(_ a: [T]) -> T? { pick(a) }
}

// MARK: - GameContext.hashCode() ve stateBasedRandom

extension GameState {

    // -- The `relevant*` lazy fields of Unciv's GameContext ------------------------------

    /// Unciv `GameContext.relevantCity`: the explicit city, else the city owning `tile` (NOT attackedTile) or
    /// the unit's tile - and only if it belongs to our (or the unit's) civ.
    func relevantCity(_ ctx: UniqueContext) -> City? {
        if let c = ctx.city { return c }
        if ctx.unitCacheState, let u = ctx.unit, !ctx.isCombat { return unitStateCity(u) }
        guard let coord = ctx.tile?.coord ?? ctx.unit?.coord, let c = owningCity(coord) else { return nil }
        if c.civId == ctx.civId || c.civId == ctx.unit?.civId { return c }
        return nil
    }

    /// Unciv `unit.cache.state.relevantCity`: lazy, so it is the city of the state's tile at the FIRST read after the
    /// state was built, and stays that while the state lives - a city conquered around a unit that has not moved
    /// since its turn began is still not its city (deciv 200->300 t=249: Bartertown's Rifleman wandered with no
    /// relevant city in Unciv's hash after Halimax fell, ours hashed Halimax).
    func unitStateCity(_ u: Unit) -> City? {
        if let s = unitStateCities[u.id], s.coord == u.coord, s.civId == u.civId { return s.cityId.flatMap { city($0) } }
        var found: City? = nil
        if let c = owningCity(u.coord), c.civId == u.civId { found = c }
        unitStateCities[u.id] = UnitStateCity(coord: u.coord, civId: u.civId, cityId: found?.id)
        return found
    }

    // -- Unciv GameContext.hashCode() iç hash'leri ----------------------------------

    /// Unciv `fun MapUnit?.hash()`:
    /// `name.hashCode() + (if (hasTile()) 17 * currentTile.hash() else 0) + (17 * currentMovement).hashCode()`
    /// `currentMovement` is a Float in Kotlin, so the product is computed in Float arithmetic too.
    func unitHash(_ u: Unit?) -> Int32 {
        guard let u else { return 0 }
        return javaStringHash(u.name)
            &+ 17 &* uncivPositionHash(u.coord)
            &+ javaFloatHash(17 * Float(u.movementLeft))
    }

    /// Unciv `fun ICombatant?.hash()`: a unit combatant gives the unit's hash,
    /// a city combatant `getName().hashCode() + 17 * getTile().hash()`.
    func cityCombatantHash(_ c: City?) -> Int32 {
        guard let c else { return 0 }
        return javaStringHash(c.name) &+ 17 &* uncivPositionHash(c.coord)
    }

    /// Unciv `GameContext.hashCode()` - the field order is kept exactly, because `hashOf` depends on order.
    ///
    /// Unciv's field                       → ours
    ///   gameInfo.turns                    → `turn - 1` (Unciv's counter is 0-based)
    ///   gameId ?: mapParameters.seed      → `settings.gameId` ?: `settings.seed`
    ///   relevantCiv.civID.hashCode()      → `ctx.civId` (an Int here, a UUID string in Unciv)
    ///   relevantCity.id.hashCode()        → `relevantCity(ctx)?.id`
    ///   relevantUnit.hash()               → `unitHash(ctx.unit)`
    ///   relevantTile.position.hashCode()  → `uncivPositionHash(relevantTile(ctx))` - Unciv hashes ITS OWN
///   (x, y), not our (q, r); hashing ours gave every tile-bearing context a different seed.
    ///   ourCombatant.hash()               → our own unit / city in a combat context
    ///   theirCombatant.hash()             → `ctx.opponentUnit` or the opposing city
    ///   attackedTile.position.hashCode()  → `hexHash(ctx.attackedTile)`
    ///   combatAction.name.hashCode()      → `ctx.combatAction` ("Attack"/"Defend"/"Intercept")
    ///   otherCiv.civID.hashCode()         → `ctx.opponentCivId`
    ///   region.rect.hashCode()            → no region object here → 0
    ///   ignoreConditionals.hashCode()     → not present here → `false` → 1237
    func contextHash(_ ctx: UniqueContext) -> Int32 {
        // ourCombatant: only a combat context has one - our unit, or our city when a city is the one fighting
        let ourCombatant: Int32 = !ctx.isCombat ? 0
            : (ctx.unit != nil ? unitHash(ctx.unit) : cityCombatantHash(ctx.city))
        // theirCombatant: the other unit, or the other city (CityCombatant: name + 17 * tile)
        let theirCity: City? = ctx.opponentCity
            ?? (ctx.opponentIsCity && ctx.opponentUnit == nil && ctx.resolvedCombatAction != "Defend" ? ctx.attackedTile.flatMap { city(at: $0.coord) } : nil)
        let theirCombatant: Int32 = ctx.opponentUnit != nil ? unitHash(ctx.opponentUnit) : cityCombatantHash(theirCity)

        return hashOf(
            Int32(truncatingIfNeeded: uncivTurns),
            settings.gameId.map(javaStringHash) ?? javaLongHash(Int64(bitPattern: settings.seed)),
            // Unciv hashes `civInfo.civID` and `city.id`, which are STRINGS - the civ's name and the city's UUID.
            // Our integer ids are indices into our own arrays and mean nothing to Unciv, so hashing them gave a
            // different seed for every roll that involves a civ or a city, which is most of them.
            civ(ctx.civId).map { javaStringHash($0.nation) } ?? 0,
            relevantCity(ctx).map { javaStringHash($0.uncivId) } ?? 0,
            unitHash(ctx.unit),
            relevantTile(ctx).map { uncivPositionHash($0.coord) } ?? 0,
            ourCombatant,
            theirCombatant,
            ctx.attackedTile.map { uncivPositionHash($0.coord) } ?? 0,
            ctx.resolvedCombatAction.map(javaStringHash) ?? 0,
            // Same as relevantCiv above: Unciv hashes `otherCiv.civID`, the nation's NAME. Hashing our integer id
            // here meant every roll with an opponent - every melee exchange, every diplomacy chance - drew from a
            // different stream. It survived because the exchange only shows when one side dies partway through it.
            ctx.opponentCivId.flatMap { civ($0) }.map { javaStringHash($0.nation) } ?? 0,
            0,                      // Unciv region.rect.hashCode() - there is no map region object here
            javaBoolHash(false)     // Unciv ignoreConditionals.hashCode()
        )
    }

    // -- The API itself --------------------------------------------------------------

    /// Unciv `GameContext.stateBasedRandom(caller, seed = 31)`.
    /// Same turn + same state + same caller → same stream; reloading and trying again
    /// (save scumming) does not change the result.
    func stateBasedRandom(_ caller: String, _ ctx: UniqueContext, seed: Int32 = 31) -> SeededRandom {
        SeededRandom(kotlinSeed: hashOf(javaStringHash(caller), seed, contextHash(ctx)))
    }

    /// Unciv `City.pseudoRandomId(civ)`:
    /// `pseudoRandomUuid(GameContext(civ).stateBasedRandom("City.Id", civ.cities.size)).toString()`.
    ///
    /// A city founded during play is not in the save, so it has no id from there - and Unciv hashes `city.id`,
    /// a UUID string, into the context of every roll made in or about that city. Ours left the field empty, so
    /// the hash was 0 and every such roll drew from a different stream than Unciv's: the melee exchange of a
    /// unit attacking out of a city it founded, most visibly. The UUID is not random, it is drawn from the
    /// civ's own state-based random, so it can be reproduced exactly.
    func pseudoRandomCityId(civId: Int) -> String {
        var rng = stateBasedRandom("City.Id", civId: civId, seed: Int32(cities(of: civId).count))
        let most = (rng.nextLong() & ~0xf000) | 0x4000
        let least = (rng.nextLong() & 0x3fff_ffff_ffff_ffff) | Int64(bitPattern: UInt64(1) << 63)
        return javaUUIDString(most: most, least: least)
    }

    /// Java `UUID.toString()`: 8-4-4-4-12 lower-case hex digits taken from the two longs.
    private func javaUUIDString(most: Int64, least: Int64) -> String {
        func digits(_ value: Int64, _ count: Int) -> String {
            let hi = UInt64(1) << UInt64(count * 4)
            let v = hi | (UInt64(bitPattern: value) & (hi - 1))
            return String(String(v, radix: 16).dropFirst())
        }
        return digits(most >> 32, 8) + "-" + digits(most >> 16, 4) + "-" + digits(most, 4) + "-"
            + digits(least >> 48, 4) + "-" + digits(least, 12)
    }

    /// The counterpart of `civInfo.state.stateBasedRandom(...)`.
    func stateBasedRandom(_ caller: String, civId: Int, seed: Int32 = 31) -> SeededRandom {
        stateBasedRandom(caller, UniqueContext(civId: civId), seed: seed)
    }

    /// The counterpart of Unciv's `GameContext(civ, civ2)` (GameContext.kt:42) and `DiplomacyManager.state`
    /// (DiplomacyManager.kt:198-201 → `GameContext(civInfo, otherCiv)`).
    /// `otherCiv` is the 11th field of `hashOf`; the combatant and tile fields stay empty.
    func stateBasedRandom(_ caller: String, civId: Int, otherCivId: Int?, seed: Int32 = 31) -> SeededRandom {
        stateBasedRandom(caller, UniqueContext(civId: civId, opponentCivId: otherCivId), seed: seed)
    }

    /// Unciv `UniqueTriggerActivation.getTriggerFunction` (UniqueTriggerActivation.kt:113-115):
    ///   `val tileBasedRandom = if (tile != null) Random(tile.position.hashCode()) else Random(-550)`
    /// The `Random(Int)` path; the hash is `HexCoord.hashCode()` = `31*x + y` (measured on Unciv.jar),
    /// with NO `toVector2()` shell.
    func triggerTileRandom(_ coord: HexCoord?) -> SeededRandom {
        SeededRandom(kotlinSeed: coord.map { uncivPositionHash($0) } ?? -550)
    }

    /// The counterpart of `city.state.stateBasedRandom(...)` - Unciv's `GameContext(city)` constructor
    /// fills the civ, the city and the city centre together.
    func stateBasedRandom(_ caller: String, city c: City, seed: Int32 = 31) -> SeededRandom {
        stateBasedRandom(caller, UniqueContext(civId: c.civId, city: c, tile: map[c.coord]), seed: seed)
    }

    /// The counterpart of `unit.cache.state.stateBasedRandom(...)` - Unciv `GameContext(unit)`.
    func stateBasedRandom(_ caller: String, unit u: Unit, seed: Int32 = 31) -> SeededRandom {
        stateBasedRandom(caller, UniqueContext(civId: u.civId, unit: u, tile: map[u.coord], unitCacheState: true), seed: seed)
    }

    /// The counterpart of `tile.stateThisTile.stateBasedRandom(...)`.
    func stateBasedRandom(_ caller: String, tile t: Tile, seed: Int32 = 31) -> SeededRandom {
        stateBasedRandom(caller, UniqueContext(civId: t.ownerCivId ?? -1, tile: t), seed: seed)
    }

    /// Unciv's `GameContext(ourCombatant, theirCombatant, attackedTile, combatAction)` constructor.
    /// `action`: "Attack" | "Defend" | "Intercept" (the names of Unciv's `CombatAction` enum).
    func battleContext(our: Unit, their: Unit?, theirCity: City? = nil,
                       attackedTile: HexCoord?, action: String) -> UniqueContext {
        UniqueContext(
            civId: our.civId,
            unit: our,
            tile: map[our.coord],
            attackedTile: attackedTile.flatMap { map[$0] },
            attacking: action == "Attack",
            opponentUnit: their,
            opponentIsCity: theirCity != nil,
            opponentCivId: their?.civId ?? theirCity?.civId,
            combatAction: action,
            opponentCity: theirCity
        )
    }

    /// Unciv `Conditionals.getStateBasedRandom(state, unique)`:
    ///   `Random(hashOf(gameInfo.turns, unique.hashCode(), state.hashCode())).nextFloat()`
    /// `Unique` does not override hashCode in Unciv, so the JVM identity hash is used and the value
    /// changes between processes. The reference runs with `-XX:hashCode=2`, so this hash is 1.
    func conditionalChanceRoll(_ uniqueText: String, _ ctx: UniqueContext, hasUnique: Bool = true) -> Float {
        var rng = SeededRandom(kotlinSeed: hashOf(
            Int32(truncatingIfNeeded: uncivTurns),
            hasUnique ? 1 : 0,   // unique?.hashCode() ?: 0 - Unique overrides none, and the reference runs with every identity hash = 1
            contextHash(ctx)
        ))
        let r = rng.nextFloat()
        if ProcEnv["CHANCEDBG"] != nil {
            func p(_ c: HexCoord?) -> String { c.map { let q = uncivPosition($0); return "\(q.x),\(q.y)" } ?? "nil" }
            print("CHANCEE t=\(uncivTurns) [\(uniqueText)] civ=\(civ(ctx.civId)?.nation ?? "nil") city=\(relevantCity(ctx)?.name ?? "nil") unit=\(ctx.unit?.name ?? "nil")@\(p(ctx.unit?.coord)):mv\(ctx.unit.map { Float($0.movementLeft) }.map { "\($0)" } ?? "nil") tile=\(p(relevantTile(ctx)?.coord)) their=\(ctx.opponentUnit?.name ?? ctx.opponentCity?.name ?? "nil")@\(p(ctx.opponentUnit?.coord ?? ctx.opponentCity?.coord)):mv\(ctx.opponentUnit.map { "\(Float($0.movementLeft))" } ?? "nil") atk=\(p(ctx.attackedTile?.coord)) act=\(ctx.resolvedCombatAction ?? "nil") other=\(ctx.opponentCivId.flatMap { civ($0)?.nation } ?? "nil") sh=\(contextHash(ctx)) r=\(r)")
        }
        return r
    }
}
