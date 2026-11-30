// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv TileHistory: who owned a tile at which turn, and whether it was a (capital) city centre — feeds the victory-screen Replay.
struct TileHistoryEntry: Codable, Hashable {
    var owner: Int? = nil
    /// Unciv CityCenterType serialisation: "N" none, "R" regular, "C" capital.
    var center: String = "N"
}

extension GameState {
    /// The tile's state at `turn` (Unciv TileHistory.getState: the latest entry at or before that turn).
    func tileHistoryState(_ tile: Tile, turn t: Int) -> TileHistoryEntry {
        var best: (Int, TileHistoryEntry)? = nil
        for (k, v) in tile.history where k <= t { if best == nil || k > best!.0 { best = (k, v) } }
        return best?.1 ?? TileHistoryEntry()
    }

    /// Unciv TileHistoryState(tile) (TileHistory.kt:38-45): the owner's civID; "N" unless the tile is a city centre,
    /// "C" when that city is the capital (City.isCapital: it holds the capital indicator), otherwise "R".
    private func currentHistoryEntry(_ t: Tile) -> TileHistoryEntry {
        var center = "N"
        if let cid = t.cityId, let c = city(cid) { center = c.isCapital ? "C" : "R" }
        return TileHistoryEntry(owner: t.ownerCivId, center: center)
    }

    /// Unciv TileHistory.recordTakeOwnership (TileHistory.kt:49-52): `history[tile.tileMap.gameInfo.turns] = TileHistoryState(tile)`,
    /// at the moment ownership changes - CityExpansionManager.takeOwnership (CityExpansionManager.kt:210, so also a
    /// city's founding through expansion.reset, before the palace is added: a new capital's centre is "R"), and every
    /// tile of a city that changes hands (CityConquestFunctions.moveToCiv, CityConquestFunctions.kt:368-371).
    /// Our history is keyed one above Unciv's `turns` (the save writes key - 1).
    func recordTakeOwnership(_ c: HexCoord) {
        guard let t = map[c] else { return }
        map[c]?.history[uncivTurns + 1] = currentHistoryEntry(t)
    }

    /// Unciv TileHistory.recordRelinquishOwnership (TileHistory.kt:54-57): `history[turns] = TileHistoryState()`, an
    /// unowned [null, "N"] entry - CityExpansionManager.relinquishOwnership (CityExpansionManager.kt:172), which also
    /// runs for every tile of a destroyed city (City.destroyCity), whether or not the tile had been the city's -
    /// UseGoldAutomation's revert relinquishes every tile of the path it could not finish buying, so a tile nobody ever
    /// owned gets one entry per such turn.
    func recordRelinquishOwnership(_ c: HexCoord) {
        guard map[c] != nil else { return }
        map[c]?.history[uncivTurns + 1] = TileHistoryEntry()
    }

    /// Owner of a tile at `turn` for the replay (Unciv MinimapTile.getOwningCivFromHistory).
    func tileOwner(at turn: Int, _ tile: Tile) -> Civilization? { tileHistoryState(tile, turn: turn).owner.flatMap { civ($0) } }
}
