// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Compression
import CryptoKit
import zlib

/// Unciv save-file compatibility (UncivFiles / FileConversions): reads and writes Unciv's GameInfo JSON,
/// plain or gzip+base64, so games can move between Epochs and Unciv (Android/desktop).
/// Unciv Version (text, number) as a save stamps it (Civilization.lastTurnProcessedWithVersion)
struct UncivVersionStamp: Codable, Equatable {
    var text: String
    var number: Int
    /// UncivGame.VERSION - the 5.0.12-patch1 this port mirrors
    static let current = UncivVersionStamp(text: "5.0.12-patch1", number: 1299)
}

enum UncivSave {
    /// Unciv's `!!` on a value the save names and the ruleset lacks (GameInfo.setTransients): no UncivShowableException,
    /// so the load screen's "Unhandled problem, [NullPointerException ...]"
    struct NullPointerException: LocalizedError { var errorDescription: String? { "" } }
    enum ImportError: LocalizedError {
        case notUnciv, badData(String)
        var errorDescription: String? { switch self { case .notUnciv: return "Not an Unciv save."; case .badData(let m): return "Unciv save: \(m)" } }
    }
    static let compatibilityNumber = 4
    /// Unciv CompatibilityVersion.CURRENT_COMPATIBILITY_VERSION: number 4, createdWith UncivGame.VERSION - the 5.0.12-patch1 this port
    /// mirrors (Version("5.0.12-patch1", 1299), UncivGame.kt), which UncivFiles.gameInfoToString stamps on every game it writes.
    static let createdWith = ["text": "5.0.12-patch1", "number": 1299] as [String: Any]

    /// Unciv IncompatibleGameInfoVersionException (UncivFiles.kt:577-584), an UncivShowableException: the save's
    /// CompatibilityVersion is above CURRENT_COMPATIBILITY_NUMBER (UncivFiles.kt:441-444) - a newer Unciv wrote it.
    struct IncompatibleVersion: LocalizedError {
        let text: String, number: Int
        /// Version.toNiceString `"[$text] (Build [$number])".tr()` inside the exception's template
        var errorDescription: String? {
            L("The save was created with an incompatible version of Unciv: [\(L("[\(text)] (Build [\(number)])"))]. Please update Unciv to this version or later and try again.")
        }
    }
    /// Unciv gameInfoFromString / loadGameFromFile: `if (gameInfo.version > CompatibilityVersion.CURRENT_COMPATIBILITY_VERSION)
    /// throw IncompatibleGameInfoVersionException(gameInfo.version)` - compared by number alone (CompatibilityVersion.compareTo);
    /// a save without one is FIRST_WITHOUT, number 1.
    static func checkCompatibilityVersion(_ root: [String: Any]) throws {
        guard let v = root["version"] as? [String: Any], let number = (v["number"] as? NSNumber)?.intValue, number > compatibilityNumber else { return }
        let with = v["createdWith"] as? [String: Any]
        throw IncompatibleVersion(text: (with?["text"] as? String) ?? "", number: (with?["number"] as? NSNumber)?.intValue ?? -1)
    }

    // MARK: - gzip + base64 (Unciv FileConversions)

    static func decodeToJSONData(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        if trimmed.hasPrefix("{") { return trimmed.data(using: .utf8).map(escapingRawControls) }
        guard let raw = Data(base64Encoded: trimmed), let unzipped = gunzip(raw) else { return nil }
        return escapingRawControls(unzipped)
    }
    /// libGDX writes a control character inside a string as it is (JsonWriter.OutputType.quoteValue escapes only \\ " \n \r
    /// \t) and its JsonReader reads it back; JSONSerialization refuses the whole text ("Unescaped control character"). A
    /// city or unit renamed with one, or a mod's text, made an Unciv file - Unciv's own or ours - unreadable here: inside a
    /// string each such byte becomes \u00XX before parsing, nothing else changes
    static func escapingRawControls(_ data: Data) -> Data {
        guard data.contains(where: { $0 < 0x20 && $0 != 0x0A && $0 != 0x0D }) else { return data }
        var out = Data(); out.reserveCapacity(data.count + 16)
        var inString = false, escaped = false
        let hex = Array("0123456789abcdef".utf8)
        for b in data {
            if inString {
                if escaped { escaped = false }
                else if b == 0x5C { escaped = true }
                else if b == 0x22 { inString = false }
                else if b < 0x20 { out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hex[Int(b >> 4)], hex[Int(b & 0xF)]]); continue }
            } else if b == 0x22 { inString = true }
            out.append(b)
        }
        return out
    }
    static func encode(_ json: Data, zipped: Bool) -> String {
        zipped ? gzip(json).base64EncodedString() : (String(data: json, encoding: .utf8) ?? "")
    }
    static func isUncivSave(_ data: Data) -> Bool {
        guard let text = String(data: data.prefix(4096), encoding: .utf8) else { return false }
        if text.hasPrefix("{") { return (text.contains("\"tileMap\"") || text.contains("\"civilizations\"")) && !text.contains("\"settings\"") }
        return text.hasPrefix("H4sI")   // base64 of the gzip magic 1f 8b 08
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 { var c = UInt32(i); for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; table[i] = c }
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
    private static func deflateRaw(_ input: Data, encode: Bool) -> Data? {
        var output = Data()
        let bufSize = 1 << 16
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize); defer { dst.deallocate() }
        var stream = compression_stream(dst_ptr: dst, dst_size: bufSize, src_ptr: dst, src_size: 0, state: nil)
        guard compression_stream_init(&stream, encode ? COMPRESSION_STREAM_ENCODE : COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(&stream) }
        return input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Data? in
            stream.src_ptr = src.bindMemory(to: UInt8.self).baseAddress!
            stream.src_size = input.count
            while true {
                stream.dst_ptr = dst; stream.dst_size = bufSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                output.append(dst, count: bufSize - stream.dst_size)
                if status == COMPRESSION_STATUS_END { return output }
                if status == COMPRESSION_STATUS_ERROR { return nil }
            }
        }
    }
    /// Unciv FileConversions.zip (FileConversions.kt:14-30): java.util.zip.GZIPOutputStream - the header 1f 8b 08, no flags, no
    /// time, XFL 0, OS 255 (unknown) - over a Deflater at its default level, 6 (zlib's deflateInit2 with level 6, a raw
    /// 15-bit window, memLevel 8, the default strategy; the JDK's own zlib and the system's write the same bytes, checked with
    /// zlib 1.2.12 against the 4.22.1 jar on a whole save). Ours deflated with the Compression framework's zlib, whose level
    /// is 5: the same JSON came out in other bytes and 5% longer.
    static func gzip(_ data: Data) -> Data {
        var out = Data([0x1f, 0x8b, 0x08, 0, 0, 0, 0, 0, 0, 0xff])
        out.append(deflateLevel6(data) ?? deflateRaw(data, encode: true) ?? Data())
        var crc = crc32(data).littleEndian; withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }
        var size = UInt32(truncatingIfNeeded: data.count).littleEndian; withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
        return out
    }
    private static func deflateLevel6(_ input: Data) -> Data? {
        var stream = z_stream()
        guard deflateInit2_(&stream, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        let chunk = 1 << 16
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: chunk)
        return input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Data? in
            stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var status = Z_OK
            repeat {
                buffer.withUnsafeMutableBufferPointer { p in
                    stream.next_out = p.baseAddress
                    stream.avail_out = uInt(chunk)
                    status = deflate(&stream, Z_FINISH)
                    output.append(p.baseAddress!, count: chunk - Int(stream.avail_out))
                }
            } while status == Z_OK
            return status == Z_STREAM_END ? output : nil
        }
    }
    static func gunzip(_ data: Data) -> Data? {
        guard data.count > 18, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b else { return nil }
        let flags = data[data.startIndex + 3]
        var idx = data.startIndex + 10
        if flags & 0x04 != 0 { let xlen = Int(data[idx]) | Int(data[idx + 1]) << 8; idx += 2 + xlen }
        if flags & 0x08 != 0 { while idx < data.endIndex && data[idx] != 0 { idx += 1 }; idx += 1 }
        if flags & 0x10 != 0 { while idx < data.endIndex && data[idx] != 0 { idx += 1 }; idx += 1 }
        if flags & 0x02 != 0 { idx += 2 }
        guard idx < data.endIndex - 8 else { return nil }
        return deflateRaw(data[idx..<(data.endIndex - 8)], encode: false)
    }

    // MARK: - coordinates (Unciv HexMath: column = y − x, latitude = x + y)

    /// Unciv's odd columns sit half a row *up*, ours half a row *down*: mapping through a vertical mirror keeps the picture
    /// oriented like Unciv (north up) and, being a lattice isometry, keeps every adjacency.
    struct Frame {
        var minColumn = 0, minRow = 0, maxRow = 0, extraColumn = 0
        /// A wrapping grid that holds Unciv's last column in its column 0: the number of columns it wraps at. Unciv's
        /// world-wrap map has an even number of columns (TileMap.kt:181 `wrapAdjustedWidth`) running from -w/2; when w/2 is
        /// odd the column shift needs an empty column (extraColumn) to stay even, and a wrapping grid drops it instead,
        /// putting Unciv's last column into column 0 (GameMap.init(uncivPositions:)) - the cylinder turned by a column.
        /// Nil on every other grid, whose columns all fall inside the shift.
        var wrapColumns: Int? = nil
        func ours(x: Int, y: Int) -> (col: Int, row: Int) {
            let column = y - x, twoRows = x + y
            let row = (twoRows - (abs(column) % 2 == 1 ? 1 : 0)) / 2
            var col = column - minColumn + extraColumn
            if let w = wrapColumns { col = ((col % w) + w) % w }
            return (col, maxRow + 1 - row - (abs(column) % 2 == 1 ? 1 : 0))
        }
        func unciv(col: Int, row: Int) -> (x: Int, y: Int) {
            var column = col + minColumn - extraColumn
            // column 0 of a wrapping grid is Unciv's last column (an even count of columns keeps its parity)
            if let w = wrapColumns, column < minColumn { column += w }
            let r = maxRow + 1 - row - (abs(column) % 2 == 1 ? 1 : 0)
            let twoRows = r * 2 + (abs(column) % 2 == 1 ? 1 : 0)
            return ((twoRows - column) / 2, (twoRows + column) / 2)
        }
        /// Frame for a map of ours (export): same even column shift as the import frame above, so that
        /// `unciv(col:row:)` here inverts `ours(x:y:)` there - GameState.uncivPosition relies on it. `wrap`: the grid
        /// wraps (a world-wrap map), which with an odd half width holds Unciv's last column in column 0.
        static func forExport(width: Int, height: Int, wrap: Bool = false) -> Frame {
            var f = Frame()
            f.minColumn = -(width / 2)
            f.extraColumn = (-f.minColumn) % 2 == 0 ? 0 : 1
            // Unciv's rectangular maps span rows -height/2 ... (height-1)/2; the import frame of such a map ends at
            // -((height-1)/2) + height - 2. With an odd height that is the same as -(height/2) + height - 2, but an even
            // height (a Small world-wrap map is 32x22) put every tile one row off, so every Unciv position was wrong.
            f.minRow = -((height - 1) / 2); f.maxRow = f.minRow + height - 2
            if wrap && f.extraColumn == 1 { f.wrapColumns = width }
            return f
        }
        /// The frame of one of our maps: Unciv's (x, y) of every tile, a wrapping map's column 0 included
        static func forMap(_ map: GameMap) -> Frame { forExport(width: map.width, height: map.height, wrap: map.wrapX) }
    }
    /// Bounding frame of an Unciv tile set in our offset grid, fitted so no empty rows are padded above or below.
    static func frame(for ucoords: [(Int, Int)]) -> (Frame, Int, Int)? {
        var frame = Frame()
        var minC = Int.max, maxC = Int.min, minR = Int.max, maxR = Int.min
        for (x, y) in ucoords {
            let column = y - x, twoRows = x + y
            let row = (twoRows - (abs(column) % 2 == 1 ? 1 : 0)) / 2
            minC = min(minC, column); maxC = max(maxC, column); minR = min(minR, row); maxR = max(maxR, row)
        }
        guard minC <= maxC else { return nil }
        frame.minColumn = minC; frame.minRow = minR; frame.maxRow = maxR
        // The column shift (-minColumn + extraColumn) must be EVEN: `ours` shoves the half row by the
        // parity of the Unciv column, HexCoord.fromOffset by the parity of ours, so an odd shift shoves
        // the wrong columns and breaks a third of the adjacencies (Athens claimed 3 tiles instead of 1).
        frame.extraColumn = abs(minC) % 2 == 0 ? 0 : 1
        var minOur = Int.max, maxOur = Int.min
        for (x, y) in ucoords { let o = frame.ours(x: x, y: y); minOur = min(minOur, o.row); maxOur = max(maxOur, o.row) }
        frame.maxRow -= minOur
        return (frame, maxC - minC + 1 + frame.extraColumn, maxOur - minOur + 1)
    }
    private static func pos(_ v: Any?) -> (Int, Int) {
        guard let d = v as? [String: Any] else { return (0, 0) }
        return (Int((d["x"] as? NSNumber)?.doubleValue ?? 0), Int((d["y"] as? NSNumber)?.doubleValue ?? 0))
    }
    private static func posJSON(_ p: (x: Int, y: Int)) -> [String: Any] { var d: [String: Any] = [:]; if p.x != 0 { d["x"] = p.x }; if p.y != 0 { d["y"] = p.y }; return d }

    // MARK: - import

    static func importGame(from text: String) throws -> GameState {
        // Unciv UncivFiles.gameInfoFromString: text that is no JSON object (a cut-off file, bad gzip or base64) is a
        // SerializationException - "The file data seems to be corrupted." -, where JSONSerialization's own error reached
        // the load screen as "Unhandled problem"
        guard let data = decodeToJSONData(text), let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ImportError.notUnciv }
        // a value libGDX cannot read as its field's type: the file's own version in IncompatibleGameInfoVersionException,
        // or "corrupted" when that cannot be read either (UncivTypeCheck)
        if let path = UncivTypeCheck.firstError(raw) {
            guard let v = UncivTypeCheck.readVersion(raw) else { throw ImportError.badData("unreadable version after a type error at \(path)") }
            throw IncompatibleVersion(text: v.text, number: v.number)
        }
        // what loads, read as libGDX converts it ("12" an int, 3 a false Boolean, a number a String)
        let root = UncivTypeCheck.normalized(raw, data: data)
        try checkCompatibilityVersion(root)
        importPressureOrders = pressureKeyOrders(data)
        importDiplomacyOrders = diplomacyKeyOrders(data)
        importSpecialistOrders = specialistKeyOrders(data)
        importSpaceshipPartOrders = spaceshipPartKeyOrders(data)
        importGreatPeopleOrders = greatPeopleKeyOrders(data)
        importModifierOrders = modifierKeyOrders(data)
        importCivCounterOrders = civCounterKeyOrders(data)
        importInProgressOrders = inProgressKeyOrders(data)
        importHashMapOrders = hashMapKeyOrders(data)
        if ProcEnv["DUMP_PORDER"] != nil { for k in importPressureOrders.keys.sorted() { print("PORDER \(k) \(importPressureOrders[k]!)") } }
        defer { importPressureOrders = [:]; importDiplomacyOrders = [:]; importSpecialistOrders = [:]; importSpaceshipPartOrders = [:]; importGreatPeopleOrders = [:]; importModifierOrders = [:]; importCivCounterOrders = [:]; importInProgressOrders = [:]; importHashMapOrders = [:] }
        return try importGame(root)
    }

    /// Unciv reads a city's `religion.pressures` Counter from the JSON object in FILE order (a LinkedHashMap), and that
    /// order breaks ties between equally followed religions. JSONSerialization drops it, so the keys are read here
    /// from the raw text, per "civIndex:cityIndex".
    static var importPressureOrders: [String: [String]] = [:]
    /// The HashMaps Unciv writes in their walk and reads back put by put (hashMapWalks), in FILE order - inside a bucket the
    /// order their keys went in, which a load keeps and our maps carry beside them (javaInsertionOrder): a civ's flagsCountdown,
    /// techsInProgress, lastSeenImprovement, proximity, the three free building maps, unitsKilledFromCiv and its inner maps,
    /// unitsToKillForCiv, individualQuestCountdown, each DiplomacyManager's flagsCountdown; a city's flagsCountdown,
    /// unitToPromotions, unitShouldUseSavedPromotion; a unit's abilityToTimesUsed and statusMap; diplomaticVictoryVotesCast
    /// ("votes") and GameInfo.religions ("religions"). Keyed "c<civ>/<map>", "c<civ>/diplomacy/<other>",
    /// "c<civ>/unitsKilledFromCiv/<attacker>", "y<civ>:<city>/<map>", "t<tile>/<slot>/<map>" and "votes" (indices in the file)
    static var importHashMapOrders: [String: [String]] = [:]
    static func hashMapKeyOrders(_ data: Data) -> [String: [String]] {
        let civMaps: Set<String> = ["flagsCountdown", "lastSeenImprovement", "proximity"]
        let civSubMaps: [String: Set<String>] = ["tech": ["techsInProgress"], "civConstructions": ["freeBuildings", "freeStatBuildingsProvided", "freeSpecificBuildingsProvided"], "questManager": ["unitsKilledFromCiv", "unitsToKillForCiv", "individualQuestCountdown"]]
        let cityMaps: Set<String> = ["flagsCountdown", "unitToPromotions", "unitShouldUseSavedPromotion"]
        let unitMaps: Set<String> = ["abilityToTimesUsed", "statusMap"]
        return keyOrders(data) { st in
            if st.count == 1, case .object(let k0) = st[0], k0 == "diplomaticVictoryVotesCast" { return "votes" }
            if st.count == 1, case .object(let k0) = st[0], k0 == "religions" { return "religions" }
            if st.count >= 3, case .object(let k0) = st[0], k0 == "civilizations", case .array(let ci) = st[1], case .object(let k2?) = st[2] {
                if st.count == 3 { return civMaps.contains(k2) ? "c\(ci)/\(k2)" : nil }
                guard case .object(let k3?) = st[3] else {
                    // {cities} [j] {city, key <map>}
                    if st.count == 5, k2 == "cities", case .array(let cj) = st[3], case .object(let k4?) = st[4], cityMaps.contains(k4) { return "y\(ci):\(cj)/\(k4)" }
                    return nil
                }
                if st.count == 4 { return civSubMaps[k2]?.contains(k3) == true ? "c\(ci)/\(k3)" : nil }
                if st.count == 5, case .object(let k4?) = st[4] {
                    if k2 == "diplomacy", k4 == "flagsCountdown" { return "c\(ci)/diplomacy/\(k3)" }
                    if k2 == "questManager", k3 == "unitsKilledFromCiv" { return "c\(ci)/unitsKilledFromCiv/\(k4)" }
                }
                return nil
            }
            // {tileMap} {tileList} [t] {tile, key militaryUnit / civilianUnit} {unit, key <map>}, or {airUnits} [k] {unit, key <map>}
            guard st.count >= 5, case .object(let k0) = st[0], k0 == "tileMap", case .object(let k1) = st[1], k1 == "tileList",
                  case .array(let ti) = st[2], case .object(let slot?) = st[3] else { return nil }
            if st.count == 5, slot == "militaryUnit" || slot == "civilianUnit", case .object(let k4?) = st[4], unitMaps.contains(k4) { return "t\(ti)/\(slot)/\(k4)" }
            if st.count == 6, slot == "airUnits", case .array(let ai) = st[4], case .object(let k5?) = st[5], unitMaps.contains(k5) { return "t\(ti)/air\(ai)/\(k5)" }
            return nil
        }
    }
    /// Path to a JSON value: one entry per open container - an object's current key, or an array's current index.
    enum KeyPathFrame { case object(key: String?), array(index: Int) }
    static func pressureKeyOrders(_ data: Data) -> [String: [String]] {
        keyOrders(data) { stack in
            // the PARENTS of a key inside civilizations[i].cities[j].religion.pressures:
            // {root, key civilizations} [i] {civ, key cities} [j] {city, key religion} {religion, key pressures}
            guard stack.count == 6,
                  case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "cities", case .array(let cj) = stack[3],
                  case .object(let k4) = stack[4], k4 == "religion", case .object(let k5) = stack[5], k5 == "pressures" else { return nil }
            return "\(ci):\(cj)"
        }
    }
    /// Unciv's `population.specialistAllocations` is a Counter (a LinkedHashMap) read in FILE order; the order is the
    /// order the kinds were first allocated (unassignExtraPopulation's ties, the great person counter's first
    /// meetings), so the keys are read here per "civIndex:cityIndex", as the pressures are.
    static var importSpecialistOrders: [String: [String]] = [:]
    static func specialistKeyOrders(_ data: Data) -> [String: [String]] {
        keyOrders(data) { stack in
            // {root, key civilizations} [i] {civ, key cities} [j] {city, key population} {population, key specialistAllocations}
            guard stack.count == 6,
                  case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "cities", case .array(let cj) = stack[3],
                  case .object(let k4) = stack[4], k4 == "population", case .object(let k5) = stack[5], k5 == "specialistAllocations" else { return nil }
            return "\(ci):\(cj)"
        }
    }
    /// Unciv's DiplomacyManager.diplomaticModifiers (a HashMap) in FILE order - its own walk, so within a bucket the order
    /// the modifiers were put in - per "civIndex:otherCivKey"
    static var importModifierOrders: [String: [String]] = [:]
    static func modifierKeyOrders(_ data: Data) -> [String: [String]] {
        keyOrders(data) { stack in
            // {root, key civilizations} [i] {civ, key diplomacy} {diplomacy, key <other>} {manager, key diplomaticModifiers}
            guard stack.count == 5, case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "diplomacy", case .object(let k3) = stack[3], let other = k3,
                  case .object(let k4) = stack[4], k4 == "diplomaticModifiers" else { return nil }
            return "\(ci):\(other)"
        }
    }
    /// Unciv's `civ.diplomacy` is a HashMap written in its own walk: bucket by bucket, and inside a bucket in the order
    /// the civs were met. JSONSerialization drops that order; the keys are read here per civilization index, so the
    /// met order - which breaks ties between civs in the same bucket - survives the import.
    static var importDiplomacyOrders: [String: [String]] = [:]
    static func diplomacyKeyOrders(_ data: Data) -> [String: [String]] {
        keyOrders(data) { stack in
            guard stack.count == 3, case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "diplomacy" else { return nil }
            return "\(ci)"
        }
    }
    /// Unciv's `victoryManager.currentsSpaceshipParts` is a Counter (LinkedHashMap) read in FILE order - the order the
    /// parts were first added, which the victory screen lists them in. Per civilization index; the extra pass over
    /// the text only runs when some civ has a part in its capital.
    static var importSpaceshipPartOrders: [String: [String]] = [:]
    static func spaceshipPartKeyOrders(_ data: Data) -> [String: [String]] {
        guard hasNonEmptyObject(data, key: "currentsSpaceshipParts") else { return [:] }
        return keyOrders(data) { stack in
            guard stack.count == 4, case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "victoryManager", case .object(let k3) = stack[3], k3 == "currentsSpaceshipParts" else { return nil }
            return "\(ci)"
        }
    }
    /// Unciv's GreatPersonManager.greatPersonPointsCounter and greatGeneralPointsCounter are Counters (LinkedHashMaps)
    /// read in FILE order - the order each great person first gained points (a key that fell to 0 and came back goes
    /// last), which getNewGreatPerson walks: of two great people of one pool crossing the threshold on the same turn,
    /// the first in it is born. JSONSerialization drops that order; the keys are read here per "civIndex:counter".
    static var importGreatPeopleOrders: [String: [String]] = [:]
    static func greatPeopleKeyOrders(_ data: Data) -> [String: [String]] {
        let counters: Set<String> = ["greatPersonPointsCounter", "greatGeneralPointsCounter", "pointsForNextGreatPersonCounter", "pointsForNextGreatGeneralCounter"]
        guard counters.contains(where: { hasNonEmptyObject(data, key: $0) }) else { return [:] }
        return keyOrders(data) { stack in
            // {root, key civilizations} [i] {civ, key greatPeople} {greatPeople, key <one of the counters>}
            guard stack.count == 4, case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "greatPeople", case .object(let k3?) = stack[3],
                  counters.contains(k3) else { return nil }
            return "\(ci):\(k3)"
        }
    }
    /// CivConstructions' two Counters (LinkedHashMaps, Counter.kt:19-21) in FILE order - the order each item was first counted,
    /// which Unciv writes them in again - per "civIndex:counter"
    static var importCivCounterOrders: [String: [String]] = [:]
    static func civCounterKeyOrders(_ data: Data) -> [String: [String]] {
        guard hasNonEmptyObject(data, key: "builtItemsWithIncreasingCost") || hasNonEmptyObject(data, key: "boughtItemsWithIncreasingPrice") else { return [:] }
        return keyOrders(data) { stack in
            // {root, key civilizations} [i] {civ, key civConstructions} {civConstructions, key builtItemsWithIncreasingCost / boughtItemsWithIncreasingPrice}
            guard stack.count == 4, case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "civConstructions", case .object(let k3?) = stack[3],
                  k3 == "builtItemsWithIncreasingCost" || k3 == "boughtItemsWithIncreasingPrice" else { return nil }
            return "\(ci):\(k3)"
        }
    }
    /// A city's CityConstructions.inProgressConstructions (a HashMap) in FILE order - the order a load puts the keys in, which
    /// decides which comes first inside a hash bucket when the Unciv file is written again - per "civIndex:cityIndex"
    static var importInProgressOrders: [String: [String]] = [:]
    static func inProgressKeyOrders(_ data: Data) -> [String: [String]] {
        guard hasNonEmptyObject(data, key: "inProgressConstructions") else { return [:] }
        return keyOrders(data) { stack in
            // {root, key civilizations} [i] {civ, key cities} [j] {city, key cityConstructions} {cityConstructions, key inProgressConstructions}
            guard stack.count == 6,
                  case .object(let k0) = stack[0], k0 == "civilizations", case .array(let ci) = stack[1],
                  case .object(let k2) = stack[2], k2 == "cities", case .array(let cj) = stack[3],
                  case .object(let k4) = stack[4], k4 == "cityConstructions", case .object(let k5) = stack[5], k5 == "inProgressConstructions" else { return nil }
            return "\(ci):\(cj)"
        }
    }
    /// Whether the text holds `"key": {"...` - an object under that key with at least one entry.
    static func hasNonEmptyObject(_ data: Data, key: String) -> Bool {
        let needle = Data("\"\(key)\"".utf8)
        var from = data.startIndex
        while let r = data.range(of: needle, in: from..<data.endIndex) {
            var i = r.upperBound
            func skipSpace() { while i < data.endIndex, data[i] == 0x20 || data[i] == 0x0A || data[i] == 0x0D || data[i] == 0x09 { i += 1 } }
            skipSpace()
            if i < data.endIndex, data[i] == 0x3A {   // :
                i += 1; skipSpace()
                if i < data.endIndex, data[i] == 0x7B {   // {
                    i += 1; skipSpace()
                    if i < data.endIndex, data[i] == 0x22 { return true }   // a first key
                }
            }
            from = r.upperBound
        }
        return false
    }
    /// The keys, in file order, of every object whose parent path `match` names.
    static func keyOrders(_ data: Data, match: ([KeyPathFrame]) -> String?) -> [String: [String]] {
        let b = [UInt8](data); var i = 0
        var out: [String: [String]] = [:]
        typealias Frame = KeyPathFrame
        var stack: [Frame] = []
        func readString() -> String {
            i += 1; var bytes: [UInt8] = []
            while i < b.count && b[i] != 0x22 {
                if b[i] == 0x5C { bytes.append(b[i]); i += 1 }   // keep the escape and the next byte
                bytes.append(b[i]); i += 1
            }
            i += 1
            let raw = String(decoding: bytes, as: UTF8.self)
            return (try? JSONSerialization.jsonObject(with: Data(("\"" + raw + "\"").utf8), options: .fragmentsAllowed) as? String) ?? raw
        }
        var expectKey = false
        while i < b.count {
            let c = b[i]
            switch c {
            case 0x7B: stack.append(.object(key: nil)); expectKey = true; i += 1
            case 0x5B: stack.append(.array(index: 0)); i += 1
            case 0x7D, 0x5D: _ = stack.popLast(); expectKey = false; i += 1
            case 0x2C:
                if case .array(let n)? = stack.last { stack[stack.count - 1] = .array(index: n + 1) } else { expectKey = true }
                i += 1
            case 0x22:
                let str = readString()
                if expectKey, case .object? = stack.last {
                    if let p = match(Array(stack.dropLast())) { out[p, default: []].append(str) }   // a key of a matched object
                    stack[stack.count - 1] = .object(key: str)
                    expectKey = false
                }
            default: i += 1
            }
        }
        return out
    }
    /// The text, exactly as the file has it, of every object whose parent path `match` names, with that path, in file order
    static func objectTexts(_ data: Data, match: ([KeyPathFrame]) -> Bool) -> [(path: [KeyPathFrame], text: String)] {
        let b = [UInt8](data); var i = 0
        var out: [(path: [KeyPathFrame], text: String)] = []
        var stack: [KeyPathFrame] = []
        var starts: [Int?] = []   // per open container: where a matched object began
        var expectKey = false
        while i < b.count {
            switch b[i] {
            case 0x7B:
                starts.append(match(stack) ? i : nil)
                stack.append(.object(key: nil)); expectKey = true; i += 1
            case 0x5B: starts.append(nil); stack.append(.array(index: 0)); i += 1
            case 0x7D, 0x5D:
                let path = stack.dropLast()
                _ = stack.popLast(); expectKey = false
                if let s = starts.popLast() ?? nil { out.append((Array(path), String(decoding: b[s...i], as: UTF8.self))) }
                i += 1
            case 0x2C:
                if case .array(let n)? = stack.last { stack[stack.count - 1] = .array(index: n + 1) } else { expectKey = true }
                i += 1
            case 0x22:
                let from = i + 1; i += 1
                while i < b.count && b[i] != 0x22 { i += b[i] == 0x5C ? 2 : 1 }
                let raw = String(decoding: b[from..<min(i, b.count)], as: UTF8.self)
                i += 1
                if expectKey, case .object? = stack.last {
                    let key = (try? JSONSerialization.jsonObject(with: Data(("\"" + raw + "\"").utf8), options: .fragmentsAllowed) as? String) ?? raw
                    stack[stack.count - 1] = .object(key: key)
                    expectKey = false
                }
            default: i += 1
            }
        }
        return out
    }
    static func importGame(_ root: [String: Any]) throws -> GameState {
        guard let tileMap = root["tileMap"] as? [String: Any], let tileList = tileMap["tileList"] as? [[String: Any]], let civsJSON = root["civilizations"] as? [[String: Any]] else { throw ImportError.notUnciv }
        let params = root["gameParameters"] as? [String: Any] ?? [:]
        let mapParams = tileMap["mapParameters"] as? [String: Any] ?? [:]
        var mods = (params["mods"] as? [String]) ?? []
        let savedStarts = tileMap["startingLocations"] as? [[String: Any]] ?? []
        let mapDescription = (tileMap["description"] as? String) ?? ""
        // Unciv GameParameters.baseRuleset (+ convertOldSavesToNewSaves: a base ruleset may still hide in the mod list)
        var savedBaseRuleset = (params["baseRuleset"] as? String) ?? (mapParams["baseRuleset"] as? String) ?? Ruleset.baseRulesetName
        // Unciv GameInfo.setTransients (GameInfo.kt:707-737): convertOldSavesToNewSaves takes an installed base ruleset out
        // of the mod list, a name a download wrote with '-' for ' ' is read as the installed one, and a base ruleset or
        // mod that is not installed is a MissingModsException - the save is not opened. Ours dropped the missing mods
        // and played on the default base ruleset.
        let installedBases = Ruleset.baseRulesets, installed = Set(Ruleset.availableMods())
        if let base = mods.first(where: { installedBases.contains($0) }) { savedBaseRuleset = base; mods.removeAll { $0 == base } }
        if !installedBases.contains(savedBaseRuleset), installedBases.contains(savedBaseRuleset.replacingOccurrences(of: "-", with: " ")) {
            savedBaseRuleset = savedBaseRuleset.replacingOccurrences(of: "-", with: " ")
        }
        mods = mods.map { !installed.contains($0) && installed.contains($0.replacingOccurrences(of: "-", with: " ")) ? $0.replacingOccurrences(of: "-", with: " ") : $0 }
        let missingMods = ([savedBaseRuleset].filter { !installedBases.contains($0) }) + mods.filter { !installed.contains($0) }
        if !missingMods.isEmpty { throw SaveManager.MissingMods(names: missingMods) }
        let importedBaseRuleset = savedBaseRuleset
        // Unciv RulesetCache.getComplexRuleset: the extension mods that are loaded, never a base-ruleset mod
        Ruleset.activate(mods: mods.filter { $0 != importedBaseRuleset && Ruleset.availableExtensionMods().contains($0) }, baseRuleset: importedBaseRuleset)
        let rs = Ruleset.shared

        // Map frame
        let ucoords: [(Int, Int)] = tileList.map { pos($0["position"]) }
        guard let fitted = frame(for: ucoords) else { throw ImportError.badData("empty map") }
        var (frame, width) = (fitted.0, fitted.1)
        let height = fitted.2
        let wrap = (mapParams["worldWrap"] as? Bool) ?? false
        // Unciv's world-wrap map has an even number of columns (TileMap.kt:181); with an odd half width (Tiny 22, Large
        // 66, Huge 86, a Small hexagon) the frame adds an empty column to keep the column shift even. A wrapping grid
        // drops it and holds Unciv's last column in its column 0, as one we generate does (GameMap.init(uncivPositions:)).
        // The import used to keep the empty column and turn the world wrap off: a unit could not cross the seam, and
        // every distance, neighbour and explored tile across it differed from Unciv's.
        if wrap && frame.extraColumn == 1 { width -= 1; frame.wrapColumns = width }
        var tiles: [Tile] = []
        for row in 0..<height { for col in 0..<width { tiles.append(Tile(coord: HexCoord.fromOffset(col: col, row: row), baseTerrain: "Ocean")) } }
        var map = GameMap(width: width, height: height, tiles: tiles, wrapX: wrap)
        HexCoord.wrapWidth = map.wrapX ? width : nil

        // Settings
        var s = GameSettings()
        s.players = []
        // Unciv GameInfo.difficulty (`var difficulty = "Chieftain"`, left out of the save when it is that) is what
        // setGlobalTransients makes difficultyObject - every getDifficulty() - from; gameParameters.difficulty (default
        // "Prince") is the new game's choice, which only ConditionalDifficulty reads. A save without the field is Chieftain.
        s.difficulty = (root["difficulty"] as? String) ?? "Chieftain"
        s.speed = (params["speed"] as? String) ?? "Quick"   // Unciv Speed.DEFAULT
        // Unciv GameParameters.victoryTypes defaults to an EMPTY list, and the save leaves a field out when it
        // equals its default: no key is no victory enabled, and every AI then plays for "Neutral"
        // (getPreferredVictoryTypes). Filling in all of them gave Greece "Diplomatic" and +5 on Patronage.
        s.victoryTypes = Set((params["victoryTypes"] as? [String]) ?? [])
        s.barbarians = !((params["noBarbarians"] as? Bool) ?? false)
        s.ragingBarbarians = (params["ragingBarbarians"] as? Bool) ?? false
        s.oneCityChallenge = (params["oneCityChallenge"] as? Bool) ?? false
        s.noCityRazing = (params["noCityRazing"] as? Bool) ?? false
        s.nuclearWeaponsEnabled = (params["nuclearWeaponsEnabled"] as? Bool) ?? true
        s.espionageEnabled = (params["espionageEnabled"] as? Bool) ?? false
        s.noStartBias = (params["noStartBias"] as? Bool) ?? false
        // the new-game fields Unciv keeps in gameParameters as they were set up (GameParameters.kt:11-34 defaults), which
        // GameSetupInfo(gameInfo) hands to Start new game
        s.shufflePlayerOrder = (params["shufflePlayerOrder"] as? Bool) ?? false
        s.cityStateCount = (params["numberOfCityStates"] as? Int) ?? 6
        s.randomNumberOfPlayers = (params["randomNumberOfPlayers"] as? Bool) ?? false
        s.minNumberOfPlayers = (params["minNumberOfPlayers"] as? Int) ?? 3
        s.maxNumberOfPlayers = (params["maxNumberOfPlayers"] as? Int) ?? 3
        s.randomNumberOfCityStates = (params["randomNumberOfCityStates"] as? Bool) ?? false
        s.minNumberOfCityStates = (params["minNumberOfCityStates"] as? Int) ?? 6
        s.maxNumberOfCityStates = (params["maxNumberOfCityStates"] as? Int) ?? 6
        s.enableRandomNationsPool = (params["enableRandomNationsPool"] as? Bool) ?? false
        s.randomNationsPool = (params["randomNationsPool"] as? [String]) ?? []
        s.godMode = (params["godMode"] as? Bool) ?? false
        s.anyoneCanSpectate = (params["anyoneCanSpectate"] as? Bool) ?? true
        s.startingEra = (params["startingEra"] as? String) ?? "Ancient era"   // Unciv GameParameters.startingEra
        // Unciv GameInfo.isReligionEnabled is derived, not stored - so it survives a save either way. It has to
        // be settled after startingEra, which it reads.
        s.religionEnabled = !(rs.era(named: s.startingEra)?.uniques.hasUnique("Starting in this era disables religion") ?? false)
            && !rs.modOptionUniques.contains { $0.pattern == "Disable religion" }
        s.maxTurns = (params["maxTurns"] as? Int) ?? 500
        s.acceptedModCheckErrors = (params["acceptedModCheckErrors"] as? String) ?? ""
        s.mapType = (mapParams["type"] as? String) ?? "Pangaea"   // as Unciv keeps it, a name it does not know included
        let importedShape = (mapParams["shape"] as? String) ?? "Hexagonal"   // Unciv MapParameters.shape = MapShape.hexagonal by default, so libGDX omits it on hexagonal maps
        s.mapShape = ["Hexagonal", "Flat Earth Hexagonal"].contains(importedShape) ? importedShape : "Rectangular"   // Unciv MapShape
        s.worldWrap = map.wrapX
        s.ancientRuins = !((mapParams["noRuins"] as? Bool) ?? false)
        s.naturalWonders = !((mapParams["noNaturalWonders"] as? Bool) ?? false)
        // the rest of Unciv's MapParameters, with its defaults where libGDX left a default out
        s.resourceSetting = (mapParams["mapResources"] as? String) ?? "Default"
        s.strategicBalance = (mapParams["strategicBalance"] as? Bool) ?? false
        s.legendaryStart = (mapParams["legendaryStart"] as? Bool) ?? false
        func num(_ k: String, _ d: Double) -> Double { (mapParams[k] as? NSNumber)?.doubleValue ?? d }
        s.tilesPerBiomeArea = (mapParams["tilesPerBiomeArea"] as? NSNumber)?.intValue ?? 6
        s.maxCoastExtension = (mapParams["maxCoastExtension"] as? NSNumber)?.intValue ?? 3
        s.elevationExponent = num("elevationExponent", 0.7); s.temperatureIntensity = num("temperatureintensity", 0.6)
        s.vegetationRichness = num("vegetationRichness", 0.4); s.rareFeaturesRichness = num("rareFeaturesRichness", 0.05)
        s.waterThreshold = num("waterThreshold", 0); s.temperatureShift = num("temperatureShift", 0)
        s.mapWidth = width; s.mapHeight = height; s.mapSizeName = "Custom"
        if let size = mapParams["mapSize"] as? [String: Any] {
            let r = (size["radius"] as? Int) ?? 0, w = (size["width"] as? Int) ?? 0, h = (size["height"] as? Int) ?? 0
            s.uncivNumberOfTiles = s.mapShape == "Rectangular" ? w * h : 1 + 3 * r * (r - 1)   // Unciv MapParameters.numberOfTiles
            // Unciv tileMap.mapParameters.mapSize and shape, which our grid (one row taller, empty corners) does not tell
            map.uncivSize = UncivMapSize(name: (size["name"] as? String) ?? "", radius: r, width: w, height: h, shape: s.mapShape)
            // and the setup's world size as GameSetupInfo(gameInfo) / the editor read it: the size's own name ("Small"), not
            // "Custom" with our grid's width and height
            s.takeMapSizeAndWrap(of: map)
        }
        s.mapDescription = mapDescription
        s.seed = UInt64(truncatingIfNeeded: (mapParams["seed"] as? Int) ?? 0)
        // and what only a map file's MapParameters carry on: the editor's resource richness and mirroring, the name it was
        // saved under and the version that generated it (a re-export writes them back as Unciv's save does)
        s.resourceRichness = num("resourceRichness", 0.1); s.mirroring = (mapParams["mirroring"] as? String) ?? "None"
        s.mapParametersName = (mapParams["name"] as? String) ?? ""
        s.mapCreatedWithVersion = (mapParams["createdWithVersion"] as? String) ?? ""
        // and the map's own baseRuleset / mods (left out of the file while they hold MapParameters' defaults), written back
        // as they were, not as the game's
        s.mapParametersBaseRuleset = mapParams["baseRuleset"] as? String; s.mapParametersMods = mapParams["mods"] as? [String]
        // the map keeps them as its own (Unciv tileMap.mapParameters), read as libGDX reads them: a field left out keeps
        // MapParameters' default
        var ownParameters = MapParameters(uncivJSON: mapParams)
        ownParameters.mapSize = map.uncivSize; ownParameters.worldWrap = map.wrapX
        map.mapParameters = ownParameters
        s.gameId = root["gameId"] as? String
        s.mods = mods.filter { $0 != importedBaseRuleset }
        s.baseRuleset = importedBaseRuleset
        // Unciv GameParameters' multiplayer and statistics fields: an online game downloaded from the server (Multiplayer.download
        // reads the Unciv save) has to stay online, with its timers and the server it came from - each left out of the save
        // while it holds its Kotlin default (GameParameters.kt)
        s.isOnline = (params["isOnlineMultiplayer"] as? Bool) ?? false
        s.multiplayerServerUrl = params["multiplayerServerUrl"] as? String
        s.minutesUntilSkipTurn = (params["minutesUntilSkipTurn"] as? NSNumber)?.intValue ?? 60 * 24
        s.minutesUntilForceResign = (params["minutesUntilForceResign"] as? NSNumber)?.intValue ?? 3 * 24 * 60
        s.minutesRecoveredPerTurn = (params["minutesRecoveredPerTurn"] as? NSNumber)?.intValue ?? 60 * 24
        // showCivilizationStats is nullable, its getter falling back to the deprecated showVictoryStats (true)
        s.showCivilizationStats = (params["showCivilizationStats"] as? Bool) ?? (params["showVictoryStats"] as? Bool) ?? true
        s.showCivilizationStatsSet = params["showCivilizationStats"] is Bool
        s.showDemographics = (params["showDemographics"] as? Bool) ?? false
        s.showRankings = (params["showRankings"] as? Bool) ?? true
        s.showCharts = (params["showCharts"] as? Bool) ?? true
        s.hideOtherCivilizationStats = (params["hideOtherCivilizationStats"] as? Bool) ?? false
        s.showAdditionalRankingTypes = (params["showAdditionalRankingTypes"] as? Bool) ?? false
        if let players = params["players"] as? [[String: Any]] { s.players = players.map { p in
            var setup = PlayerSetup(chosenCiv: (p["chosenCiv"] as? String) ?? "Random", isHuman: (p["playerType"] as? String) == "Human")
            setup.playerId = (p["playerId"] as? String) ?? ""   // Unciv Player.playerId: the online seat's owner
            return setup
        } }

        let state = GameState(settings: s, map: map, rng: SeededRandom(seed: s.seed == 0 ? 42 : s.seed))
        state.turn = ((root["turns"] as? Int) ?? 0) + 1   // Unciv counts turns from 0, we count from 1
        state.currentTurnStartTime = ((root["currentTurnStartTime"] as? NSNumber)?.doubleValue) ?? 0

        // Unciv GameInfo.setTransients → Civilization.setNationTransient (Civilization.kt:964-967): a civilization whose
        // nation the ruleset does not have stops the load - "Nation [name] is not found!", with the ruleset's mods
        if let lost = civsJSON.map({ ($0["civName"] as? String) ?? "Unknown" }).first(where: { rs.nations[$0] == nil }) {
            throw SaveManager.MissingNation(text: "Nation \(lost) is not found!", modNames: [importedBaseRuleset] + rs.mods.filter { $0 != importedBaseRuleset })
        }
        // ...then the diplomacy managers and religions it walks, and the Counters the load reads by key: a null entry or a
        // nameless one is a NullPointerException (UncivTypeCheck.firstNullPointer)
        if UncivTypeCheck.firstNullPointer(root) != nil { throw NullPointerException() }
        // Unciv 5.0.4 (06a995e77) GameInfo.setGlobalTransients, after the nations: "Reject online saves whose game speed is
        // missing locally" - a single-player game falls back to the speed closest to modifier 1 (Ruleset.speed)
        if s.isOnline && !rs.speeds.contains(where: { $0.name == s.speed }) { throw SaveManager.MissingSpeed(speed: s.speed) }
        // Civilizations
        var civIdByKey: [String: Int] = [:]
        var pendingSpyCoords: [Int: HexCoord] = [:]
        var pendingFoundingCityKeys: [Int: String] = [:]   // civ id → Unciv ReligionManager.foundingCityId
        for (civIndexInSave, cj) in civsJSON.enumerated() {
            let name = (cj["civName"] as? String) ?? "Unknown"
            let key = (cj["civID"] as? String) ?? name
            let isHuman = (cj["playerType"] as? String) == "Human"
            var civ = Civilization(id: state.newId(), nation: name, isPlayer: isHuman)
            civIdByKey[key] = civ.id; civIdByKey[name] = civ.id
            civ.isBarbarian = name == "Barbarians"
            if let n = rs.nations[name], n.isCityState { civ.isCityState = true; civ.cityStateType = n.cityStateType }
            civ.gold = Double((cj["gold"] as? NSNumber)?.doubleValue ?? 0)
            civ.playerUserId = (cj["playerId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            civ.playerMinutesBeforeForceResign = (cj["playerMinutesBeforeForceResign"] as? NSNumber)?.intValue ?? 3 * 24 * 60   // Kotlin field default
            civ.totalTurnTimeSeconds = (cj["totalTurnTimeSeconds"] as? NSNumber)?.intValue ?? 0   // Kotlin field defaults
            civ.turnsPlayedAsHuman = (cj["turnsPlayedAsHuman"] as? NSNumber)?.intValue ?? 0
            // Unciv Civilization.exploredRegion: its topLeft / bottomRight Vector2s, a zero coordinate left out
            if let er = cj["exploredRegion"] as? [String: Any] {
                func point(_ v: Any?) -> ExploredRegion.Point {
                    let d = v as? [String: Any]
                    return ExploredRegion.Point(x: (d?["x"] as? NSNumber)?.floatValue ?? 0, y: (d?["y"] as? NSNumber)?.floatValue ?? 0)
                }
                civ.exploredRegion = ExploredRegion(topLeft: point(er["topLeft"]), bottomRight: point(er["bottomRight"]))
            }
            if let tech = cj["tech"] as? [String: Any] {
                civ.techs = Set((tech["techsResearched"] as? [String]) ?? [])
                civ.techUniqueOrder = javaHashMapOrder(Array(NSOrderedSet(array: (tech["techsResearched"] as? [String]) ?? []).array as? [String] ?? []))   // Unciv TechManager.setTransients walks the HashSet
                let queue = (tech["techsToResearch"] as? [String]) ?? []
                civ.currentTech = queue.first; civ.techQueue = Array(queue.dropFirst())
                civ.freeTechs = (tech["freeTechs"] as? Int) ?? 0; civ.scienceFromResearchAgreements = Double((tech["scienceFromResearchAgreements"] as? Int) ?? 0)
                civ.futureTechs = (tech["repeatingTechsResearched"] as? Int) ?? 0
                if let prog = tech["techsInProgress"] as? [String: Any] { for (name, v) in prog { if let n = v as? NSNumber { civ.techsInProgress[name] = n.intValue } } }
                civ.overflowScience = (tech["overflowScience"] as? Int) ?? 0
                if let last8 = tech["scienceOfLast8Turns"] as? [Int], last8.count == 8 { civ.scienceOfLast8Turns = last8 }
                if let g = (tech["goldPercentConvertedToScience"] as? NSNumber)?.doubleValue { civ.goldPercentConvertedToScience = Double(Float(g)) }   // a Float field (TechManager.kt:75): libGDX reads the number as a double, then asFloat()
            }
            if let temps = cj["temporaryUniques"] as? [[String: Any]] {
                civ.temporaryUniques = temps.compactMap { tu in (tu["unique"] as? String).map { TemporaryUnique(unique: $0, turnsLeft: (tu["turnsLeft"] as? Int) ?? 0, sourceObjectName: tu["sourceObjectName"] as? String, sourceObjectType: tu["sourceObjectType"] as? String) } }
            }
            if let pol = cj["policies"] as? [String: Any] {
                let adopted = (pol["adoptedPolicies"] as? [String]) ?? []
                // Unciv puts every PolicyBranch into ruleset.policies too, so an adopted branch name is a
                // policy: keep it in civ.policies (adoptedPolicyCount, "after adopting [branch]" and the
                // adopted-policy countables all read this set), not only in openBranches.
                civ.policies = Set(adopted.filter { p in rs.policies[p] != nil || rs.policyBranches.contains { $0.name == p } })
                civ.openBranches = Set(adopted.filter { p in rs.policyBranches.contains { $0.name == p } })
                civ.policyUniqueOrder = javaHashMapOrder(Array(NSOrderedSet(array: adopted.filter { civ.policies.contains($0) }).array as? [String] ?? []))   // Unciv PolicyManager.setTransients walks the HashSet
                civ.freePolicies = (pol["freePolicies"] as? Int) ?? 0
                civ.cultureStored = Double((pol["storedCulture"] as? NSNumber)?.doubleValue ?? 0)
                civ.numberOfAdoptedPolicies = (pol["numberOfAdoptedPolicies"] as? Int) ?? 0   // Unciv PolicyManager.numberOfAdoptedPolicies defaults to 0, so an absent field means 0 - not "unknown"
                civ.shouldOpenPolicyPicker = (pol["shouldOpenPolicyPicker"] as? Bool) ?? false
                if let c8 = pol["cultureOfLast8Turns"] as? [Int], c8.count == 8 { civ.cultureOfLast8Turns = c8 }
            }
            if let lsi = cj["lastSeenImprovement"] as? [String: Any] {   // Unciv LastSeenImprovement.read: "(x,y)" → improvement name
                for (k, v) in lsi {
                    let parts = k.trimmingCharacters(in: CharacterSet(charactersIn: "()")).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                    guard parts.count == 2, let name = (v as? String) ?? ((v as? [String: Any])?["value"] as? String) else { continue }
                    let o = frame.ours(x: Int(parts[0]), y: Int(parts[1]))
                    civ.lastSeenImprovement[HexCoord.fromOffset(col: o.col, row: o.row)] = name
                }
            }
            if let atk = cj["attacksSinceTurnStart"] as? [[String: Any]] {   // Unciv Civilization.attacksSinceTurnStart (attack arrows)
                civ.attacksSinceTurnStart = atk.map { a in
                    let (sx, sy) = pos(a["source"]), (tx, ty) = pos(a["target"])
                    let so = frame.ours(x: sx, y: sy), to = frame.ours(x: tx, y: ty)
                    return HistoricalAttackMemory(attackingUnit: a["attackingUnit"] as? String, source: HexCoord.fromOffset(col: so.col, row: so.row), target: HexCoord.fromOffset(col: to.col, row: to.row))
                }
            }
            if let alerts = cj["popupAlerts"] as? [[String: Any]] {   // Unciv Civilization.popupAlerts
                civ.popupAlerts = alerts.compactMap { a in (a["type"] as? String).flatMap { AlertType(rawValue: $0) }.map { PopupAlert(type: $0, value: (a["value"] as? String) ?? "") } }
            }
            if let ga = cj["goldenAges"] as? [String: Any] {
                civ.goldenAgePoints = Double((ga["storedHappiness"] as? NSNumber)?.doubleValue ?? 0)
                civ.goldenAgeTurns = (ga["turnsLeftForCurrentGoldenAge"] as? Int) ?? 0
                civ.goldenAgesHad = (ga["numberOfGoldenAges"] as? Int) ?? 0
            }
            if let gp = cj["greatPeople"] as? [String: Any] {
                civ.mayaLimitedFreeGP = (gp["mayaLimitedFreeGP"] as? Int) ?? 0
                civ.longCountGPPool = (gp["longCountGPPool"] as? [String]) ?? []
                // Unciv Counter.read: `if (entry.isValue) entry.asInt() else entry.getInt("value")`, and Counter.put drops a 0
                func counterValue(_ v: Any) -> Int? { (v as? NSNumber)?.intValue ?? ((v as? [String: Any])?["value"] as? NSNumber)?.intValue }
                for (k, v) in (gp["greatPersonPointsCounter"] as? [String: Any]) ?? [:] { if let n = counterValue(v), n != 0 { civ.greatPersonPoints[k] = Double(n) } }
                for (k, v) in (gp["pointsForNextGreatPersonCounter"] as? [String: Any]) ?? [:] { if let n = counterValue(v), n != 0 { civ.pointsForNextGreatPersonCounter[k] = n } }
                for (k, v) in (gp["pointsForNextGreatGeneralCounter"] as? [String: Any]) ?? [:] { if let n = counterValue(v), n != 0 { civ.pointsForNextGreatGeneralCounter[k] = n } }
                for (k, v) in (gp["greatGeneralPointsCounter"] as? [String: Any]) ?? [:] { if let n = counterValue(v), n != 0 { civ.greatGeneralPoints[k] = n } }
                // The two Counters' file order (spawnGreatPeople walks it; a key it lacks - importGame(root) called on its
                // own - follows by name). Ours left both orders empty, so an imported game's great people were checked
                // alphabetically, and after any newer key, for the rest of the game.
                civ.greatPersonOrder = (importGreatPeopleOrders["\(civIndexInSave):greatPersonPointsCounter"] ?? []).filter { civ.greatPersonPoints[$0] != nil }
                civ.greatGeneralOrder = (importGreatPeopleOrders["\(civIndexInSave):greatGeneralPointsCounter"] ?? []).filter { civ.greatGeneralPoints[$0] != nil }
                // ...and the two Counters of the points still needed, which the Unciv file writes again in that order; a key
                // migrateGreatGeneralPools puts in below goes after them, as on Unciv's load
                func fileOrder(_ field: String, _ counter: [String: Int]) -> [String] {
                    let given = (importGreatPeopleOrders["\(civIndexInSave):\(field)"] ?? []).filter { counter[$0] != nil }
                    return given + counter.keys.filter { !given.contains($0) }.sorted()
                }
                civ.pointsForNextGreatPersonOrder = fileOrder("pointsForNextGreatPersonCounter", civ.pointsForNextGreatPersonCounter)
                civ.pointsForNextGreatGeneralOrder = fileOrder("pointsForNextGreatGeneralCounter", civ.pointsForNextGreatGeneralCounter)
                civ.freeGreatPeople = (gp["freeGreatPeople"] as? Int) ?? 0
            }
            // BackwardCompatibility.migrateGreatGeneralPools (BackwardCompatibility.kt:60-66), on every load (GameInfo.kt:816):
            // the old pointsForNextGreatGeneral (200 when left out) raises the counter's "Great General" to it, else takes the
            // counter's value - so the field the file carries is the counter at the game's last load
            do {
                let old = ((cj["greatPeople"] as? [String: Any])?["pointsForNextGreatGeneral"] as? NSNumber)?.intValue ?? 200
                let counter = civ.pointsForNextGreatGeneralCounter["Great General"] ?? 0
                if old >= counter {
                    if old != 0 { civ.pointsForNextGreatGeneralCounter["Great General"] = old }   // Counter.set drops a 0
                    civ.pointsForNextGreatGeneral = old
                } else { civ.pointsForNextGreatGeneral = counter }
            }
            if let rel = cj["religionManager"] as? [String: Any] {
                civ.faithStored = Double((rel["storedFaith"] as? NSNumber)?.doubleValue ?? 0)
                let stateName = (rel["religionState"] as? String) ?? "None"
                if let fb = rel["freeBeliefs"] as? [String: Any] { for (k, v) in fb { if let n = (v as? NSNumber)?.intValue, n != 0 { civ.freeBeliefsByType[k] = n } } }
                // Unciv ReligionManager.religion is transient: the real entries live in GameInfo.religions (pantheons are named after their belief)
                let founded = ((root["religions"] as? [String: Any]) ?? [:]).values.compactMap { $0 as? [String: Any] }.filter { ($0["foundingCivName"] as? String) == (cj["civName"] as? String) }
                let isReligionState = ["Religion", "EnhancedReligion", "EnhancingReligion"].contains(stateName)
                let pantheonEntry = founded.first { rs.beliefs[($0["name"] as? String) ?? ""]?.type == "Pantheon" }
                let religionEntry = founded.first { rs.beliefs[($0["name"] as? String) ?? ""] == nil }
                if let r = (rel["religion"] as? [String: Any]) ?? (isReligionState ? religionEntry : pantheonEntry) ?? founded.first {
                    let beliefs = ((r["founderBeliefs"] as? [String]) ?? []) + ((r["followerBeliefs"] as? [String]) ?? [])
                    civ.religionFoundingTurn = (r["foundingTurn"] as? NSNumber)?.intValue ?? 0   // Unciv 4.22.12 Religion.foundingTurn (default 0)
                    let pantheons = beliefs.filter { rs.beliefs[$0]?.type == "Pantheon" }
                    civ.pantheonBelief = pantheons.first
                    if stateName == "Religion" || stateName == "EnhancedReligion" || stateName == "EnhancingReligion" {
                        civ.religionName = (r["name"] as? String)
                        civ.religionDisplayName = (r["displayName"] as? String).flatMap { $0 == (r["name"] as? String) ? nil : $0 }   // Unciv Religion.displayName
                        civ.religionBeliefs = beliefs   // pantheon beliefs stay part of the religion (Religion.followerBeliefs)
                        civ.religionEnhanced = stateName == "EnhancedReligion"
                    } else {
                        civ.religionBeliefs = Array(pantheons.dropFirst())   // expanded pantheon
                    }
                }
                // Unciv ReligionState.FoundingReligion / EnhancingReligion (ReligionManager.kt:318-322, 348-351): the prophet
                // has been spent and the beliefs are still to be chosen - ours the pendingReligion the next-turn button
                // reads (NextTurnAction.FoundReligion / EnhanceReligion). Ours read both as their neighbours, so a human
                // saved on the belief screen came back with neither the religion nor the prophet.
                if stateName == "FoundingReligion" { civ.pendingReligion = "founding" }
                if stateName == "EnhancingReligion" { civ.pendingReligion = "enhancing" }
                civ.shouldChoosePantheonBelief = (rel["shouldChoosePantheonBelief"] as? Bool) ?? false   // read as written
                // ReligionManager.foundingCityId (ReligionManager.kt:51-53): "cannot be transient, as saving and loading after
                // using a great prophet but before founding a religion would break" - a City.id, resolved once the cities are read
                if let k = rel["foundingCityId"] as? String { pendingFoundingCityKeys[civ.id] = k }
            }
            if let vm = cj["victoryManager"] as? [String: Any], let parts = vm["currentsSpaceshipParts"] as? [String: Any] {
                for (k, v) in parts { civ.spaceshipParts[k] = (v as? NSNumber)?.intValue ?? 0 }
                civ.spaceshipPartOrder = (importSpaceshipPartOrders["\(civIndexInSave)"] ?? []).filter { parts[$0] != nil }   // the Counter's file order
            }
            if let vm = cj["victoryManager"] as? [String: Any], let won = vm["hasEverWonDiplomaticVote"] as? Bool { civ.hasEverWonDiplomaticVote = won }
            if let rm = cj["ruinsManager"] as? [String: Any], let lastRewards = rm["lastChosenRewards"] as? [String], lastRewards.count == 2 { civ.lastRuinRewards = lastRewards }
            civ.seenNaturalWonders = (cj["naturalWonders"] as? [String]).map { NSOrderedSet(array: $0).array as? [String] ?? [] } ?? []   // Unciv's ArrayList, in discovery order
            civ.citiesCreated = (cj["citiesCreated"] as? Int) ?? 0
            civ.hasEverOwnedOriginalCapital = (cj["hasEverOwnedOriginalCapital"] as? Bool) ?? false
            civ.resourceStockpiles = (cj["resourceStockpiles"] as? [String: Int]) ?? [:]
            // Unciv Civilization.passableImpassables: Unciv's setTransients makes passThroughImpassableUnlocked of it (Civilization.kt:997)
            civ.passableImpassables = Set(((cj["passableImpassables"] as? [Any]) ?? []).compactMap { ($0 as? String) ?? (($0 as? [String: Any])?["value"] as? String) })
            civ.notificationCountAtStartTurn = (cj["notificationCountAtStartTurn"] as? NSNumber)?.intValue   // Unciv Civilization.notificationCountAtStartTurn
            civ.hasMovedAutomatedUnits = (cj["hasMovedAutomatedUnits"] as? Bool) ?? false   // Unciv Civilization.hasMovedAutomatedUnits
            if let v = cj["lastTurnProcessedWithVersion"] as? [String: Any] {   // Unciv Version: text "", number -1 when left out
                civ.lastTurnProcessedWithVersion = UncivVersionStamp(text: (v["text"] as? String) ?? "", number: (v["number"] as? NSNumber)?.intValue ?? -1)
            }
            if let title = cj["leaderTitle"] as? String, !title.isEmpty { civ.leaderTitle = title }
            /// Unciv NotificationAction subclasses, read back from the save: Notification.readActions hands every entry (an
            /// object's values in the file's order: UncivTypeCheck.normalized) to NotificationActionsDeserializer.read, which
            /// returns each of its fields that is not null, in its declaration order (NotificationActions.kt:257-279); an
            /// entry that is no object reads nothing
            func decodeNotificationActions(_ raw: Any?) -> [NotificationAction] {
                var actions: [NotificationAction] = []
                for case let a as [String: Any] in raw as? [Any] ?? [] {
                    func coord(_ v: Any?) -> HexCoord { let (x, y) = pos(v); let o = frame.ours(x: x, y: y); return HexCoord.fromOffset(col: o.col, row: o.row) }
                    func field(_ name: String) -> [String: Any]? { a[name] as? [String: Any] }
                    if let d = field("LocationAction") { actions.append(.location(coord(d["location"]))) }
                    if let d = field("TechAction") { actions.append(.tech(d["techName"] as? String ?? "")) }
                    if let d = field("CityAction") { actions.append(.city(coord(d["city"]))) }
                    if let d = field("DiplomacyAction") {
                        let name = d["otherCivName"] as? String ?? ""
                        actions.append(d["showTrade"] as? Bool == true ? .diplomacyTrade(name) : .diplomacy(name))
                    }
                    if field("MayaLongCountAction") != nil { actions.append(.mayaLongCount) }
                    if let d = field("MapUnitAction") { actions.append(.unit(coord(d["location"]), (d["id"] as? NSNumber)?.intValue ?? -1)) }
                    if let d = field("CivilopediaAction") { actions.append(.civilopedia(d["link"] as? String ?? "")) }
                    if let d = field("PromoteUnitAction") { actions.append(.promoteUnit(d["name"] as? String ?? "", coord(d["location"]), (d["id"] as? NSNumber)?.intValue ?? -1)) }
                    if let d = field("OverviewAction") { actions.append(.overview(d["page"] as? String ?? "Resources", d["select"] as? String ?? "")) }
                    if let d = field("PolicyAction") { actions.append(.policy(d["select"] as? String ?? "")) }
                    if field("EspionageAction") != nil { actions.append(.espionage) }
                    if let d = field("LinkAction") { actions.append(.link(d["url"] as? String ?? "")) }
                    if let d = field("ReligionAction") { actions.append(.religion(d["religionName"] as? String ?? "")) }
                }
                return actions
            }
            for turnEntry in (cj["notificationsLog"] as? [[String: Any]]) ?? [] {
                let t = ((turnEntry["turn"] as? Int) ?? 0) + 1   // Unciv stamps gameInfo.turns (zero-based)
                var entry = NotificationLogEntry(turn: t)
                for n in (turnEntry["notifications"] as? [[String: Any]]) ?? [] {
                    // Notification.read takes a left-out text as its default "" (Notification.write leaves an empty one out)
                    if let text = (n["text"] as? String) ?? Optional("") {
                        var meta = NotificationMeta()
                        meta.category = (n["category"] as? String).flatMap { NotificationCategory(rawValue: $0) } ?? .General
                        meta.icons = (n["icons"] as? [String]) ?? []
                        meta.actions = decodeNotificationActions(n["actions"])
                        entry.texts.append(text); entry.meta.append(meta)
                    }
                }
                if !entry.texts.isEmpty { civ.notificationLog.append(entry) }
            }
            civ.totalCultureForContests = (cj["totalCultureForContests"] as? Int) ?? 0
            civ.totalFaithForContests = (cj["totalFaithForContests"] as? Int) ?? 0
            civ.numMinorCivsAttacked = (cj["numMinorCivsAttacked"] as? Int) ?? 0
            if let cc = cj["civConstructions"] as? [String: Any] {
                for (k, v) in (cc["boughtItemsWithIncreasingPrice"] as? [String: Any]) ?? [:] { if let n = (v as? NSNumber)?.intValue { civ.boughtWithIncreasingPrice[k] = n } }
                for (k, v) in (cc["builtItemsWithIncreasingCost"] as? [String: Any]) ?? [:] { if let n = (v as? NSNumber)?.intValue { civ.builtItemsWithIncreasingCost[k] = n } }
                // Counters read in FILE order (Counter.read): the keys' order, which the Unciv file is written in again
                civ.boughtItemsOrder = (importCivCounterOrders["\(civIndexInSave):boughtItemsWithIncreasingPrice"] ?? []).filter { civ.boughtWithIncreasingPrice[$0] != nil }
                civ.builtItemsOrder = (importCivCounterOrders["\(civIndexInSave):builtItemsWithIncreasingCost"] ?? []).filter { civ.builtItemsWithIncreasingCost[$0] != nil }
            }
            if let p = cj["cityStatePersonality"] as? String { civ.cityStatePersonality = p }
            if let u = cj["cityStateUniqueUnit"] as? String, !u.isEmpty { civ.cityStateUniqueUnit = u }
            if let r = cj["cityStateResource"] as? String, !r.isEmpty { civ.cityStateResource = r }
            if let notes = cj["notifications"] as? [[String: Any]] {
                civ.notifications = []; civ.notificationCoords = []; civ.notificationMeta = []
                for n in notes {
                    let text = (n["text"] as? String) ?? ""   // left out while empty (Notification.write)
                    var meta = NotificationMeta()
                    meta.category = NotificationCategory(rawValue: n["category"] as? String ?? "General") ?? .General
                    meta.icons = n["icons"] as? [String] ?? []
                    meta.actions = decodeNotificationActions(n["actions"])
                    civ.notifications.append(text)
                    civ.notificationCoords.append(meta.actions.compactMap { if case .location(let c) = $0 { return c }; return nil }.first)
                    civ.notificationMeta.append(meta)
                }
            }
            if let history = cj["statsHistory"] as? [String: Any] {
                let ids: [Character: String] = ["S": "Score", "N": "Population", "C": "Growth", "P": "Production", "G": "Gold", "T": "Territory", "F": "Force", "H": "Happiness", "W": "Technologies", "A": "Culture", "E": "Tiles Explored"]
                for (turnKey, v) in history {
                    guard let turn = Int(turnKey), let str = v as? String else { continue }
                    var row: [String: Int] = [:]; var key: Character? = nil; var num = ""
                    for ch in str + "S" {
                        if ch.isNumber || (ch == "-" && num.isEmpty) { num.append(ch) }
                        else { if let k = key, let name = ids[k], let n = Int(num) { row[name] = n }; key = ch; num = "" }
                    }
                    civ.statsHistory[turn] = row
                }
            }
            if let esp = cj["espionageManager"] as? [String: Any] {
                civ.spiesGranted = Set((esp["erasSpyEarnedFor"] as? [String]) ?? [])
                var seenEras = Set<String>(); civ.spiesGrantedOrder = ((esp["erasSpyEarnedFor"] as? [String]) ?? []).filter { seenEras.insert($0).inserted }   // the LinkedHashSet in file order
                civ.dismissedShouldMoveSpies = (esp["dismissedShouldMoveSpies"] as? Bool) ?? false
                for sj in (esp["spyList"] as? [[String: Any]]) ?? [] {
                    var spy = Spy(id: state.newId(), name: (sj["name"] as? String) ?? "Spy")
                    spy.rank = (sj["rank"] as? Int) ?? 1
                    let action = (sj["action"] as? String) ?? "None"
                    spy.alive = action != "Dead"
                    spy.arriving = ["Moving", "EstablishNetwork"].contains(action) ? ((sj["turnsRemainingForAction"] as? Int) ?? 0) : 0
                    spy.progress = Double((sj["progressTowardsStealingTech"] as? NSNumber)?.doubleValue ?? 0)
                    spy.action = action; spy.turnsRemaining = (sj["turnsRemainingForAction"] as? Int) ?? 0
                    if let loc = sj["location"] as? [String: Any] { let (lx, ly) = pos(loc); let lo = frame.ours(x: lx, y: ly); pendingSpyCoords[spy.id] = HexCoord.fromOffset(col: lo.col, row: lo.row) }
                    civ.spies.append(spy)
                }
            }
            if let sl = savedStarts.first(where: { ($0["nation"] as? String) == civ.nation }) {
                let (sx, sy) = pos(sl["position"]); let so = frame.ours(x: sx, y: sy)
                civ.startingLocation = HexCoord.fromOffset(col: so.col, row: so.row)
            }
            state.civs.append(civ)
        }
        // Unciv Civilization.tradeRequests: the receiver stores the trade already reversed, so its "ourOffers" is
        // what the receiver would hand over - which is the proposer's "want".
        for cj in civsJSON {
            let key = (cj["civID"] as? String) ?? (cj["civName"] as? String) ?? ""
            guard let toId = civIdByKey[key] else { continue }
            for rq in (cj["tradeRequests"] as? [[String: Any]]) ?? [] {
                guard let fromId = civIdByKey[(rq["requestingCiv"] as? String) ?? ""], let trade = rq["trade"] as? [String: Any] else { continue }
                var offer = TradeOffer(id: state.newId(), from: fromId, to: toId)
                offer.want = tradeSideFromJSON((trade["ourOffers"] as? [[String: Any]]) ?? [], state: state)
                offer.give = tradeSideFromJSON((trade["theirOffers"] as? [[String: Any]]) ?? [], state: state)
                offer.evTailWant = offerListOrder((trade["ourOffers"] as? [[String: Any]]) ?? [])
                offer.evTailGive = offerListOrder((trade["theirOffers"] as? [[String: Any]]) ?? [])
                offer.turnCreated = state.turn
                // each timed offer's duration short of the one it is made with (TradeOffer.shortened)
                for (part, list) in [("want", (trade["ourOffers"] as? [[String: Any]]) ?? []), ("give", (trade["theirOffers"] as? [[String: Any]]) ?? [])] {
                    for oj in list {
                        // TradeOffer() name "", duration -1 (TradeOffer.kt): libGDX leaves them out at those values
                        let name = (oj["name"] as? String) ?? ""
                        guard let d = (oj["duration"] as? NSNumber)?.intValue, d >= 0 else { continue }
                        let type = (oj["type"] as? String) ?? "Gold"
                        let start: Int
                        switch type {
                        case "Treaty" where name == "Peace Treaty": start = state.speed.peaceDealDuration
                        case "Treaty" where name == "Declaration of Friendship": continue
                        case "Treaty", "Agreement", "Luxury_Resource", "Strategic_Resource", "Gold_Per_Turn": start = state.speed.dealDuration
                        default: continue
                        }
                        if start - d > 0 { offer.shortened["\(part):\(name)"] = start - d }
                    }
                }
                state.pendingOffers.append(offer)
            }
        }
        // Diplomacy (needs all ids)
        // Each civ's DiplomacyManager holds ITS OWN copy of every trade; the two copies are matched up below, so
        // each offer becomes one deal carrying both sides' durations.
        var importedTrades: [(me: Int, other: Int, trades: [[String: Any]])] = []
        // Each imported trade as a whole (Unciv DiplomacyManager.trades, our TradeRecord): its id, its civs, the offers each
        // gives, and which side's copy is already gone - made into records once the cities are read (a City offer names one)
        var importedRecords: [(id: Int, a: Int, b: Int, aOffers: [[String: Any]], bOffers: [[String: Any]], aGone: Bool, bGone: Bool)] = []
        for (civIndexInSave, cj) in civsJSON.enumerated() {
            let key = (cj["civID"] as? String) ?? (cj["civName"] as? String) ?? ""
            // A civ that has met nobody has no "diplomacy" at all - its flags and quest manager below are still read
            // (a city-state's election countdown went missing, and a random one was rolled in its place).
            guard let myId = civIdByKey[key], let mi = state.civIndex(myId) else { continue }
            let diplo = (cj["diplomacy"] as? [String: Any]) ?? [:]
            // Unciv Civilization.allyCiv (a field, serialized as allyCivName)
            if state.civs[mi].isCityState, let allyKey = cj["allyCivName"] as? String, let allyId = civIdByKey[allyKey] { state.civs[mi].allySince = [allyId: state.turn] }
            // Walk the managers in the file's order: `meet` records the met order, which orders civs sharing a bucket
            let fileOrder = importDiplomacyOrders["\(civIndexInSave)"] ?? []
            let orderedKeys = fileOrder.filter { diplo[$0] != nil } + diplo.keys.filter { !fileOrder.contains($0) }.sorted()
            for otherKey in orderedKeys {
                guard let dv = diplo[otherKey] else { continue }
                guard let d = dv as? [String: Any], let otherId = civIdByKey[(d["otherCivName"] as? String) ?? otherKey] ?? civIdByKey[otherKey] else { continue }
                state.meet(mi, otherId)
                let status = (d["diplomaticStatus"] as? String) ?? "War"   // Unciv DiplomacyManager.diplomaticStatus defaults to War, so the key is absent exactly when they are at war
                if status == "War" { state.civs[mi].atWarWith.insert(otherId) }
                if status == "DefensivePact" { state.civs[mi].defensivePacts.insert(otherId) }
                if status == "Protector", state.civs[mi].isCityState, let oi = state.civIndex(otherId) { state.civs[oi].protectedCityStates.insert(myId) }   // Unciv DiplomaticStatus.Protector
                if let mods = d["diplomaticModifiers"] as? [String: Any] {
                    state.civs[mi].opinions[otherId] = mods.mapValues { ($0 as? NSNumber)?.doubleValue ?? 0 }
                    // Unciv reads the HashMap in FILE order: the file lists it bucket by bucket, each bucket in its insertion
                    // order, and the load puts the keys in that order again
                    let fileOrder = importModifierOrders["\(civIndexInSave):\(otherKey)"] ?? []
                    state.civs[mi].opinionOrder[otherId] = fileOrder.filter { mods[$0] != nil } + mods.keys.filter { !fileOrder.contains($0) }.sorted()
                }
                if let flags = d["flagsCountdown"] as? [String: Any] {
                    state.civs[mi].diploFlags[otherId] = flags.mapValues { ($0 as? NSNumber)?.intValue ?? 0 }
                    if let f = flags["DeclarationOfFriendship"] as? NSNumber, f.intValue > 0 { state.civs[mi].friendships[otherId] = state.turn - (30 - f.intValue) }
                    if let f = flags["Denunciation"] as? NSNumber, f.intValue > 0 { state.civs[mi].denouncements[otherId] = state.turn - (30 - f.intValue) }
                    if let f = flags["PeaceTreaty"] as? NSNumber, f.intValue > 0 { state.civs[mi].peaceTreatyUntil[otherId] = state.turn + f.intValue }
                }
                if let inf = d["influence"] as? NSNumber { state.civs[mi].influence[otherId] = inf.doubleValue }   // a major's too (makePeaceOneSide's -10, written above)
                // hasOpenBorders is recomputed from the trades below (Unciv updateHasOpenBorders on load)
                // Unciv DiplomacyManager's no-arg constructor (the one a load goes through) starts both at
                // OLD_SAVEFILE_INITIAL_SMOOTHED_OPINION = -250f, and libGDX leaves a field equal to that out of the save
                state.civs[mi].smoothedOpinion[otherId] = (d["smoothedOpinionOfOtherCiv"] as? NSNumber)?.doubleValue ?? -250
                state.civs[mi].cachedSmoothedOpinion[otherId] = (d["cachedSmoothedOpinionOfOtherCiv"] as? NSNumber)?.doubleValue ?? -250
                if let ra = d["totalOfScienceDuringRA"] as? NSNumber { state.civs[mi].totalOfScienceDuringRA[otherId] = ra.intValue }
                let trades = (d["trades"] as? [[String: Any]]) ?? []
                // Unciv DiplomacyManager.turnsToPeaceTreaty: OUR copy's Peace Treaty offer (ourOffers) with duration > 0
                func isPeaceTreaty(_ oj: [String: Any]) -> Bool { (oj["type"] as? String) == "Treaty" && (oj["name"] as? String) == "Peace Treaty" }
                var lastTurnOfTreaty = false, remadeAtZero = false
                for tj in trades {
                    // The treaty's last turn: ourOffers at 0 and theirOffers still running, the trade kept by
                    // DiplomacyTurnManager.nextTurnTrades until this civ's next end of turn ends it ("[Peace Treaty] from
                    // [..] has ended") - read as a treaty that runs out this turn (a round later for a civ that has ended
                    // its turn this round, below), as ours has it on that turn, instead of none
                    let theirOffers = (tj["theirOffers"] as? [[String: Any]]) ?? [], ourOffers = (tj["ourOffers"] as? [[String: Any]]) ?? []
                    let theirsDuration = theirOffers.first(where: isPeaceTreaty).map { ($0["duration"] as? Int) ?? 0 }
                    let theirsRun = (theirsDuration ?? 0) > 0
                    for oj in ourOffers where isPeaceTreaty(oj) {
                        let duration = (oj["duration"] as? Int) ?? 0
                        if duration > 0 {
                            state.civs[mi].peaceTreatyUntil[otherId] = state.turn + duration
                            // theirOffers equal to ourOffers: the copy has not had its first end of turn yet
                            if let t = theirsDuration { state.civs[mi].peaceTreatyStartDuration[otherId] = t }
                            // theirOffers a turn behind ourOffers: the requester's copy of a request signed after a failed upload
                            if let t = theirsDuration, t < duration { state.civs[mi].peaceTreatyTheirsBehind.insert(otherId) }
                        } else if theirsRun { lastTurnOfTreaty = true }
                        // remakePeaceTreaty(0): a Peace Treaty trade of its own with both offers at 0, which this civ's next
                        // nextTurnTrades drops with "[Peace Treaty] from [..] has ended"
                        else if theirsDuration == 0 && (ourOffers + theirOffers).allSatisfy(isPeaceTreaty) { remadeAtZero = true }
                    }
                }
                if lastTurnOfTreaty && state.civs[mi].peaceTreatyUntil[otherId] == nil { state.civs[mi].peaceTreatyUntil[otherId] = state.turn }
                if remadeAtZero && state.civs[mi].peaceTreatyUntil[otherId] == nil {
                    state.civs[mi].peaceTreatyUntil[otherId] = state.turn; state.civs[mi].peaceTreatyStartDuration[otherId] = 0
                }
                importedTrades.append((myId, otherId, trades))
            }
            if let flags = cj["flagsCountdown"] as? [String: Any] { for (k, v) in flags { if let n = (v as? NSNumber)?.intValue { state.civs[mi].civFlags[k] = n } } }   // Unciv Civilization.flagsCountdown
            // Unciv Civilization.disabledCityConstructions ("Disable in all cities"): what a city founded or conquered later
            // takes in City.resetDisabledConstructions (CityFounder.kt:90, CityConquestFunctions.kt:371) - ours left it
            // out, so a human's new city built what the player had disabled everywhere
            if let dis = cj["disabledCityConstructions"] as? [String] { state.civs[mi].disabledCivConstructions = Set(dis); state.civs[mi].disabledCivConstructionsOrder = dis }   // read in file order (the walk)
            if let qm = cj["questManager"] as? [String: Any], state.civs[mi].isCityState {
                state.civs[mi].globalQuestCountdown = (qm["globalQuestCountdown"] as? Int) ?? -1
                for (k, v) in (qm["unitsToKillForCiv"] as? [String: Any]) ?? [:] { if let id = civIdByKey[k], let n = (v as? NSNumber)?.intValue { state.civs[mi].unitsToKillForCiv[id] = n } }
                for (k, v) in (qm["unitsKilledFromCiv"] as? [String: Any]) ?? [:] {
                    guard let attacker = civIdByKey[k], let inner = v as? [String: Any] else { continue }
                    // Unciv writes each count with its class, {"class":"java.lang.Integer","value":3} (libGDX knows no type for the
                    // inner map's values); ours read only a bare number and dropped every kill Unciv had counted. Both forms now.
                    for (hk, hv) in inner {
                        guard let helper = civIdByKey[hk], let n = ((hv as? NSNumber) ?? ((hv as? [String: Any])?["value"] as? NSNumber))?.intValue else { continue }
                        state.civs[mi].unitsKilledFromCiv[attacker, default: [:]][helper] = n
                    }
                }
                for (k, v) in (qm["individualQuestCountdown"] as? [String: Any]) ?? [:] { if let id = civIdByKey[k], let n = (v as? NSNumber)?.intValue { state.civs[mi].individualQuestCountdown[id] = n } }
                for qj in (qm["assignedQuests"] as? [[String: Any]]) ?? [] {
                    guard let qname = qj["questName"] as? String, let qdef = rs.quests.first(where: { $0.name == qname }) else { continue }
                    let assignee = (qj["assignee"] as? String).flatMap { civIdByKey[$0] }
                    let start = (qj["assignedOnTurn"] as? Int).map { $0 + 1 } ?? state.turn   // Unciv assignedOnTurn is zero-based
                    var target = (qj["data1"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    // These quests keep a civID in data1 (getCityStateTarget / getCivilizationToFindForQuest /
                    // getMostRecentBully); ours keeps the civ's id. Left as "Budapest", isObsolete read it as a
                    // defeated civ and dropped the quest on the first turn (t_45: Ragusa's Conquer City State, so a
                    // third quest - a Great Merchant - was handed out where Unciv's two slots were still full).
                    if GameState.civTargetQuests.contains(qname), let t = target { target = civIdByKey[t].map { String($0) } ?? t }
                    // Unciv ClearBarbarianCamp.getAssignedQuestData: the camp's position as data1 = x, data2 = y (QuestManager.
                    // barbarianCampCleared compares `data1.toInt() == location.x && data2.toInt() == location.y`); ours keeps the
                    // tile as "q,r" - read as data1 alone, the quest was obsolete on its first check (isQuestObsolete)
                    // Unciv SpreadReligion: data1 is the religion's display name, data2 its name - the one completion checks
                    if qname == "Spread Religion", let d2 = qj["data2"] as? String, !d2.isEmpty { target = d2 }
                    if qname == "Clear Barbarian Camp", let x = target.flatMap({ Int($0) }), let y = (qj["data2"] as? String).flatMap({ Int($0) }) {
                        let o = frame.ours(x: x, y: y); let c = HexCoord.fromOffset(col: o.col, row: o.row); target = "\(c.q),\(c.r)"
                    }
                    state.civs[mi].quests.append(Quest(id: state.newId(), name: qname, cityStateId: myId, assigneeId: assignee, target: target, startTurn: start, endTurn: qdef.duration > 0 ? start + Int(state.speed.modifier * Double(qdef.duration)) : 0))
                }
            }
        }

        // Unciv keeps each trade twice - `currentTrade` in the acceptor's DiplomacyManager and `reverse()` in the other's -
        // and each side counts ITS copy down in its own turn. Pair the copies (same offers, reversed, in the order the
        // trades were added) and turn every timed offer into one deal carrying both durations; a trade one side has
        // already dropped keeps only the other side's copy. Ours read each side's copy on its own and let the last
        // one win, or added gold per turn twice.
        do {
            struct ImpOffer { let type: String; let name: String; let amount: Int; let duration: Int }
            typealias ImpTrade = (ours: [ImpOffer], theirs: [ImpOffer])
            func offers(_ list: Any?) -> [ImpOffer] {
                ((list as? [[String: Any]]) ?? []).map { ImpOffer(type: ($0["type"] as? String) ?? "Gold", name: ($0["name"] as? String) ?? "", amount: ($0["amount"] as? Int) ?? 1, duration: ($0["duration"] as? Int) ?? -1) }
            }
            func kindOf(_ o: ImpOffer) -> Deal.Kind? {
                switch o.type {
                case "Luxury_Resource", "Strategic_Resource": return rs.resources[o.name]?.isStockpiled == true ? nil : .resource
                case "Gold_Per_Turn": return .goldPerTurn
                case "Agreement" where o.name == "Open Borders": return .openBorders
                case "Treaty" where o.name == "Research Agreement": return .researchAgreement
                case "Treaty" where o.name == "Defensive Pact": return .defensivePact
                default: return nil
                }
            }
            func sameOffers(_ x: [ImpOffer], _ y: [ImpOffer]) -> Bool {
                guard x.count == y.count else { return false }
                var rest = y
                for o in x {
                    guard let k = rest.firstIndex(where: { $0.type == o.type && $0.name == o.name && $0.amount == o.amount }) else { return false }
                    rest.remove(at: k)
                }
                return true
            }
            var done: Set<[Int]> = []
            for entry in importedTrades {
                let a = entry.me, b = entry.other
                guard !done.contains([min(a, b), max(a, b)]) else { continue }
                done.insert([min(a, b), max(a, b)])
                let listA: [ImpTrade] = entry.trades.map { (offers($0["ourOffers"]), offers($0["theirOffers"])) }
                let listB: [ImpTrade] = (importedTrades.first { $0.me == b && $0.other == a }?.trades ?? []).map { (offers($0["ourOffers"]), offers($0["theirOffers"])) }
                /// One trade: `tA` is a's copy, `tB` b's copy (either may be missing).
                func makeDeals(_ tA: ImpTrade?, _ tB: ImpTrade?, _ iA: Int, _ iB: Int) {
                    let tradeId = state.newId()
                    // EVLOG: each side's copy as Unciv's EvLog.tradeSummary prints it when that side drops it
                    if EvLog.on {
                        for (civ, other, copy, index) in [(a, b, tA, iA), (b, a, tB, iB)] {
                            guard let t = copy else { continue }
                            let all = t.ours + t.theirs
                            let kind = all.contains { kindOf($0) != nil && $0.duration >= 0 } ? 0 : all.contains { $0.name == "Peace Treaty" } ? 1 : 2
                            EvLog.importedTrades.append((civ, other, index, tradeId, GameState.evJoin(all.map(\.name)), kind))
                        }
                    }
                    // The whole trade, which nextTurnTrades reads for a peace treaty bought with gold per turn: its Peace
                    // Treaty runs out silently while the gold goes on and is announced with it (TradeLogic.nextTurnTrades)
                    func offerJSON(_ list: [ImpOffer]) -> [[String: Any]] { list.map { ["type": $0.type, "name": $0.name, "amount": $0.amount, "duration": $0.duration] } }
                    importedRecords.append((tradeId, a, b, offerJSON(tA?.ours ?? tB?.theirs ?? []), offerJSON(tA?.theirs ?? tB?.ours ?? []), tA == nil, tB == nil))
                    // Deal.tradeContent: the whole trade (immediate offers too), civ offers named by our nation as ours
                    // are (GameState.tradeContent), a city by its Unciv id - what Trade.equalTrade compares
                    var content: [TradeOfferContent] = []
                    for (giver, list) in [(a, tA?.ours ?? tB?.theirs ?? []), (b, tA?.theirs ?? tB?.ours ?? [])] {
                        for o in list {
                            var name = o.name
                            if ["Introduction", "WarDeclaration", "PeaceProposal"].contains(o.type), let id = civIdByKey[o.name],
                               let nation = state.civs.first(where: { $0.id == id })?.nation { name = nation }
                            content.append(TradeOfferContent(giver: giver, type: o.type, name: name, amount: o.amount))
                        }
                    }
                    // (giver, receiver, a's copy of the giver's offers, b's copy of them)
                    for (giver, receiver, aList, bList) in [(a, b, tA?.ours, tB?.theirs), (b, a, tA?.theirs, tB?.ours)] {
                        var bRest = bList ?? []
                        for o in aList ?? bList ?? [] {
                            guard let kind = kindOf(o), o.duration >= 0 else { continue }
                            var aDur: Int? = nil, bDur: Int? = nil
                            if aList != nil {
                                aDur = o.duration
                                if let k = bRest.firstIndex(where: { $0.type == o.type && $0.name == o.name && $0.amount == o.amount }) { bDur = bRest[k].duration; bRest.remove(at: k) }
                            } else { bDur = o.duration }
                            let giverDur = giver == a ? aDur : bDur, receiverDur = giver == a ? bDur : aDur
                            var deal = Deal(id: state.newId(), kind: kind, from: giver, to: receiver, resource: kind == .resource ? o.name : nil, turnsLeft: max(giverDur ?? 0, receiverDur ?? 0))
                            deal.amount = kind == .openBorders ? 0 : o.amount
                            deal.tradeId = tradeId
                            deal.tradeContent = content
                            if let g = giverDur { deal.fromLeft = g } else { deal.fromLeft = 0; deal.fromGone = true }
                            if let r = receiverDur { deal.toLeft = r } else { deal.toLeft = 0; deal.toGone = true }
                            state.deals.append(deal)
                        }
                    }
                }
                var usedB = Array(repeating: false, count: listB.count)
                var nextB = 0
                for (iA, tA) in listA.enumerated() {
                    var match: Int? = nil
                    for k in nextB..<max(nextB, listB.count) where !usedB[k] && sameOffers(listB[k].ours, tA.theirs) && sameOffers(listB[k].theirs, tA.ours) { match = k; break }
                    if let m = match { usedB[m] = true; nextB = m + 1; makeDeals(tA, listB[m], iA, m) } else { makeDeals(tA, nil, iA, -1) }
                }
                for (k, tB) in listB.enumerated() where !usedB[k] { makeDeals(nil, tB, -1, k) }
            }
            state.deals.removeAll { $0.fromGone && $0.toGone }
        }
        // Unciv keeps a demand and a Declaration of Friendship waiting for their receiver as popupAlerts, answered in
        // NextTurnAutomation.respondToPopupAlerts; ours answers `pendingDemands` / `pendingOffers`, so the ones in the
        // save become those, in the alerts' order (a demand refused on the first turn was simply never made). A human
        // is offered friendship by the alert alone, as in our game (DiplomacyAutomation.offerDeclarationOfFriendship,
        // GameController.declareFriendship): its popup answers it, and an automated turn answers it from popupAlerts.
        for cj in civsJSON {
            let key = (cj["civID"] as? String) ?? (cj["civName"] as? String) ?? ""
            guard let toId = civIdByKey[key] else { continue }
            for a in (cj["popupAlerts"] as? [[String: Any]]) ?? [] {
                guard let t = (a["type"] as? String).flatMap({ AlertType(rawValue: $0) }), let fromId = ((a["value"] as? String).flatMap { civIdByKey[$0] }) else { continue }
                if let demand = Demand.allCases.first(where: { $0.demandAlert == t }) {
                    state.pendingDemands.append(DemandRequest(id: state.newId(), from: fromId, to: toId, demand: demand))
                } else if t == .DeclarationOfFriendship && state.civ(toId)?.isPlayer != true {
                    var offer = TradeOffer(id: state.newId(), from: fromId, to: toId, turnCreated: state.turn)
                    offer.give.friendship = true; offer.want.friendship = true
                    state.pendingOffers.append(offer)
                }
            }
        }
        // Unciv GameInfo.setTransients: every DiplomacyManager's updateHasOpenBorders
        state.updateAllHasOpenBorders()

        // Tiles
        var presentIndices: Set<Int> = []
        var order: [Int] = []
        for (i, t) in tileList.enumerated() {
            let (x, y) = ucoords[i]
            let o = frame.ours(x: x, y: y)
            let c = HexCoord.fromOffset(col: o.col, row: o.row)
            guard let idx = map.index(of: c) else { continue }
            presentIndices.insert(idx)
            order.append(idx)
            var tile = map.tiles[idx]
            tile.baseTerrain = (t["baseTerrain"] as? String) ?? "Ocean"
            tile.features = ((t["terrainFeatures"] as? [String]) ?? []).filter { rs.terrains[$0] != nil }
            tile.naturalWonder = t["naturalWonder"] as? String
            tile.resource = (t["resource"] as? String).flatMap { rs.resources[$0] != nil ? $0 : nil }
            tile.resourceAmount = (t["resourceAmount"] as? Int) ?? 0
            tile.continent = (t["continent"] as? Int) ?? -1   // Unciv Tile.continent (Kotlin default -1, omitted by the writer)
            tile.improvement = (t["improvement"] as? String).flatMap { rs.improvements[$0] != nil || $0 == Names.barbarianCamp || $0 == Names.ancientRuins ? $0 : nil }
            tile.pillaged = (t["improvementIsPillaged"] as? Bool) ?? false
            tile.roadPillaged = (t["roadIsPillaged"] as? Bool) ?? false
            let road = (t["roadStatus"] as? String) ?? "None"
            tile.roads = road != "None"; tile.railroad = road == "Railroad"
            if let qs = t["improvementQueue"] as? [[String: Any]] {   // Unciv Tile.improvementQueue: the work in progress, then the queued improvement
                if let q = qs.first, let imp = q["improvement"] as? String { tile.improvementInProgress = imp; tile.improvementTurnsLeft = (q["turnsToImprovement"] as? Int) ?? 0 }
                if qs.count > 1, let imp = qs[1]["improvement"] as? String { tile.queuedImprovement = imp; tile.queuedImprovementTurns = (qs[1]["turnsToImprovement"] as? Int) ?? 0 }
            }
            tile.roadOwner = (t["roadOwner"] as? String).flatMap { $0.isEmpty ? nil : civIdByKey[$0] }
            if let explored = t["exploredBy"] as? [String] {
                for k in explored { if let id = civIdByKey[k], let ci = state.civIndex(id) { state.civs[ci].explored.insert(c) } }
                tile.exploredBy = explored.compactMap { civIdByKey[$0] }   // the HashSet refilled in file order (Tile.exploredBy)
            }
            // Unciv TileHistory: {"turn": [owningCivName, "N"/"R"/"C"]}
            if let hist = t["history"] as? [String: Any] {
                for (k, v) in hist { if let turnKey = Int(k).map({ $0 + 1 }), let arr = v as? [Any] {   // Unciv keys by gameInfo.turns (zero-based)
                    let owner = (arr.first as? String).flatMap { $0.isEmpty ? nil : civIdByKey[$0] }; tile.history[turnKey] = TileHistoryEntry(owner: owner, center: arr.count > 1 ? (arr[1] as? String ?? "N") : "N") } }
            }
            map.tiles[idx] = tile
        }
        // Unciv's tileMap has no entry outside a hexagonal map's radius. Ours is a rectangle, so the cells the save
        // never mentions are not tiles at all - without this they stayed as Ocean and answered `contains` with yes,
        // and a settler counted them when scoring where to explore.
        map.missing = Set(map.tiles.indices).subtracting(presentIndices)
        // Unciv keeps the tiles in the order the file lists them and iterates `tileMap.values` in that order.
        // Ours are a rectangle in row-major order, which is a different sequence entirely.
        map.uncivOrder = order
        map.buildNeighborTable()   // `missing` just changed what `contains` answers
        // Rivers: with the mirrored frame Unciv bottom / bottom-left / bottom-right are our S / SW / SE edges.
        for (i, t) in tileList.enumerated() {
            let (x, y) = ucoords[i]; let o = frame.ours(x: x, y: y); let c = HexCoord.fromOffset(col: o.col, row: o.row)
            if (t["hasBottomRiver"] as? Bool) == true { map.setRiver(c, dir: HexCoord.dirS) }
            if (t["hasBottomLeftRiver"] as? Bool) == true { map.setRiver(c, dir: HexCoord.dirSW) }
            if (t["hasBottomRightRiver"] as? Bool) == true { map.setRiver(c, dir: HexCoord.dirSE) }
        }
        for i in map.tiles.indices { let c = map.tiles[i].coord; map.tiles[i].riverAdjacent = (0..<6).contains { d in map.hasRiver(between: c, c.neighbor(d)) } }
        state.map = map
        state.map.resetCoastAdjacency()   // Unciv loads fresh Tile objects: no lazy has been read yet

        // Cities
        var cityIdByKey: [String: Int] = [:]
        var pendingFreeBuildings: [String: [String]] = [:]   // Unciv keys these by the receiving city's id
        for (civIndexInSave, cj) in civsJSON.enumerated() {
            let key = (cj["civID"] as? String) ?? (cj["civName"] as? String) ?? ""
            guard let civId = civIdByKey[key] else { continue }
            for (cityIndexInSave, city) in ((cj["cities"] as? [[String: Any]]) ?? []).enumerated() {
                let (x, y) = pos(city["location"]); let o = frame.ours(x: x, y: y)
                let coord = HexCoord.fromOffset(col: o.col, row: o.row)
                guard state.map.contains(coord) else { continue }
                var c = City(id: state.newId(), civId: civId, name: (city["name"] as? String) ?? "City", coord: coord)
                if let k = city["id"] as? String { cityIdByKey[k] = c.id; c.uncivId = k }   // Unciv City.id: the hash input for every city-scoped roll
                if let pop = city["population"] as? [String: Any] {
                    c.population = max(1, (pop["population"] as? Int) ?? 1)
                    c.foodStored = Double((pop["foodStored"] as? NSNumber)?.doubleValue ?? 0)
                    if let spec = pop["specialistAllocations"] as? [String: Any] {
                        // one key at a time, in the file's order - the Counter order (see specialistKeyOrders)
                        let fileOrder = importSpecialistOrders["\(civIndexInSave):\(cityIndexInSave)"] ?? []
                        c.specialists = [:]
                        for k in fileOrder + spec.keys.filter({ !fileOrder.contains($0) }).sorted() {
                            if let v = spec[k] { c.specialists[k] = (v as? NSNumber)?.intValue ?? 0 }
                        }
                    }
                }
                if let cc = city["cityConstructions"] as? [String: Any] {
                    // Unciv reads builtBuildings into a new HashSet<String> (CityConstructions.kt:96) and setTransients builds
                    // builtBuildingObjects walking it (CityConstructions.kt:318), the order getBuiltBuildings() keeps. A save
                    // lists the set in the walk of the table it had when written, which a city that lost buildings keeps
                    // larger than a fresh set grows: large12's Kaupang, French since its capture, was saved in a table of 64
                    // and read back into one of 32, and the 34% rolls of its next capture (CityConquestFunctions.kt:61-73)
                    // fell on other buildings - ours kept the Aqueduct and the Public School, Unciv the Cathedral and the
                    // Library, and Inca bought a second Cathedral two turns later. The table is sized by every name read,
                    // before the ones the ruleset lacks are dropped.
                    let savedBuildings = (cc["builtBuildings"] as? [String]) ?? []
                    var seenBuildings = Set<String>()
                    c.buildings = javaHashMapOrder(savedBuildings.filter { seenBuildings.insert($0).inserted }).filter { rs.buildings[$0] != nil }
                    // Unciv CityConstructions.freeBuildingsProvidedFromThisCity: keyed by the city that receives
                    // the building. A free building pays no maintenance, and dropping it charged for it.
                    if let provided = cc["freeBuildingsProvidedFromThisCity"] as? [String: Any] {
                        for (receiverKey, v) in provided {
                            let names: [String] = ((v as? [Any]) ?? []).compactMap { ($0 as? String) ?? (($0 as? [String: Any])?["value"] as? String) }
                            pendingFreeBuildings[receiverKey, default: []] += names.filter { rs.buildings[$0] != nil }
                        }
                    }
                    let queue = (cc["constructionQueue"] as? [String]) ?? []
                    func production(_ n: String) -> Production? { if rs.units[n] != nil { return .unit(n) }; if rs.buildings[n] != nil { return .building(n) }; return nil }
                    if let first = queue.first {
                        if let p = production(first) { c.currentProduction = p } else if City.perpetualConstructions.contains(first) { c.convertProductionTo = first }   // Unciv PerpetualConstruction; "Nothing" is Idle
                    }
                    c.productionQueue = queue.dropFirst().compactMap(production)
                    // a perpetual behind real entries is the queue's trailing one (Unciv addToQueue keeps it last)
                    if c.currentProduction != nil, let last = queue.last, City.perpetualConstructions.contains(last) { c.convertProductionTo = last }
                    if let prog = cc["inProgressConstructions"] as? [String: Any] {
                        // every entry, "X":0 too (Unciv's HashMap holds what the file has: a construction that got no production)
                        for (k, v) in prog { if let n = v as? NSNumber { c.inProgressConstructions[k] = n.intValue } }
                        // the HashMap refilled in file order
                        c.inProgressOrder = (importInProgressOrders["\(civIndexInSave):\(cityIndexInSave)"] ?? []).filter { prog[$0] is NSNumber }
                        if let cur = c.currentProduction, let v = c.inProgressConstructions.removeValue(forKey: cur.name) { c.productionStored = Double(v); c.workDoneOn = cur.name }
                    }
                    if let o = cc["productionOverflow"] as? NSNumber { c.productionOverflow = o.intValue }
                    if let userSet = cc["currentConstructionIsUserSet"] as? Bool { c.currentConstructionIsUserSet = userSet }   // Unciv CityConstructions.currentConstructionIsUserSet
                }
                if let exp = city["expansion"] as? [String: Any], let v = exp["cultureStored"] as? NSNumber { c.expansionCulture = v.doubleValue }
                c.health = (city["health"] as? Int) ?? 200
                c.isPuppet = (city["isPuppet"] as? Bool) ?? false
                c.connectedToCapital = (city["connectedToCapitalStatus"] as? Bool) ?? false   // Unciv City.connectedToCapitalStatus
                c.razing = (city["isBeingRazed"] as? Bool) ?? false
                c.acquiredTurn = (city["turnAcquired"] as? Int) ?? 0
                c.demandedResource = (city["demandedResource"] as? String) ?? ""
                c.isOriginalCapital = (city["isOriginalCapital"] as? Bool) ?? false
                c.avoidGrowth = (city["avoidGrowth"] as? Bool) ?? false
                c.manualSpecialists = (city["manualSpecialists"] as? Bool) ?? false
                let disabled = (city["disabledConstructions"] as? [String]) ?? (city["manualBuildingsDisabled"] as? [String]) ?? []
                c.disabledConstructions = Set(disabled); c.disabledConstructionsOrder = disabled   // Unciv City.disabledConstructions, read in file order
                c.shouldReassignPopulation = (city["shouldReassignPopulation"] as? Bool) ?? false
                // Unciv City.resourceStockpiles (City.kt:101), a Counter: the stockpiled resources a city keeps itself
                // (`isCityWide`, City.gainStockpiledResource :317), read by CityResources.getAvailableResourceAmount (:88).
                // Counter.read takes a number or {"value": n} and drops a 0 (Counter.put)
                c.resourceStockpiles = ((city["resourceStockpiles"] as? [String: Any]) ?? [:])
                    .compactMapValues { (($0 as? NSNumber) ?? (($0 as? [String: Any])?["value"] as? NSNumber))?.intValue }.filter { $0.value != 0 }
                if let focus = city["cityAIFocus"] as? String { c.cityFocus = focus }
                c.hasSoldBuildingThisTurn = (city["hasSoldBuildingThisTurn"] as? Bool) ?? false
                c.attackedThisTurn = (city["attackedThisTurn"] as? Bool) ?? false   // Unciv City.attackedThisTurn
                for (k, v) in (city["unitToPromotions"] as? [String: Any]) ?? [:] { if let pj = v as? [String: Any] { c.defaultPromotions[k] = SavedUnitPromotions(promotions: ((pj["promotions"] as? [String]) ?? []).filter { rs.promotions[$0] != nil }, xp: (pj["XP"] as? Int) ?? 0, numberOfPromotions: (pj["numberOfPromotions"] as? Int) ?? 0) } }   // Unciv City.unitToPromotions: a UnitPromotions (XP, promotions, numberOfPromotions; json leaves zeros out)
                for (k, v) in (city["unitShouldUseSavedPromotion"] as? [String: Any]) ?? [:] { if (v as? Bool) == true { c.useDefaultPromotions.insert(k) } }
                // Unciv foundingCiv "" (a city-state won by Diplomatic Marriage - the json leaves the default out) or
                // a name no civ carries is no founder at all: -1, as marrying sets it; `civName == foundingCiv` fails.
                if let f = city["foundingCiv"] as? String, let id = civIdByKey[f] { c.originalOwner = id } else { c.originalOwner = -1 }
                // Unciv City.previousOwner (a civID, "" by default): CityConquestFunctions reads it for a city retaken in resistance
                c.previousOwner = (city["previousOwner"] as? String).flatMap { $0.isEmpty ? nil : civIdByKey[$0] } ?? -1
                if let flags = city["flagsCountdown"] as? [String: Any] {
                    c.resistanceTurns = (flags["Resistance"] as? NSNumber)?.intValue ?? 0
                    c.wltkdTurns = (flags["WeLoveTheKing"] as? NSNumber)?.intValue ?? 0
                    c.resourceDemandCooldown = (flags["ResourceDemand"] as? NSNumber)?.intValue ?? -1
                }
                if let rel = city["religion"] as? [String: Any] {
                    let adopted = (rel["religionsAtSomePointAdopted"] as? [String]) ?? []
                    c.religionsAtSomePointAdopted = Set(adopted); c.religionsAdoptedOrder = adopted   // read in file order (the walk)
                    // Unciv CityReligionManager.isBlockedHolyCity: ours keeps a blocked holy city as holyCityOf set, isHolyCity false
                    if let holy = rel["religionThisIsTheHolyCityOf"] as? String { c.holyCityOf = holy; c.isHolyCity = !((rel["isBlockedHolyCity"] as? Bool) ?? false) }
                    if let pressures = rel["pressures"] as? [String: Any] {
                        // one key at a time, in the file's order - the Counter order (see pressureKeyOrders)
                        let fileOrder = importPressureOrders["\(civIndexInSave):\(cityIndexInSave)"] ?? []
                        c.religionPressure = [:]
                        for k in fileOrder + pressures.keys.filter({ !fileOrder.contains($0) }).sorted() {
                            if let v = pressures[k] { c.religionPressure[k] = (v as? NSNumber)?.doubleValue ?? 0 }
                        }
                    }
                }
                // Unciv CityReligionManager's constructor runs clearAllPressures (`pressures.add(noReligionName, 100)`), and
                // libGDX writes a field only when it differs from a new instance's: a city still at {noReligionName: 100} -
                // one citizen, no religion ever pressed on it - has no `pressures` in the save (no `religion` at all when
                // nothing else differs either), and Unciv reads it back as that default (scen nations, Brussels: the SX dump
                // had Unciv's 100 and our nothing)
                if (city["religion"] as? [String: Any])?["pressures"] == nil { c.religionPressure = [noReligionName: 100] }
                for tp in (city["tiles"] as? [[String: Any]]) ?? [] {
                    let (tx, ty) = pos(tp); let to = frame.ours(x: tx, y: ty); let tc = HexCoord.fromOffset(col: to.col, row: to.row)
                    // The save's array is the order Unciv's own HashSet walked when it was written.
                    if state.map.contains(tc) { c.addTile(tc); state.map[tc]?.ownerCivId = civId }
                }
                c.addTile(coord); state.map[coord]?.ownerCivId = civId; state.map[coord]?.cityId = c.id
                for tp in (city["workedTiles"] as? [[String: Any]]) ?? [] {
                    let (tx, ty) = pos(tp); let to = frame.ours(x: tx, y: ty); let tc = HexCoord.fromOffset(col: to.col, row: to.row)
                    // Unciv: a city may work a tile owned by another of our cities, so do not require ownership.
                    c.workedTiles.append(tc); state.map[tc]?.workingCityId = c.id
                }
                for tp in (city["lockedTiles"] as? [[String: Any]]) ?? [] {
                    let (tx, ty) = pos(tp); let to = frame.ours(x: tx, y: ty); c.lockedTiles.insert(HexCoord.fromOffset(col: to.col, row: to.row))
                }
                if c.isCapital, let ci = state.civIndex(civId) { state.civs[ci].capitalCityId = c.id }
                state.cities.append(c)
                // The save writes each civ's cities in ITS list order, so reading them back in file order
                // rebuilds `Civilization.cities` exactly.
                if let ci = state.civIndex(civId) { state.civs[ci].cityIds.append(c.id) }
            }
        }
        // Unciv keeps no working city on a tile: Tile.getWorkingCity() is `owningCity` if it works the tile, else the first
        // other city of the tile's OWNER that does (Tile.kt:460-464), and nothing on an unowned tile. A save may list one
        // tile in two cities' workedTiles - a city traded away (TradeLogic, City.moveToCiv) keeps its tiles that another
        // city of the old owner worked in that city's list until its unassignExtraPopulation - and the last city read
        // here took the tile, so the traded city lost three of its worked tiles at its first end of turn.
        var owningCity: [HexCoord: Int] = [:]
        for c in state.cities { for t in c.tiles { owningCity[t] = c.id } }
        for c in state.cities { for t in c.workedTiles { state.map[t]?.workingCityId = nil } }
        for (t, oc) in owningCity {
            guard let owner = state.city(oc), let ci = state.civIndex(owner.civId) else { continue }
            if owner.workedTiles.contains(t) { state.map[t]?.workingCityId = oc; continue }
            state.map[t]?.workingCityId = state.civs[ci].cityIds.first { $0 != oc && state.city($0)?.workedTiles.contains(t) == true }
        }
        // The free buildings are keyed by the receiving city, which may be read before that city exists.
        for (receiverKey, names) in pendingFreeBuildings {
            guard let cityId = cityIdByKey[receiverKey], let idx = state.cities.firstIndex(where: { $0.id == cityId }) else { continue }
            for n in names where !state.cities[idx].freeBuildingsProvidedFromThisCity.contains(n) { state.cities[idx].freeBuildingsProvidedFromThisCity.append(n) }
        }
        for (name, v) in (root["internationalProjects"] as? [String: Any]) ?? [:] {
            guard let d = v as? [String: Any] else { continue }
            var p = InternationalProject(name: name)
            for (key, n) in (d["contributions"] as? [String: Any]) ?? [:] { if let id = civIdByKey[key], let n = (n as? NSNumber)?.intValue { p.contributions[id] = n } }
            p.isClaimed = (d["isClaimed"] as? Bool) ?? false
            if !p.contributions.isEmpty || p.isClaimed { state.internationalProjects[name] = p }
        }
        // ReligionManager.foundingCityId: the holy city foundReligion picks (`civInfo.cities.first { it.id == foundingCityId }`)
        for (civId, k) in pendingFoundingCityKeys { if let ci = state.civIndex(civId), let cityId = cityIdByKey[k] { state.civs[ci].foundingCityId = cityId } }
        // Unciv CivConstructions.freeBuildings / freeStatBuildingsProvided / freeSpecificBuildingsProvided, all keyed by
        // city id. The first stays on the civ - never cleared, and read through the city's CURRENT owner
        // (freeBuildingNames), so a city another civ holds does not see it; the other two remember which cities have
        // been served, so a Legalism or Tradition city is not handed a second building after the load.
        for cj in civsJSON {
            let key = (cj["civID"] as? String) ?? (cj["civName"] as? String) ?? ""
            guard let civId = civIdByKey[key], let cv = state.civIndex(civId), let cc = cj["civConstructions"] as? [String: Any] else { continue }
            func names(_ v: Any) -> [String] { ((v as? [Any]) ?? []).compactMap { ($0 as? String) ?? (($0 as? [String: Any])?["value"] as? String) } }
            for (cityKey, v) in (cc["freeBuildings"] as? [String: Any]) ?? [:] {
                guard let cityId = cityIdByKey[cityKey] else { continue }
                let list = names(v).filter { rs.buildings[$0] != nil }
                state.civs[cv].freeBuildingsOfCities[cityId] = list
            }
            for (stat, v) in (cc["freeStatBuildingsProvided"] as? [String: Any]) ?? [:] { state.civs[cv].freeStatBuildingsProvided[stat] = names(v).compactMap { cityIdByKey[$0] } }
            for (b, v) in (cc["freeSpecificBuildingsProvided"] as? [String: Any]) ?? [:] { state.civs[cv].freeSpecificBuildingsProvided[b] = names(v).compactMap { cityIdByKey[$0] } }
        }
        // Unciv Civilization.proximity is saved with the game and only recomputed when a city is founded, destroyed
        // or changes hands.
        for cj in civsJSON {
            let key = (cj["civID"] as? String) ?? (cj["civName"] as? String) ?? ""
            guard let civId = civIdByKey[key], let cv = state.civIndex(civId), let prox = cj["proximity"] as? [String: Any] else { continue }
            let levels: [String: Proximity] = ["None": .none, "Neighbors": .neighbors, "Close": .close, "Far": .far, "Distant": .distant]
            for (other, v) in prox { if let oid = civIdByKey[other], let level = (v as? String).flatMap({ levels[$0] }) { state.civs[cv].proximityTo[oid] = level.rawValue } }
        }
        for ci in state.civs.indices { for si in state.civs[ci].spies.indices { if let c = pendingSpyCoords[state.civs[ci].spies[si].id] { state.civs[ci].spies[si].cityId = state.city(at: c)?.id } } }
        for ci in state.civs.indices where state.civs[ci].holyCityId == nil { if let rn = state.civs[ci].religionName, let hc = state.cities.first(where: { $0.holyCityOf == rn }) { state.civs[ci].holyCityId = hc.id } }

        // Units live on tiles in Unciv saves.
        var unitIdByUncivId: [Int: Int] = [:]   // MapUnit.id → ours, for an Event alert's `unitId=`
        // Unciv's unit ids are kept: MapUnit.id as saved, GameInfo.lastUnitId as saved, and BackwardCompatibility.ensureUnitIds
        // (BackwardCompatibility.kt:245-250): ensureLastUnitId rebuilds a 0 from the map's largest id (GameInfo.kt:228-233),
        // then a unit without an id (Constants.NO_ID, -1) takes getNextUnitId, in tile order
        func tileUnitJSONs(_ t: [String: Any]) -> [[String: Any]] {
            var out: [[String: Any]] = []
            if let u = t["militaryUnit"] as? [String: Any] { out.append(u) }
            if let u = t["civilianUnit"] as? [String: Any] { out.append(u) }
            return out + ((t["airUnits"] as? [[String: Any]]) ?? [])
        }
        state.lastUnitId = (root["lastUnitId"] as? NSNumber)?.intValue ?? 0
        if state.lastUnitId == 0 { state.lastUnitId = max(0, tileList.flatMap(tileUnitJSONs).compactMap { ($0["id"] as? NSNumber)?.intValue }.max() ?? 0) }
        for (i, t) in tileList.enumerated() {
            let (x, y) = ucoords[i]; let o = frame.ours(x: x, y: y); let coord = HexCoord.fromOffset(col: o.col, row: o.row)
            for uj in tileUnitJSONs(t) {
                let uncivId = (uj["id"] as? NSNumber)?.intValue ?? -1
                let id = uncivId == -1 ? state.newUnitId() : uncivId
                guard let name = uj["name"] as? String, rs.units[name] != nil, let owner = uj["owner"] as? String, let civId = civIdByKey[owner] else { continue }
                var u = Unit(id: id, civId: civId, name: name, coord: coord, movementLeft: Double((uj["currentMovement"] as? NSNumber)?.doubleValue ?? 0))
                u.health = (uj["health"] as? Int) ?? 100
                u.originalCiv = (uj["originalOwner"] as? String).flatMap { civIdByKey[$0] } ?? civId
                // Unciv writes no "promotions" object for a unit that has none: zero promotions taken. Left nil, the
                // legacy count ran and a unit upgraded into free promotions (Formation I) was valued as promoted.
                u.numberOfPromotions = 0
                if let promo = uj["promotions"] as? [String: Any] {
                    u.promotions = ((promo["promotions"] as? [String]) ?? []).filter { rs.promotions[$0] != nil }
                    u.xp = (promo["XP"] as? Int) ?? 0; u.spentPromotionXP = 0; u.numberOfPromotions = (promo["numberOfPromotions"] as? Int) ?? 0   // Unciv stores the XP still available
                }
                u.turnsFortified = (uj["turnsFortified"] as? Int) ?? 0
                if let sm = uj["statusMap"] as? [String: Any] { for (k, v) in sm { if let d = v as? [String: Any], rs.promotions[k] != nil { u.statuses[k] = (d["turnsLeft"] as? Int) ?? 1 } } }
                u.attacksThisTurn = (uj["attacksThisTurn"] as? Int) ?? 0
                u.due = (uj["due"] as? Bool) ?? true
                // Unciv MapUnit.movementMemories / mostRecentMoveType (movement arrows)
                if let mm = uj["movementMemories"] as? [[String: Any]] {
                    u.movementMemories = mm.map { m in let (mx, my) = pos(m["position"]); let mo = frame.ours(x: mx, y: my); return MovementMemory(coord: HexCoord.fromOffset(col: mo.col, row: mo.row), type: (m["type"] as? String) ?? "UnitMoved") }
                }
                u.mostRecentMoveType = (uj["mostRecentMoveType"] as? String) ?? "UnitMoved"
                // Unciv MapUnit.attacksSinceTurnStart (attack arrows)
                if let atk = uj["attacksSinceTurnStart"] as? [Any] {
                    u.attacksSinceTurnStart = atk.map { a in let (ax, ay) = pos(a); let ao = frame.ours(x: ax, y: ay); return HexCoord.fromOffset(col: ao.col, row: ao.row) }
                }
                u.religion = uj["religion"] as? String
                u.isTransported = (uj["isTransported"] as? Bool) ?? false
                u.religiousStrengthLost = (uj["religiousStrengthLost"] as? Int) ?? 0
                if let n = uj["instanceName"] as? String, !n.isEmpty { u.customName = n }
                if let dj = uj["automatedRoadConnectionDestination"] as? [String: Any] { let (dx, dy) = pos(dj); let dmo = frame.ours(x: dx, y: dy); u.order = .connectRoad(HexCoord.fromOffset(col: dmo.col, row: dmo.row)) }   // Unciv MapUnit.automatedRoadConnectionDestination
                let action = (uj["action"] as? String) ?? ""
                // Unciv MapUnit.setTransients: a legacy action "Automate" becomes `automated = true`
                let automated = ((uj["automated"] as? Bool) ?? false) || action == "Automate"
                if action.hasPrefix("Fortify") { u.order = action.contains("until healed") ? .fortifyUntilHealed : .fortify }
                else if action.hasPrefix("Sleep") { u.order = action.contains("until healed") ? .sleepUntilHealed : .sleep }
                else if action.lowercased().hasPrefix("explore") { u.order = .explore }
                else if action == "Set up" || action == "Set Up" { u.isSetUp = true }   // Unciv UnitActionType.SetUp "Set up" (ours once wrote "Set Up")
                else if action == "Guard" { u.order = .guardPost }
                if let esc = uj["escorting"] as? Bool { u.escorting = esc }
                if action.hasPrefix("moveTo") {
                    let nums = action.dropFirst(6).split(whereSeparator: { !"-0123456789".contains($0) }).compactMap { Int($0) }
                    if nums.count == 2 { let mo = frame.ours(x: nums[0], y: nums[1]); u.order = .moveTo(HexCoord.fromOffset(col: mo.col, row: mo.row)) }
                }
                // Unciv MapUnit.doAction: `if (isAutomated()) UnitAutomation.automateUnitMoves(this)` for every kind of
                // unit - a military unit, a Work Boat or a great person automates too, it does not explore
                u.automated = automated   // its own field beside the action: an automated unit may be fortified, asleep or moving
                // Unciv UnitActionModifiers.usagesLeft = getMaxUsages - abilityToTimesUsed: the "<[n] times>" plus every
                // "<[n] additional time(s)>" the unit's promotions add (RekMOD Missionary Zeal, Devout). A unit that never
                // used its action has no abilityToTimesUsed in the file, and still has all its uses - ours loaded it with
                // none, and the promotions' extra uses were left out of a used one.
                if let def = rs.units[name] {
                    let charges = (uj["abilityToTimesUsed"] as? [String: Any]) ?? [:]
                    u.abilityToTimesUsed = charges.compactMapValues { ($0 as? NSNumber)?.intValue }
                    let used = u.abilityToTimesUsed["Can Spread Religion"] ?? charges.values.compactMap { ($0 as? NSNumber)?.intValue }.reduce(0, +)
                    let base = def.spreadCharges > 0 ? def.spreadCharges : (def.uniqueObjects.first { $0.pattern == "Can [] [] times" }?.int(1) ?? 0)
                    let extra = def.spreadCharges > 0 ? u.promotions.compactMap { rs.promotions[$0] }.flatMap(\.uniqueObjects)
                        .filter { $0.pattern == "Can Spread Religion" }.reduce(0) { $0 + ($1.conditional("[] additional time(s)")?.int(0) ?? 0) } : 0
                    if base > 0 { u.charges = max(0, base + extra - used) }
                }
                if uncivId != -1 { unitIdByUncivId[uncivId] = u.id }
                state.units.append(u)
            }
        }
        // The popup alerts were read with Unciv's values; ours name civilizations, cities and units by our ids
        for ci in state.civs.indices where !state.civs[ci].popupAlerts.isEmpty {
            let mapped = state.civs[ci].popupAlerts.map { a in
                PopupAlert(type: a.type, value: state.oursAlertValue(type: a.type, value: a.value, civIds: civIdByKey, cityIds: cityIdByKey, unitIds: unitIdByUncivId,
                                                                     tileAt: { x, y in let o = frame.ours(x: x, y: y); return HexCoord.fromOffset(col: o.col, row: o.row) }))
            }
            state.civs[ci].popupAlerts = mapped
        }
        // Unciv Civilization.tradeRequests: WorldScreen.update opens a TradePopup for the first one once no alert is left.
        // Ours keeps each request of a player as a .TradeRequest alert beside the pending offer (DiplomacyAutomation adds
        // it when the AI proposes), and the exporter writes only the tradeRequests - so a loaded request had no alert and
        // the player never saw it (human sweep g8: Aztecs' embassy swap waiting in austria.save, never answered).
        for o in state.pendingOffers where !o.isFriendshipRequest {
            guard let ci = state.civIndex(o.to), state.civs[ci].isPlayer else { continue }
            state.civs[ci].popupAlerts.append(PopupAlert(type: .TradeRequest, value: "\(o.id)"))
        }

        // Barbarian encampments
        if let barb = root["barbarians"] as? [String: Any], let camps = barb["encampments"] as? [[String: Any]] {
            for camp in camps {
                let (x, y) = pos(camp["position"]); let o = frame.ours(x: x, y: y); let coord = HexCoord.fromOffset(col: o.col, row: o.row)
                guard state.map.contains(coord) else { continue }
                // Unciv BarbarianEncampment.destroyed: a destroyed camp stays listed until its 15-turn countdown runs
                // out, blocking new camps within 4 tiles and counting in the encampments hash that seeds placement
                var e = Encampment(position: coord); e.countdown = (camp["countdown"] as? Int) ?? 0; e.spawnedUnits = (camp["spawnedUnits"] as? Int) ?? -1
                e.destroyed = (camp["destroyed"] as? Bool) ?? false
                state.encampments.append(e)
            }
        }
        // Unciv GameStarter.addCivilizations adds the barbarians only `if (!newGameParameters.noBarbarians)`, and a load adds
        // nothing: a game without barbarians has no barbarian civilization at all, so none is made up here either
        if state.barbarianCivId == nil && s.barbarians { var b = Civilization(id: state.newId(), nation: "Barbarians", isPlayer: false); b.isBarbarian = true; state.civs.append(b) }
        // Unciv: barbarians are implicitly at war with everyone (no diplomacy entries).
        if let barb = state.barbarianCivId, let bi = state.civIndex(barb) {
            for i in state.civs.indices where !state.civs[i].isBarbarian && !state.civs[i].isSpectator { state.civs[i].atWarWith.insert(barb); state.civs[bi].atWarWith.insert(state.civs[i].id) }
        }

        // Current player / humans
        let humans = state.civs.filter { $0.isPlayer }
        if humans.isEmpty { var spec = Civilization(id: state.newId(), nation: "Spectator", isPlayer: true); spec.explored = Set(state.map.tiles.map { $0.coord }); spec.techs = Set(rs.techs.keys); state.civs.append(spec) }   // Unciv addCivTechs: a spectator has every tech
        if let cur = root["currentPlayer"] as? String, let curId = civIdByKey[cur], let idx = state.humans.firstIndex(where: { $0.id == curId }) { state.currentHumanIndex = idx }
        if let votes = root["diplomaticVictoryVotesCast"] as? [String: Any] {
            for (voter, chosen) in votes { guard let vid = civIdByKey[voter] else { continue }; state.diplomaticVictoryVotesCast[vid] = (chosen as? String).flatMap { civIdByKey[$0] } ?? -1 }
        }
        state.diplomaticVictoryVotesProcessed = (root["diplomaticVictoryVotesProcessed"] as? Bool) ?? false
        // Unciv GameInfo.historyStartTurn: 0-based like GameInfo.turns, -1 means a save from before replay existed
        if let h = root["historyStartTurn"] as? Int, h >= 0 { state.historyStartTurn = h + 1 }
        else {
            // Unciv BackwardCompatibility.migrateToTileHistory (BackwardCompatibility.kt:237-243, GameInfo.kt:815):
            // every city tile is recorded as taken now, and the replay starts at this turn
            for c in state.cities { for t in c.tiles { state.recordTakeOwnership(t) } }
            state.historyStartTurn = state.uncivTurns + 1
        }
        state.oneMoreTurnMode = (root["oneMoreTurnMode"] as? Bool) ?? false
        state.unitNamesTaken = (root["unitNamesTaken"] as? [String]) ?? []   // Unciv GameInfo.unitNamesTaken, an ArrayList in its order
        // Unciv GameInfo.victoryData (winningCiv is the civ name)
        if let v = root["victoryData"] as? [String: Any], let w = (v["winningCiv"] as? String).flatMap({ civIdByKey[$0] }) {
            state.victoryData = VictoryRecord(winningCiv: w, victoryType: (v["victoryType"] as? String) ?? "", victoryTurn: (v["victoryTurn"] as? Int) ?? state.turn)
        }
        // Unciv DiplomacyManager.trades: every trade the save holds, the immediate offers too, one copy per side (a side
        // that already dropped its copy has none) - the records acceptTrade's recordTrade keeps for a trade made in play
        for p in importedRecords {
            let before = state.tradeRecords.count
            state.recordTrade(id: p.id, ours: p.a, theirs: p.b, ourSide: tradeSideFromJSON(p.aOffers, state: state), theirSide: tradeSideFromJSON(p.bOffers, state: state),
                              ourTail: offerListOrder(p.aOffers), theirTail: offerListOrder(p.bOffers))
            guard state.tradeRecords.count > before else { continue }
            if p.aGone { state.tradeRecords[before].setGone(for: p.a) }
            if p.bGone { state.tradeRecords[before].setGone(for: p.b) }
        }
        state.settings.humanPlayers = max(1, state.humans.count)
        state.settings.playerNation = state.humans.first?.nation ?? state.settings.playerNation
        state.settings.opponentCount = max(0, state.majorCivs.count - state.humans.count)
        // Unciv GameInfo.setTransients: `tileMap.setNeutralTransients()` once civInfo.setTransients has set the
        // owning cities, before updateCivilizationState - each civ's neutralRoads is rebuilt from Tile.roadOwner.
        // The maps were filled key by key in JSONSerialization's order, which is not the file's: what they hold now is known
        // only as a file's - its keys sorted at the export, as before, ahead of anything put from here on
        state.resetJavaInsertionOrders()
        // ... and given the file's order where the text was read (importHashMapOrders): Unciv's loader puts the keys in that
        // order, so inside a bucket they stay as the file has them, ahead of anything put from here on
        let fileOrders = importHashMapOrders
        if !fileOrders.isEmpty {
            func civIdx(_ i: Int) -> Int? {
                guard i < civsJSON.count, let key = (civsJSON[i]["civID"] as? String) ?? (civsJSON[i]["civName"] as? String), let id = civIdByKey[key] else { return nil }
                return state.civIndex(id)
            }
            func ids(_ names: [String]) -> [Int] { names.compactMap { civIdByKey[$0] } }
            for (path, keys) in fileOrders {
                let parts = path.split(separator: "/", maxSplits: 2).map(String.init)
                if path == "votes" { state.votesCastOrder = ids(keys); continue }
                if path == "religions" { state.religionsOrder = keys; continue }
                if path.hasPrefix("c"), let i = Int(parts[0].dropFirst()), let ci = civIdx(i), parts.count >= 2 {
                    switch (parts[1], parts.count > 2 ? parts[2] : nil) {
                    case ("flagsCountdown", nil): state.civs[ci].civFlagsOrder = keys
                    case ("techsInProgress", nil): state.civs[ci].techsInProgressOrder = keys
                    case ("freeStatBuildingsProvided", nil): state.civs[ci].freeStatBuildingsOrder = keys
                    case ("freeSpecificBuildingsProvided", nil): state.civs[ci].freeSpecificBuildingsOrder = keys
                    case ("freeBuildings", nil): state.civs[ci].freeBuildingsOrder = keys.compactMap { cityIdByKey[$0] }
                    case ("unitsKilledFromCiv", nil): state.civs[ci].unitsKilledOrder = ids(keys)
                    case ("unitsToKillForCiv", nil): state.civs[ci].unitsToKillPutOrder = ids(keys)
                    case ("individualQuestCountdown", nil): state.civs[ci].individualQuestCountdownOrder = ids(keys)
                    case ("proximity", nil): state.civs[ci].proximityOrder = ids(keys)
                    case ("unitsKilledFromCiv", let attacker?): if let a = civIdByKey[attacker] { state.civs[ci].unitsKilledInnerOrder[a] = ids(keys) }
                    case ("diplomacy", let other?): if let o = civIdByKey[other] { state.civs[ci].diploFlagsOrder[o] = keys }
                    case ("lastSeenImprovement", nil):
                        state.civs[ci].lastSeenImprovementOrder = keys.compactMap { k in
                            let p = k.trimmingCharacters(in: CharacterSet(charactersIn: "()")).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                            guard p.count == 2 else { return nil }
                            let o = frame.ours(x: Int(p[0]), y: Int(p[1])); return HexCoord.fromOffset(col: o.col, row: o.row)
                        }
                    default: break
                    }
                } else if path.hasPrefix("y"), parts.count == 2 {
                    let ij = parts[0].dropFirst().split(separator: ":").compactMap { Int($0) }
                    guard ij.count == 2, ij[0] < civsJSON.count, let cities = civsJSON[ij[0]]["cities"] as? [[String: Any]], ij[1] < cities.count,
                          let key = cities[ij[1]]["id"] as? String, let id = cityIdByKey[key], let yi = state.cityIndex(id) else { continue }
                    switch parts[1] {
                    case "flagsCountdown": state.cities[yi].flagsOrder = keys
                    case "unitToPromotions": state.cities[yi].defaultPromotionsOrder = keys
                    case "unitShouldUseSavedPromotion": state.cities[yi].useDefaultPromotionsOrder = keys
                    default: break
                    }
                } else if path.hasPrefix("t"), parts.count == 3, let ti = Int(parts[0].dropFirst()), ti < tileList.count {
                    let t = tileList[ti]
                    let uj: [String: Any]? = parts[1].hasPrefix("air") ? Int(parts[1].dropFirst(3)).flatMap { k in (t["airUnits"] as? [[String: Any]]).flatMap { k < $0.count ? $0[k] : nil } } : t[parts[1]] as? [String: Any]
                    guard let uid = (uj?["id"] as? NSNumber)?.intValue, let ui = state.units.firstIndex(where: { $0.id == uid }) else { continue }
                    if parts[2] == "abilityToTimesUsed" { state.units[ui].abilityToTimesUsedOrder = keys } else if parts[2] == "statusMap" { state.units[ui].statusesOrder = keys }
                }
            }
        }
        state.removeMissingModReferences()   // Unciv GameInfo.setTransients (GameInfo.kt:739): what the ruleset no longer has
        state.map.assignMissingDepositAmounts(state.rs)   // GameInfo.setTransients → tileMap.setTransients → setTerrainTransients
        // Unciv setGlobalTransients (4.22.11, #15787): a difficulty or speed name the ruleset does not have no longer
        // throws - difficultyObject / speed fall back to the hardest difficulty / slowest speed (Ruleset.difficulty(_:) /
        // speed(_:)); the stored names stay as saved. Only a ruleset with no entries at all is refused.
        if state.rs.difficulties.isEmpty || state.rs.speeds.isEmpty {
            throw NullPointerException()
        }
        state.setOwningCityTransients()   // civInfo.setTransients → CityExpansionManager.setTransients: setOwningCity per tile
        state.releaseForeignWorkedTiles()  // ...then Civilization.setTransients' "clean 'worked' tiles that are not under the Civ's control"
        state.setNeutralTransients()
        state.invalidateHappiness()
        // Unciv GameInfo.setTransients ends with `updateOurTiles()` / `updateSightAndResources()` per civ,
        // which is where the stored supply gets its first value - inside updateCivilizationState's walk below, civ
        // by civ with the city-states first (the views too: this used to run updateExploration for every civ here).
        // Unciv's isDefeated() is computed (cities, or units for a civ that never held its capital); our isAlive is a
        // stored flag the save does not carry, so a civ destroyed before the save came back alive - still "at war" for
        // its old enemies (settled from turn 260: Japan counted its war with a dead Carthage and built units Unciv did not).
        state.refreshDefeatedFlags()
        // Unciv keeps no record of whose diplomacy managers already turned this round: each side's copy of a trade counts
        // its own ends of turn (DiplomacyTurnManager.nextTurnTrades), and the loaded game goes on from currentPlayer. Ours
        // is read from that position (after refreshDefeatedFlags: a defeated civ's endTurn stops before the managers) -
        // and a treaty read above as `turn + duration` is a round later for those civs: their copy next counts down at
        // their end of turn in the NEXT round, as addPeaceTreaty's `+ 1` has it for a treaty signed after that end.
        state.diplomacyTurnDoneThisRound = state.diplomacyTurnsDoneBeforeCurrentPlayer()
        for civId in state.diplomacyTurnDoneThisRound {
            guard let i = state.civIndex(civId) else { continue }
            for (other, until) in state.civs[i].peaceTreatyUntil { state.civs[i].peaceTreatyUntil[other] = until + 1 }
        }
        // Unciv GameInfo.updateCivilizationState walks the city-states first ("the happiness of major civ depends on
        // it") and, per civ, rebuilds the transient connection map (updateCitiesConnectedToCapital(initialSetup = true))
        // and then every city's happiness list and stats.
        state.setLastEraResourceUsedTransients()   // Civilization.setTransients → cache.setTransients (Civilization.kt:1001)
        state.updateCivilizationState()
        return state
    }


/// The reverse of `tradeSideJSON`: Unciv's offer list back into one side of an Epochs trade.
static func tradeSideFromJSON(_ offers: [[String: Any]], state: GameState) -> TradeSide {
    var side = TradeSide()
    for o in offers {
        let name = (o["name"] as? String) ?? ""
        let amount = (o["amount"] as? Int) ?? 1
        // libGDX Json leaves a field at its default out: TradeOffer() is ("", TradeOfferType.Gold, amount 1, duration -1)
        // (TradeOffer.kt:27), so a flat gold offer is written with no "type" - ours read it as nothing and dropped the gold
        switch (o["type"] as? String) ?? "Gold" {
        case "Gold": side.gold = amount
        case "Gold_Per_Turn": side.goldPerTurn = amount
        case "Strategic_Resource", "Luxury_Resource": side.resources += Array(repeating: name, count: max(1, amount))
        case "Stockpiled_Resource": side.stockpiles[name] = amount
        // Unciv TradeLogic: TradeOffer(city.id, TradeOfferType.City) - the name field carries the city id, not its display name
        case "City": if let c = state.cities.first(where: { !$0.uncivId.isEmpty && $0.uncivId == name }) ?? state.cities.first(where: { "\($0.id)" == name }) ?? state.cities.first(where: { $0.name == name }) { side.cities.append(c.id) }
        case "Introduction": if let c = state.civs.first(where: { $0.nation == name }) { side.introductions.append(c.id) }
        case "PeaceProposal": if let c = state.civs.first(where: { $0.nation == name }) { side.peaceWith.append(c.id) }
        case "WarDeclaration": if let c = state.civs.first(where: { $0.nation == name }) { side.warOns.append(c.id) }
        case "Embassy": side.embassy = true   // Unciv TradeOfferType.Embassy, name Constants.acceptEmbassy
        case "Agreement": if name == "Embassy" { side.embassy = true } else { side.openBorders = true }
        case "Treaty":
            switch name {
            case "Research Agreement": side.researchAgreement = true; side.researchAgreementCost = amount   // Unciv TradeOffer.amount: the cost
            case "Declaration of Friendship": side.friendship = true
            case "Defensive Pact": side.defensivePact = true
            default: side.peace = true
            }
        default: break
        }
    }
    return side
}

/// The class tag Unciv's Json writes on - and its reader needs for - every element of a TradeOffersList
static let tradeOfferClass = "com.unciv.logic.trade.TradeOffer"
/// A TradeOffer as Unciv's Json writes it: libGDX leaves out a field equal to the no-argument object's, TradeOffer() =
/// ("", TradeOfferType.Gold, amount 1, duration -1) (TradeOffer.kt:12,27) - so an agreement or a single resource has no
/// "amount", an immediate offer no "duration", a gold offer no "type"
static func tradeOfferJSON(name: String, type: String, amount: Int, duration: Int) -> [String: Any] {
    var j: [String: Any] = ["class": tradeOfferClass]
    if !name.isEmpty { j["name"] = name }
    if type != "Gold" { j["type"] = type }
    if amount != 1 { j["amount"] = amount }
    if duration != -1 { j["duration"] = duration }
    return j
}

/// A saved TradeOffersList's order (TradeRecord.ourTail, TradeOffer.evTailGive: every offer, in the order it was added) -
/// the names evOfferNames gives them: the offer's name, "Accept Embassy" for an embassy of either spelling.
private static func offerListOrder(_ offers: [[String: Any]]) -> [String] {
    var names: [String] = []
    for o in offers {
        let name = (o["name"] as? String) ?? "", type = (o["type"] as? String) ?? "Gold"
        let n = type == "Embassy" || (type == "Agreement" && name == "Embassy") ? "Accept Embassy" : name
        if !names.contains(n) { names.append(n) }
    }
    return names
}

/// One side of a pending trade in Unciv's TradeOffer shape (name / type / amount / duration): TradeOffer(speed)'s
/// durations - dealDuration for a timed offer, peaceDealDuration for the Peace Treaty, -1 for an immediate one (ours
/// wrote Standard's 30 and 10 whatever the speed) - in the order the request's list holds them (getAvailableOffers'
/// order, then the offers added past it: `tail`, TradeOffer.evTailGive / evTailWant), one offer per resource with its
/// copies as the amount (TradeOffersList.add).
/// A pending request's two lists as the Unciv file writes them - its ourOffers (the receiver's `want`) and theirOffers
/// (`give`), each offer at what it has left - for SharedOffersSelfTest's SHRQ lines
static func requestOfferLists(_ offer: TradeOffer, state: GameState) -> (ours: [[String: Any]], theirs: [[String: Any]]) {
    (tradeSideJSON(offer.want, tail: offer.evTailWant, state: state, rs: state.rs, offer: offer, part: "want"),
     tradeSideJSON(offer.give, tail: offer.evTailGive, state: state, rs: state.rs, offer: offer, part: "give"))
}

private static func tradeSideJSON(_ side: TradeSide, tail: [String], state: GameState, rs: Ruleset, offer: TradeOffer? = nil, part: String = "") -> [[String: Any]] {
    let deal = state.speed.dealDuration, peace = state.speed.peaceDealDuration
    var out: [(name: String, json: [String: Any])] = []
    func add(_ name: String, _ type: String, amount: Int = 1, duration: Int = -1) {
        // a timed offer a failed upload's round counted down (TradeOffer.shortened) at what it has left
        let d = duration > 0 ? (offer?.offerDuration(part, name, start: duration) ?? duration) : duration
        out.append((name, tradeOfferJSON(name: name, type: type, amount: amount, duration: d)))
    }
    if side.embassy { add("Accept Embassy", "Embassy") }   // Unciv Constants.acceptEmbassy + TradeOfferType.Embassy
    if side.peace { add("Peace Treaty", "Treaty", duration: peace) }
    if side.openBorders { add("Open Borders", "Agreement", duration: deal) }
    if side.researchAgreement { add("Research Agreement", "Treaty", amount: side.researchAgreementCost, duration: deal) }
    if side.defensivePact { add("Defensive Pact", "Treaty", duration: deal) }
    if side.friendship { add("Declaration of Friendship", "Treaty", duration: 30) }
    var seen = Set<String>()
    for r in side.resources where seen.insert(r).inserted {
        add(r, rs.resources[r]?.resourceType == "Strategic" ? "Strategic_Resource" : "Luxury_Resource", amount: side.resources.filter { $0 == r }.count, duration: deal)
    }
    for (r, n) in side.stockpiles.sorted(by: { $0.key < $1.key }) where n > 0 { add(r, "Stockpiled_Resource", amount: n) }
    if side.gold > 0 { add("Gold", "Gold", amount: side.gold) }
    if side.goldPerTurn > 0 { add("Gold per turn", "Gold_Per_Turn", amount: side.goldPerTurn, duration: deal) }
    for cid in side.cities where state.city(cid) != nil { add(state.uncivCityId(cid), "City") }   // Unciv TradeLogic: TradeOffer(city.id, TradeOfferType.City), the id the file gives the city
    for x in side.introductions { if let c = state.civ(x) { add(c.nation, "Introduction") } }
    for w in side.warOns { if let c = state.civ(w) { add(c.nation, "WarDeclaration") } }
    for x in side.peaceWith { if let c = state.civ(x) { add(c.nation, "PeaceProposal") } }
    return uncivOfferOrder(out, name: { $0.name }, tail: tail).map(\.json)
}

// MARK: - Unciv map files (TileMap JSON: mapParameters + tileList + startingLocations, gzip+base64 like saves)

    static func isUncivMap(_ text: String) -> Bool {
        guard let data = decodeToJSONData(text), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return root["tileList"] != nil && root["civilizations"] == nil
    }
    /// Import a map saved by Unciv's map editor as one of our custom maps (starting locations become start positions).
    static func importMap(from text: String) throws -> CustomMap {
        guard let data = decodeToJSONData(text), let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let tileList = root["tileList"] as? [[String: Any]] else { throw ImportError.notUnciv }
        let fake: [String: Any] = ["tileMap": root, "civilizations": [], "gameParameters": ["mods": (root["mapParameters"] as? [String: Any])?["mods"] ?? []]]
        let state = try importGame(fake)
        // Re-derive the frame to place starting locations.
        guard let (frame, _, _) = frame(for: tileList.map { pos($0["position"]) }) else { throw ImportError.notUnciv }
        var starts: [StartingLocation] = []
        for sl in root["startingLocations"] as? [[String: Any]] ?? [] {
            let (x, y) = pos(sl["position"]); let o = frame.ours(x: x, y: y)
            let c = HexCoord.fromOffset(col: o.col, row: o.row)
            guard state.map.contains(c) else { continue }
            // Unciv stores the editor's "Any Civ" brush under the Spectator nation, and maps saved before
            // StartingLocation.Usage existed have no "usage" at all - those fall back to Usage.default (Player).
            let nation = sl["nation"] as? String ?? ""
            let usage = StartingLocation.Usage(rawValue: sl["usage"] as? String ?? "") ?? .player
            starts.append(StartingLocation(position: c, nation: nation == "Spectator" ? "" : nation, usage: usage))
        }
        // Unciv TileMap.description and mapParameters travel with the map. The ruleset the file's map is read in
        // (importGame's: the file's baseRuleset, its mods less the base) is the one it keeps
        var custom = CustomMap(map: state.map, startingLocations: starts, description: state.settings.mapDescription)
        custom.baseRuleset = state.settings.baseRuleset; custom.mods = state.settings.mods
        // the map's units are not read into the map (importGame finds none of their owners): each is kept as the file
        // wrote it, on its tile - the start refuses them, the export writes them back
        let unitTexts = objectTexts(data) { st in
            guard st.count >= 3, case .object(let k0) = st[0], k0 == "tileList", case .array = st[1], case .object(let slot?) = st[2] else { return false }
            if st.count == 3 { return slot == "militaryUnit" || slot == "civilianUnit" }
            if st.count == 4, slot == "airUnits", case .array = st[3] { return true }
            return false
        }
        for (path, text) in unitTexts {
            guard case .array(let ti) = path[1], ti < tileList.count, case .object(let slot?) = path[2] else { continue }
            let (x, y) = pos(tileList[ti]["position"]); let o = frame.ours(x: x, y: y)
            let unit = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            // an owner that is no string is read as "" (the start then finds it in no civilization)
            let owner = unit.flatMap { $0["owner"] }.map { ($0 as? String) ?? "" }
            custom.units.append(MapFileUnit(position: HexCoord.fromOffset(col: o.col, row: o.row), slot: slot, json: text, owner: owner))
        }
        return custom
    }
    /// Export one of our custom maps as an Unciv `.map` (the editor's "Copy to clipboard" / "Save map" format).
    static func exportMap(_ m: CustomMap, name: String, zipped: Bool = true) -> String {
        var map = m.map
        map.assignContinents(.reassign)   // Unciv MapSaver.mapToSavedString: tileMap.assignContinents(Reassign)
        let state = GameState.editorState(map: map)   // the map's own MapParameters with it
        // Unciv MapEditorSaveTab: `tileMap.description = descriptionTextField.text`; the map's own seed and ruleset
        state.settings.mapDescription = m.description
        state.settings.seed = m.seed
        state.settings.baseRuleset = m.baseRuleset
        state.settings.mods = m.mods
        let (root, gameOrders) = exportJSONWithKeyOrders(state)
        guard var tileMap = root["tileMap"] as? [String: Any] else { return "" }
        var params = tileMap["mapParameters"] as? [String: Any] ?? [:]
        params["name"] = name
        tileMap["mapParameters"] = params
        let frame = Frame.forMap(m.map)
        // Unciv StartingLocation: {"position": …, "nation": …, "usage": …}; "Any Civ" is written as the Spectator nation.
        // usage at Usage.default (Player) is left out below, as libGDX leaves out a field at its fresh value
        tileMap["startingLocations"] = m.startingLocations.map { sl -> [String: Any] in
            ["position": posJSON(frame.unciv(col: sl.position.offsetCol, row: sl.position.offsetRow)),
             "nation": sl.nation.isEmpty ? "Spectator" : sl.nation,
             "usage": sl.usage.rawValue]
        }
        // civ-specific tile fields are not part of a map file; the units are the map file's own (CustomMap.units)
        var unitOrders: [String: [String]] = [:]
        if var tiles = tileMap["tileList"] as? [[String: Any]] {
            for i in tiles.indices { tiles[i]["exploredBy"] = nil; tiles[i]["militaryUnit"] = nil; tiles[i]["civilianUnit"] = nil; tiles[i]["airUnits"] = nil }
            var tileAt: [String: Int] = [:]
            for (i, t) in tiles.enumerated() { let p = pos(t["position"]); tileAt["\(p.0),\(p.1)"] = i }
            for u in m.units where !u.json.isEmpty {
                let p = frame.unciv(col: u.position.offsetCol, row: u.position.offsetRow)
                guard let i = tileAt["\(p.x),\(p.y)"], let (unit, orders) = mapFileUnit(u.json) else { continue }
                let path: String
                if u.slot == "airUnits" {
                    var air = tiles[i]["airUnits"] as? [Any] ?? []
                    path = "tileList/\(i)/airUnits/\(air.count)"
                    air.append(unit); tiles[i]["airUnits"] = air
                } else {
                    path = "tileList/\(i)/\(u.slot)"
                    tiles[i][u.slot] = unit
                }
                for (k, v) in orders { unitOrders[path + "/" + k] = v }
            }
            tileMap["tileList"] = tiles
        }
        // Unciv MapSaver.mapToSavedString: `json().toJson(tileMap)` - the game file's writer (asUncivWrites) on a TileMap: its
        // fields in libGDX's order, every field at its fresh value left out (a tile's continent -1, a default usage, an
        // empty description), the HashMap and TreeMap walks the game file has (a tile's history). Ours wrote every key
        // sorted and every default (MapSaver.kt:23-27)
        var orders: [String: [String]] = [:]
        for (k, v) in gameOrders where k.hasPrefix("tileMap/") { orders[String(k.dropFirst("tileMap/".count))] = v }
        orders.merge(unitOrders) { _, unit in unit }
        let written = asUncivWrites(tileMap, orders: &orders, as: "TileMap")
        guard let data = writeJSON(written, orders: orders) else { return "" }
        return encode(data, zipped: zipped)
    }

    /// A map file's MapUnit as MapSaver reads it (libGDX with ignoreUnknownFields: a field MapUnit or UnitPromotions does
    /// not have is dropped) and writes it again: abilityToTimesUsed and statusMap are HashMaps and promotions.promotions a
    /// HashSet, filled key by key in the file's order, so they walk their tables (javaHashMapOrder, a table of 16). The
    /// unit's fields themselves are put in their order and left out at their fresh values by asUncivWrites. Returns the
    /// unit and, by path below it, the order of its HashMaps' keys.
    static func mapFileUnit(_ text: String) -> ([String: Any], [String: [String]])? {
        let data = Data(text.utf8)
        guard var unit = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func distinct(_ keys: [String]) -> [String] { var seen = Set<String>(); return keys.filter { seen.insert($0).inserted } }
        func known(_ d: [String: Any], _ cls: String) -> [String: Any] {
            let names = Set((UncivWriteDefaults.fields[cls] ?? []).map(\.name))
            return d.filter { names.contains($0.key) }
        }
        unit = known(unit, "MapUnit")
        if let promo = unit["promotions"] as? [String: Any] {
            var p = known(promo, "UnitPromotions")
            if let names = p["promotions"] as? [String] { p["promotions"] = javaHashMapOrder(distinct(names)) }
            unit["promotions"] = p
        }
        let fileOrders = keyOrders(data) { st in
            guard st.count == 1, case .object(let k?) = st[0], k == "abilityToTimesUsed" || k == "statusMap" else { return nil }
            return k
        }
        var orders: [String: [String]] = [:]
        for (k, keys) in fileOrders where (unit[k] as? [String: Any]).map({ $0.count > 1 }) ?? false {
            orders[k] = javaHashMapOrder(distinct(keys))
        }
        return (unit, orders)
    }

    // MARK: - export

    static func exportString(_ state: GameState, zipped: Bool = true) -> String {
        var (root, orders) = exportJSONWithKeyOrders(state)
        root = asUncivWrites(root, orders: &orders)
        guard let data = writeJSON(root, orders: orders) else { return "" }
        return encode(data, zipped: zipped)
    }

    /// The game as Unciv's json() writes a GameInfo (UncivFiles.gameInfoToString, UncivFiles.kt:463-470; UncivJson.kt:17-29):
    /// json() keeps libGDX's usePrototypes, so Json.writeFields leaves out every field whose value equals the one on a fresh
    /// instance of its class (getDefaultValues: newInstance; `value.equals(defaultValue)`, arrays by Arrays.deepEquals) and
    /// writes the rest in Json.getFields order - the super class's fields first, each class's in declaration order. A tile
    /// is its terrain and what is on it, an AI civilization without cities has no `cities`, a unit at full health no
    /// `health`; the tile at (0,0) has no `position` (HexCoord() equals HexCoord(0, 0), data class). Ours wrote every field
    /// with its keys sorted: the same game came out 1.25-1.28 times Unciv's file (huge16_t150 266668 B against 213128 B).
    /// The classes, their field order and their fresh values are uncivWriteFields (generated from the 4.22.1 jar); an
    /// object whose equals is identity is never left out, one compared by value (UnitPromotions, TileHistory, a list, a
    /// map, a string, a number) is compared after its own fields were left out the same way. Keys we write that the class
    /// does not have stay, after its fields. Unciv reads a left-out field as its fresh value, as it reads its own files.
    static func asUncivWrites(_ root: [String: Any], orders: inout [String: [String]], as rootClass: String = "GameInfo") -> [String: Any] {
        func holding(_ v: Any, _ holds: String, _ path: String) -> Any {
            let cls = String(holds.dropFirst(2))
            guard !cls.isEmpty else { return v }
            switch holds.prefix(2) {
            case "O:": if let d = v as? [String: Any] { return object(d, cls, path) }
            case "L:":
                if let a = v as? [Any] {
                    return a.enumerated().map { i, e -> Any in (e as? [String: Any]).map { object($0, cls, "\(path)/\(i)") } ?? e }
                }
            case "M:":
                if let m = v as? [String: Any] {
                    var out = m
                    for (k, e) in m { if let d = e as? [String: Any] { out[k] = object(d, cls, "\(path)/\(k)") } }
                    return out
                }
            default: break
            }
            return v
        }
        func object(_ d: [String: Any], _ cls: String, _ path: String) -> [String: Any] {
            guard !uncivOpaqueClasses.contains(cls), let fields = UncivWriteDefaults.fields[cls] else { return d }
            var out = d
            for f in fields {
                guard var v = d[f.name] else { continue }
                // an Optional holding nil is libGDX's null (the writer writes it so)
                let m = Mirror(reflecting: v)
                if m.displayStyle == .optional { v = m.children.first?.value ?? NSNull() }
                let w = holding(v, f.holds, path.isEmpty ? f.name : path + "/" + f.name)
                if UncivWriteDefaults.isDefault(w, f.fresh) { out[f.name] = nil } else { out[f.name] = w }
            }
            // libGDX writes an object's "class" (a list item of a subclass-typed list: TradeOffersList) before its fields
            if orders[path] == nil { orders[path] = (out["class"] != nil ? ["class"] : []) + fields.map(\.name).filter { out[$0] != nil } }
            return out
        }
        return object(root, rootClass, "")
    }
    /// uncivWriteFields read once: what a fresh instance holds in each field, and libGDX's `equals` against it
    enum UncivWriteDefaults {
        enum Fresh { case never, null, value(Any) }
        static let fields: [String: [(name: String, holds: String, fresh: Fresh)]] = uncivWriteFields.mapValues { list in
            list.map { f in
                let fresh: Fresh
                switch f.defaultJSON {
                case "null": fresh = .null
                case "volatile", "identity", "noinstance": fresh = .never
                default:
                    fresh = (try? JSONSerialization.jsonObject(with: Data(f.defaultJSON.utf8), options: .fragmentsAllowed)).map { .value($0) } ?? .never
                }
                return (f.name, f.holds, fresh)
            }
        }
        /// libGDX's `value == null && defaultValue == null`, else `value.equals(defaultValue)`, on the written JSON: a
        /// boolean only equals a boolean, a number a number (a Float field by its float value), a string the same string,
        /// a list or map the same items; libGDX's {"class": …, "value": x} / {"class": …, "items": […]} wrappers as x.
        static func isDefault(_ v: Any, _ fresh: Fresh) -> Bool {
            switch fresh {
            case .never: return false
            case .null: return v is NSNull
            case .value(let x): return !(v is NSNull) && same(v, x)
            }
        }
        private static func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
        private static func unwrapped(_ v: Any) -> Any {
            if let d = v as? [String: Any], d["class"] != nil {
                if d.count == 2, let x = d["value"] { return x }
                if let items = d["items"] { return items }
            }
            return v
        }
        static func same(_ a0: Any, _ b0: Any) -> Bool {
            let a = unwrapped(a0), b = unwrapped(b0)
            if isBool(a) || isBool(b) { return isBool(a) && isBool(b) && (a as! NSNumber).boolValue == (b as! NSNumber).boolValue }
            switch (a, b) {
            case (is NSNull, is NSNull): return true
            case let (x as String, y as String): return x == y
            case let (x as NSNumber, y as NSNumber): return x.doubleValue == y.doubleValue || Float(x.doubleValue) == Float(y.doubleValue)
            case let (x as [Any], y as [Any]): return x.count == y.count && zip(x, y).allSatisfy { same($0, $1) }
            case let (x as [String: Any], y as [String: Any]):
                return x.count == y.count && x.allSatisfy { k, v in y[k].map { same(v, $0) } ?? false }
            default: return false
            }
        }
    }

    /// Unciv UncivFiles.gameInfoToString(game, forceZip, updateChecksum) - what MultiplayerServer.uploadGame sends - and, from
    /// the same export, the game's GameInfoPreview as UncivFiles.gameInfoToString(GameInfoPreview) writes it (always zipped,
    /// UncivFiles.kt:462-476). The checksum is GameInfo.calculateChecksum's (GameInfo.kt:349-357): `checksum = ""`, then the
    /// SHA-1 of json().toJson(game) as UTF-8, as plain base64 (FileConversions.encode, FileConversions.kt:35-36). json()
    /// keeps libGDX's usePrototypes, so that empty checksum - equal to GameInfo()'s own `checksum = ""` (GameInfo.kt:118) -
    /// is left out of the hashed text altogether. Ours hashed a text with `"checksum":""` in it. The digest is taken over
    /// the very text then written, the checksum put back; 4.22.1 writes it and checks it nowhere.
    static func gameAndPreviewStrings(_ state: GameState, forceZip: Bool = true, updateChecksum: Bool = true) -> (game: String, preview: String) {
        var (root, orders) = exportJSONWithKeyOrders(state)
        // GameInfoPreview's fields in libGDX's order (Json.getFields: GameInfo.kt:892-899, CivilizationInfoPreview, GameParameters,
        // Player) - ours wrote every object's keys sorted
        var previewOrders: [String: [String]] = [:]
        let previewTree = asUncivWrites(previewJSON(ofGame: root, alive: Dictionary(state.civs.map { ($0.nation, $0.isAlive) }, uniquingKeysWith: { a, _ in a })), orders: &previewOrders, as: "GameInfoPreview")
        let preview = writeJSON(previewTree, orders: previewOrders).map { encode($0, zipped: true) } ?? ""
        root = asUncivWrites(root, orders: &orders)   // the empty checksum left out with the other fresh values
        if updateChecksum {
            root["checksum"] = nil
            if let data = writeJSON(root, orders: orders) {
                root["checksum"] = Data(Insecure.SHA1.hash(data: data)).base64EncodedString()
                // written in its own place among GameInfo's fields (after gameId), as libGDX writes it
                orders[""] = (UncivWriteDefaults.fields["GameInfo"] ?? []).map(\.name).filter { root[$0] != nil }
            }
        }
        let game = writeJSON(root, orders: orders).map { encode($0, zipped: forceZip) } ?? ""
        return (game, preview)
    }
    /// GameInfo.calculateChecksum (GameInfo.kt:349-357) of the game as the export writes it: the SHA-1 of its text with the
    /// checksum left out, as plain base64 - gameAndPreviewStrings' digest, alone
    static func calculateChecksum(_ state: GameState) -> String {
        var (root, orders) = exportJSONWithKeyOrders(state)
        root = asUncivWrites(root, orders: &orders)
        root["checksum"] = nil
        return writeJSON(root, orders: orders).map { Data(Insecure.SHA1.hash(data: $0)).base64EncodedString() } ?? ""
    }
    /// Unciv GameInfoPreview(gameInfo) (GameInfo.kt:892-913): every civ's CivilizationInfoPreview (getCivilizationsAsPreviews,
    /// Civilization.kt:1335-1356), the difficulty, the game parameters, the zero-based turns, the game id, the current player
    /// and when their turn started - read off the game's own export, so the preview never says anything the game file does not.
    /// Written as libGDX writes it (UncivFiles.gameInfoToString(GameInfoPreview) with Unciv's json(), whose usePrototypes keeps
    /// libGDX's default): Json.writeFields leaves out every field equal to its value on a fresh instance of the class
    /// (`value.equals(defaultValue)`; an empty list equals an empty default list, a Player or GameParameters object never
    /// equals another, so those are always written, each with its own fields left out the same way) - an AI civilization's
    /// preview is its name and ID, an AI seat its chosen nation (previewDefaults). Ours wrote every field, so its _Preview
    /// came out about twice Unciv's for the same game (1064-1068 B against 520-620 B zipped on the measured 4-civ game).
    /// Unciv 4.22.11 (9ee81aafe): CivilizationInfoPreview.isAlive (`Boolean? = null`, set to civilization.isAlive()) - `alive`
    /// by civName, the game's own
    static func previewJSON(ofGame root: [String: Any], alive: [String: Bool] = [:]) -> [String: Any] {
        let civs: [[String: Any]] = (root["civilizations"] as? [[String: Any]] ?? []).map { c in
            var p: [String: Any] = [:]
            for k in ["civName", "civID", "playerType", "playerId", "playerMinutesBeforeForceResign", "totalTurnTimeSeconds", "turnsPlayedAsHuman"] { if let v = c[k] { p[k] = v } }
            if let name = c["civName"] as? String, let a = alive[name] { p["isAlive"] = a }
            return omittingDefaults(p, PreviewDefaults.civilizationInfoPreview)
        }
        var preview: [String: Any] = ["civilizations": civs]
        for k in ["difficulty", "gameParameters", "turns", "gameId", "currentPlayer", "currentTurnStartTime"] { if let v = root[k] { preview[k] = v } }
        if var gp = preview["gameParameters"] as? [String: Any] {
            if let players = gp["players"] as? [[String: Any]] { gp["players"] = players.map { omittingDefaults($0, PreviewDefaults.player) } }
            preview["gameParameters"] = omittingDefaults(gp, PreviewDefaults.gameParameters)
        }
        return omittingDefaults(preview, PreviewDefaults.gameInfoPreview)
    }
    /// The field values of a fresh instance, as libGDX's getDefaultValues reads them off `newInstance(type)`, for the classes
    /// a GameInfoPreview writes - a field missing here (a list of objects, the always-new currentTurnStartTime) is always
    /// written.
    enum PreviewDefaults {
        /// GameInfoPreview() (GameInfo.kt:892-899)
        static let gameInfoPreview: [String: Any] = ["difficulty": "Chieftain", "turns": 0, "gameId": "", "currentPlayer": ""]
        /// CivilizationInfoPreview() (Civilization.kt:1335-1342)
        static let civilizationInfoPreview: [String: Any] = ["civName": "", "civID": "", "playerType": "AI", "playerId": "",
            "playerMinutesBeforeForceResign": 60 * 24 * 3, "totalTurnTimeSeconds": 0, "turnsPlayedAsHuman": 0]
        /// Player() (Player.kt:9-13)
        static let player: [String: Any] = ["chosenCiv": "Random", "playerType": "AI", "playerId": ""]
        /// GameParameters() (GameParameters.kt:8-71; speed Speed.DEFAULT "Quick", baseRuleset Civ_V_GnK.fullName)
        static let gameParameters: [String: Any] = [
            "difficulty": "Prince", "speed": "Quick",
            "randomNumberOfPlayers": false, "minNumberOfPlayers": 3, "maxNumberOfPlayers": 3,
            "randomNumberOfCityStates": false, "minNumberOfCityStates": 6, "maxNumberOfCityStates": 6, "numberOfCityStates": 6,
            "enableRandomNationsPool": false, "randomNationsPool": [String](),
            "noCityRazing": false, "noBarbarians": false, "ragingBarbarians": false, "oneCityChallenge": false, "godMode": false,
            "nuclearWeaponsEnabled": true, "espionageEnabled": false, "noStartBias": false, "shufflePlayerOrder": false,
            "victoryTypes": [String](), "startingEra": "Ancient era",
            "showVictoryStats": true, "showDemographics": false, "showRankings": true, "showCharts": true,
            "hideOtherCivilizationStats": false, "showAdditionalRankingTypes": false,
            "isOnlineMultiplayer": false, "anyoneCanSpectate": true,
            "minutesUntilSkipTurn": 60 * 24, "minutesUntilForceResign": 3 * 24 * 60, "minutesRecoveredPerTurn": 60 * 24,
            "baseRuleset": "Civ V - Gods & Kings", "mods": [String](), "maxTurns": 500, "acceptedModCheckErrors": ""]
    }
    /// libGDX Json.writeFields' prototype check: the fields equal to `defaults` dropped. A Bool is compared only with a Bool
    /// and a number only with a number (NSNumber's isEqual takes false for 0).
    static func omittingDefaults(_ object: [String: Any], _ defaults: [String: Any]) -> [String: Any] {
        func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
        return object.filter { key, value in
            guard let d = defaults[key] else { return true }
            if isBool(value) != isBool(d) { return true }
            switch (value, d) {
            case let (v as NSNumber, d as NSNumber): return !v.isEqual(to: d)
            case let (v as String, d as String): return v != d
            case let (v as [Any], d as [Any]): return !(v.isEmpty && d.isEmpty)
            default: return true
            }
        }
    }
    /// Unciv FileConversions.unzip - what UncivFiles.gameInfoPreviewFromString reads a preview with: base64 of gzip only, a
    /// plain JSON preview being an error there.
    static func unzipOnly(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        guard let raw = Data(base64Encoded: trimmed) else { return nil }
        return gunzip(raw).map(escapingRawControls)
    }

    /// Unciv writes a save with libGDX Json, which walks each map in its own order - a Counter (a LinkedHashMap) in
    /// insertion order, a civ's `diplomacy` (a HashMap) bucket by bucket - and Unciv, like our importer, reads some of
    /// those maps back in FILE order: a city's religion pressures and specialist allocations, a civ's diplomacy, its
    /// spaceship parts and its two great person counters (pressureKeyOrders, specialistKeyOrders, diplomacyKeyOrders,
    /// spaceshipPartKeyOrders, greatPeopleKeyOrders). JSONSerialization writes a dictionary's keys in hash order, which
    /// Swift seeds per process, so the same game was written differently on every launch and read back in that order: an
    /// Epochs game exported and loaded again (the gate's SE roundtrip) played on differently from launch to launch (80,
    /// 81 or 82 units ten turns on). The export is written here instead: those maps in the order the game holds them
    /// (`orders`, by key path such as "civilizations/2/cities/0/religion/pressures"), every other object's keys sorted, so
    /// one game is always the same text. Numbers, strings, arrays and null are written as JSONSerialization writes them
    /// (a whole Double without its fraction); a value it could not write fails the whole export the same way.
    static func writeJSON(_ value: Any, orders: [String: [String]]) -> Data? {
        var out = ""
        var path: [String] = []
        func string(_ s: String) {
            out.append("\"")
            for u in s.unicodeScalars {
                switch u {
                case "\"": out.append("\\\"")
                case "\\": out.append("\\\\")
                case "\n": out.append("\\n")
                case "\r": out.append("\\r")
                case "\t": out.append("\\t")
                // libGDX JsonWriter.OutputType.quoteValue escapes only \\ " \n \r \t: every other control character (and /,
                // U+2028) goes out as it is - measured on the 4.22.1 jar (epochs-tools/es9/probe/S2.java). Ours wrote \u00XX
                default: out.unicodeScalars.append(u)
                }
            }
            out.append("\"")
        }
        func write(_ v: Any) -> Bool {
            let mirror = Mirror(reflecting: v)
            if mirror.displayStyle == .optional {
                guard let wrapped = mirror.children.first?.value else { out.append("null"); return true }
                return write(wrapped)
            }
            switch v {
            case let s as String: string(s)
            case let n as NSNumber:
                if CFGetTypeID(n) == CFBooleanGetTypeID() { out.append(n.boolValue ? "true" : "false") }
                else if CFNumberIsFloatType(n) {
                    let d = n.doubleValue
                    guard d.isFinite else { return false }
                    // libGDX JsonWriter.value writes a whole number as a long - `number.doubleValue() == number.longValue()`,
                    // asked of the Float -, and every fraction Unciv saves is a Float field (influence, opinions,
                    // currentMovement, the explored region...), written by Float.toString. The test is the Float's: a value
                    // our Double holds as 63.99999999 is the Float 64.0, which Unciv writes "64" (ours wrote "64.0")
                    let f = Float(d), fd = Double(f)
                    if fd == fd.rounded(), abs(fd) < 1e15 { out.append(String(Int64(fd))) } else { out.append(javaFloatString(f)) }
                } else { out.append(n.stringValue) }
            case let d as [String: Any]:
                let given = (orders[path.joined(separator: "/")] ?? []).filter { d[$0] != nil }
                let listed = Set(given)
                out.append("{")
                for (i, k) in (given + d.keys.filter { !listed.contains($0) }.sorted()).enumerated() {
                    if i > 0 { out.append(",") }
                    string(k); out.append(":")
                    path.append(k)
                    let ok = write(d[k]!)
                    path.removeLast()
                    guard ok else { return false }
                }
                out.append("}")
            case let a as [Any]:
                out.append("[")
                for (i, e) in a.enumerated() {
                    if i > 0 { out.append(",") }
                    path.append(String(i))
                    let ok = write(e)
                    path.removeLast()
                    guard ok else { return false }
                }
                out.append("]")
            case is NSNull: out.append("null")
            default: return false
            }
            return true
        }
        return write(value) ? Data(out.utf8) : nil
    }

    /// Java Float.toString (JDK 19+: the shortest decimal that reads back as the float, as Swift's description picks it):
    /// plain notation with at least one fraction digit for 10^-3 <= |f| < 10^7 ("63.688236", "0.001", "24.5"), else
    /// computerized scientific notation ("1.0E-4", "-5.0E-4", "1.2345678E7"). Swift's own writes 0.0001 and 1e-04 / 1.2345678e+07.
    static func javaFloatString(_ f: Float) -> String {
        guard f.isFinite else { return f.description }
        if f == 0 { return f.sign == .minus ? "-0.0" : "0.0" }
        var text = f.magnitude.description, exp = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) { exp = Int(text[text.index(after: e)...].replacingOccurrences(of: "+", with: "")) ?? 0; text = String(text[..<e]) }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        var digits = Array(String(parts[0]) + (parts.count > 1 ? String(parts[1]) : ""))
        var point = parts[0].count + exp   // value = 0.<digits> x 10^point
        while digits.first == "0" { digits.removeFirst(); point -= 1 }
        while digits.last == "0" { digits.removeLast() }
        if digits.isEmpty { return f.sign == .minus ? "-0.0" : "0.0" }
        let sign = f.sign == .minus ? "-" : ""
        let mag = f.magnitude
        if mag >= 1e-3 && mag < 1e7 {
            let ds = String(digits)
            if point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + ds }
            if point >= digits.count { return sign + ds + String(repeating: "0", count: point - digits.count) + ".0" }
            return sign + String(digits[..<point]) + "." + String(digits[point...])
        }
        let rest = digits.count > 1 ? String(digits[1...]) : "0"
        return sign + String(digits[0]) + "." + rest + "E" + String(point - 1)
    }

    static func exportJSON(_ state: GameState) -> [String: Any] { exportJSONWithKeyOrders(state).root }

    /// Unciv's GameInfo.gameId is never empty - a random UUID from the game's creation, saved with it - and every
    /// state-based random of the game hashes it (GameContext.hashCode's first field). An offline Epochs game has none and
    /// hashes its map seed instead (uncivMapGenGameHash, kept for repeatability), so the export has to write one: it was a
    /// new UUID on every export, which gave every exported copy of one game - the gate's SE roundtrip on every launch - its
    /// own randoms and its own future. Made from the seed, the same game is always written with the same id.
    static func exportGameId(seed: UInt64) -> String {
        let b = withUnsafeBytes(of: seed.bigEndian) { Array($0) }
        return UUID(uuid: (b[0], b[1], b[2], b[3], 0x45, 0x50, 0x4F, 0x43, 0x48, 0x53, b[4], b[5], b[6], b[7], 0x49, 0x44)).uuidString
    }

    /// The save's JSON tree and, by key path, the order Unciv keeps the keys of the maps it reads in file order
    static func exportJSONWithKeyOrders(_ state: GameState) -> (root: [String: Any], orders: [String: [String]]) {
        let e = exportJSONWithKeyOrdersAndTables(state)
        return (e.root, e.orders)
    }
    /// What a GameInfo.clone of this game would make of its HashMaps and HashSets (GameState.uncivMapTables): the tables
    /// the clone sizes for what each holds and the walks it puts their keys in - taken by WorldScreen.nextTurn's clone
    /// (GameState.nextTurnCloneCarry) and the undo checkpoint's
    static func cloneMapTables(_ state: GameState) -> [String: UncivMapTable] { exportJSONWithKeyOrdersAndTables(state).tables }
    static func exportJSONWithKeyOrdersAndTables(_ state: GameState) -> (root: [String: Any], orders: [String: [String]], tables: [String: UncivMapTable]) {
        var keyOrders: [String: [String]] = [:]
        // the HashSets inside the free building HashMaps, as a clone of this game would hold them (javaStringSet)
        var clonedSets: [String: UncivMapTable] = [:]
        let rs = state.rs
        let map = state.map
        let frame = Frame.forMap(map)
        func civKey(_ id: Int) -> String { state.civ(id)?.nation ?? "" }
        func hex(_ c: HexCoord) -> [String: Any] { posJSON(frame.unciv(col: c.offsetCol, row: c.offsetRow)) }
        // A HashSet<String> inside a HashMap<String, HashSet<String>> (CityConstructions.freeBuildingsProvidedFromThisCity,
        // CivConstructions.freeBuildings / freeStatBuildingsProvided / freeSpecificBuildingsProvided): libGDX's Json, knowing
        // no element type there, writes each string with its class, `{"class":"java.lang.String","value":"Temple"}`, in the
        // set's own walk - bucket by bucket of a table of 16 or more (javaHashMapOrder; every such set in the Unciv fixtures
        // is in that order). Unciv reads both forms; ours wrote bare strings in the order the game holds them.
        // After a Next Turn the set is the clone's: CityConstructions.clone and CivConstructions.clone copy each with Kotlin's
        // toHashSet() (CityConstructions.kt:117, CivConstructions.kt:54-56), a table sized by mapCapacity - 4 for two
        // buildings, 8 for three - in the walk of the set it was copied from (GameState.uncivMapTables, `id`). `a` is the order
        // the names went in, the clone's walk at its head (GameState.adoptCloneTables); `fresh`: a set made anew since the
        // clone (the map cleared, CityConquestFunctions.kt:86), in a table of its own
        func javaStringSet(_ id: String, _ a: [String], fresh: Bool = false) -> [[String: String]] {
            let walk = cloneAwareWalk(a, fresh ? nil : state.uncivMapTables[id], keepsOrder: true)
            clonedSets[id] = UncivMapTable(table: kotlinToHashSetTableLength(walk.count), order: walk)
            return walk.map { ["class": "java.lang.String", "value": $0] }
        }
        // The Int inside a HashMap<String, HashMap<String, Int>> (QuestManager.unitsKilledFromCiv, QuestManager.kt:63) the same
        // way: `{"class":"java.lang.Integer","value":3}`. libGDX reads an untagged number where it knows no type as a Float
        // (Json.readValue: `type == null` → asFloat), so a bare 3 came back to Unciv as 3.0f and the next
        // `1 + (unitsKilledFromCivEntry[killer.civID] ?: 0)` (QuestManager.kt:592), unitsKilledSoFar in endWarWithMajorQuest
        // (:628) or the city-state's diplomacy table (CityStateDiplomacyTable.kt:485) threw ClassCastException
        // (Float cannot be cast to Integer). Every other nested or untyped field Unciv saves (scanned from the 4.22.1 jar,
        // GameInfo and GameInfoPreview: four HashMap<String, HashSet<String>> above, Notification.actions with its own
        // serializer, no Any or Object field) already went out as Unciv writes it.
        func javaInteger(_ n: Int) -> [String: Any] { ["class": "java.lang.Integer", "value": n] }
        // The HashMaps written in their walk (hashMapWalks) keep, inside a bucket, the order their keys were put in - ours
        // kept it beside each map (javaInsertionOrder) and the walk is given it here; a key it lacks (a game read from a
        // file) goes first, sorted, as all of them went before. Unciv's maps keyed by civ name (QuestManager, the votes) and
        // by city id (CivConstructions.freeBuildings) are ours by id: the names in the order the ids went in
        func civNames(_ order: [Int], _ ids: some Sequence<Int>) -> [String] {
            let present = Set(ids)
            var seen = Set<Int>(), known: [String] = []
            for id in order where present.contains(id) && seen.insert(id).inserted { if let n = state.civ(id)?.nation { known.append(n) } }
            return present.subtracting(seen).compactMap { state.civ($0)?.nation }.sorted() + known
        }
        func unitOrders(_ path: String, _ u: Unit) {
            if u.abilityToTimesUsed.count > 1 { keyOrders[path + "/abilityToTimesUsed"] = javaInsertionKeys(u.abilityToTimesUsedOrder, u.abilityToTimesUsed.keys) }
            if u.statuses.count > 1 { keyOrders[path + "/statusMap"] = javaInsertionKeys(u.statusesOrder, u.statuses.keys) }
        }

        // Tiles
        let cityAt: [HexCoord: City] = Dictionary(uniqueKeysWithValues: state.cities.map { ($0.coord, $0) })
        var tileList: [[String: Any]] = []
        // Unciv writes tileList in its own order (tileMap.values); a grid cell that is not a tile of the real map is skipped
        let tileOrder = map.uncivOrder.isEmpty ? map.tiles.indices.filter { !map.missing.contains($0) } : map.uncivOrder
        for i in tileOrder {
            let t = map.tiles[i]
            var tj: [String: Any] = ["position": hex(t.coord), "baseTerrain": t.baseTerrain, "terrainFeatures": t.features]
            tj["continent"] = t.continent   // Unciv Tile.continent: the stored id, -1 for water and impassable land
            if let nw = t.naturalWonder { tj["naturalWonder"] = nw }
            if let r = t.resource { tj["resource"] = r; tj["resourceAmount"] = rs.resources[r]?.resourceType == "Strategic" ? t.resourceAmount : 0 }   // Tile.resourceAmount as it is: a strategic tile of 0 too (Tile.kt:59; setTerrainTransients gives it a deposit on load, Tile.kt:856)
            if let imp = t.improvement { tj["improvement"] = imp }
            if t.pillaged { tj["improvementIsPillaged"] = true }
            if t.roadPillaged { tj["roadIsPillaged"] = true }
            if let ip = t.improvementInProgress {
                var queue: [[String: Any]] = [["improvement": ip, "turnsToImprovement": t.improvementTurnsLeft]]
                if let next = t.queuedImprovement { queue.append(["improvement": next, "turnsToImprovement": t.queuedImprovementTurns]) }
                tj["improvementQueue"] = queue
            }
            if let ro = t.roadOwner { tj["roadOwner"] = civKey(ro) }
            // Unciv TileHistory.write (TileHistory.kt:65-72): the TreeMap's turns in numeric order, a tile with no owner as
            // `null` (owningCivName). Ours wrote "" and sorted the turns as text ("125,130,135,21")
            if !t.history.isEmpty {
                // An owner the game has no civ for - a map file's tiles, whose game civs the editor's state does not have - is
                // null too: TileHistory.read takes "" for null (TileHistory.kt:81-82) and writes it back so
                tj["history"] = Dictionary(uniqueKeysWithValues: t.history.map { (String($0.key - 1), [$0.value.owner.flatMap { state.civ($0)?.nation }.map { $0 as Any } ?? NSNull(), $0.value.center] as [Any]) })
                keyOrders["tileMap/tileList/\(tileList.count)/history"] = t.history.keys.sorted().map { String($0 - 1) }
            }
            tj["roadStatus"] = t.railroad ? "Railroad" : (t.roads ? "Road" : "None")
            if t.riverEdges.contains(HexCoord.dirS) { tj["hasBottomRiver"] = true }
            if t.riverEdges.contains(HexCoord.dirSW) { tj["hasBottomLeftRiver"] = true }
            if t.riverEdges.contains(HexCoord.dirSE) { tj["hasBottomRightRiver"] = true }
            // Unciv Tile.exploredBy, a HashSet<String> of civIDs written in its walk (javaHashMapOrder; civ-list order inside a
            // bucket), the barbarians' too: CivInfoTransientCache.updateViewableTiles explores for every civ (Tile.setExplored),
            // and a barbarian civ that has not explored a city's tile hears of its wonder from "a faraway land"
            // (CityConstructions.kt:544-551) - ours left the barbarians out, so Unciv playing our file named the city.
            // ... and inside a bucket in the order the civs explored the tile (Tile.exploredBy), not the civ list's
            let explorers = state.civs.filter { $0.explored.contains(t.coord) }
            let byOrder = t.exploredBy.compactMap { id in explorers.first { $0.id == id } }
            let explored = javaHashMapOrder((byOrder + explorers.filter { !t.exploredBy.contains($0.id) }).map { $0.nation })
            if !explored.isEmpty { tj["exploredBy"] = explored }
            _ = cityAt
            let here = state.units(at: t.coord)
            let tilePath = "tileMap/tileList/\(tileList.count)"
            if let mil = here.first(where: { $0.isMilitary && !$0.def.isAir }) { tj["militaryUnit"] = unitJSON(mil, state, hex: hex); unitOrders(tilePath + "/militaryUnit", mil) }
            if let civilian = here.first(where: { $0.isCivilian }) { tj["civilianUnit"] = unitJSON(civilian, state, hex: hex); unitOrders(tilePath + "/civilianUnit", civilian) }
            let air = here.filter { $0.def.isAir }
            if !air.isEmpty { tj["airUnits"] = air.map { unitJSON($0, state, hex: hex) }; for (k, a) in air.enumerated() { unitOrders(tilePath + "/airUnits/\(k)", a) } }
            tileList.append(tj)
        }
        // Unciv tileMap.mapParameters: the map's own (a map file's, the setup's for a generated map), its wrap the map's
        var mapParameters = map.mapParameters.uncivJSON {
            ["name": "Custom", "radius": MapGenerator.equivalentRadius(tiles: map.realTileCount), "width": map.width, "height": map.height]
        }
        mapParameters["worldWrap"] = map.wrapX
        let startingLocations: [[String: Any]] = state.civs.filter { !$0.isBarbarian && !$0.isSpectator }.compactMap { civ in
            guard let start = civ.startingLocation else { return nil }
            return ["position": hex(start), "nation": civ.nation]   // Unciv StartingLocation.usage defaults to Usage.Player - omit it
        }
        let tileMap: [String: Any] = ["mapParameters": mapParameters, "tileList": tileList, "startingLocations": startingLocations, "description": state.settings.mapDescription]

        // Civilizations
        var civs: [[String: Any]] = []
        var religions: [String: Any] = [:]
        for civ in state.civs where !civ.isSpectator || civ.isPlayer {
            // Unciv Notification.write (Notification.kt:103-123): category (left out while General), text (left out while
            // empty), icons, actions - each action `json.writeFields(action)`: its constructor's fields in their order, a field
            // at the no-argument instance's value left out (NotificationActions.kt:39-236: HexCoord.Zero, "", false, NO_ID,
            // EmpireOverviewCategories.Resources, null). Ours wrote the keys sorted (actions, category, icons, text), the text
            // always, MapUnitAction's id before its location and every action field at its default (showTrade false, select "")
            func notificationJSON(_ item: NotificationItem, _ path: String) -> [String: Any] {
                var n: [String: Any] = [:]
                if item.meta.category != .General { n["category"] = item.meta.category.rawValue }
                if !item.text.isEmpty { n["text"] = item.text }
                if !item.meta.icons.isEmpty { n["icons"] = item.meta.icons }
                func fields(_ list: [(String, Any?)]) -> [String: Any] {
                    var d: [String: Any] = [:]
                    for (k, v) in list {
                        switch v {
                        case nil: continue
                        case let x as [String: Any] where x.isEmpty: continue   // HexCoord.Zero
                        case let x as String where x.isEmpty: continue
                        case let x as Bool where !x: continue
                        case let x as Int where x == -1: continue   // Constants.NO_ID
                        default: d[k] = v!
                        }
                    }
                    return d
                }
                let actions: [(String, [(String, Any?)])] = item.meta.actions.map { a in
                    switch a {
                    case .location(let c): return ("LocationAction", [("location", hex(c))])
                    case .city(let c): return ("CityAction", [("city", hex(c))])
                    case .tech(let t): return ("TechAction", [("techName", t)])
                    case .diplomacy(let civName): return ("DiplomacyAction", [("otherCivName", civName), ("showTrade", false)])
                    case .diplomacyTrade(let civName): return ("DiplomacyAction", [("otherCivName", civName), ("showTrade", true)])
                    case .unit(let c, let id): return ("MapUnitAction", [("location", hex(c)), ("id", id)])
                    case .civilopedia(let link): return ("CivilopediaAction", [("link", link)])
                    case .overview(let page, let sel): return ("OverviewAction", [("page", page == "Resources" ? nil : page), ("select", sel)])
                    case .policy(let sel): return ("PolicyAction", [("select", sel)])
                    case .espionage: return ("EspionageAction", [])
                    case .religion(let r): return ("ReligionAction", [("religionName", r)])
                    case .link(let u): return ("LinkAction", [("url", u)])
                    case .promoteUnit(let name, let c, let id): return ("PromoteUnitAction", [("name", name), ("location", hex(c)), ("id", id)])
                    case .mayaLongCount: return ("MayaLongCountAction", [])
                    }
                }
                if !actions.isEmpty {
                    n["actions"] = actions.map { [$0.0: fields($0.1)] }
                    for (i, a) in actions.enumerated() { keyOrders["\(path)/actions/\(i)/\(a.0)"] = a.1.map(\.0) }
                }
                keyOrders[path] = ["category", "text", "icons", "actions"]
                return n
            }
            var cj: [String: Any] = [
                "playerType": civ.isPlayer && !civ.isSpectator ? "Human" : (civ.isSpectator ? "Human" : "AI"), "playerId": civ.playerUserId ?? "", "gold": Int(civ.gold),
                "playerMinutesBeforeForceResign": civ.playerMinutesBeforeForceResign,
                "totalTurnTimeSeconds": civ.totalTurnTimeSeconds, "turnsPlayedAsHuman": civ.turnsPlayedAsHuman,
                "civName": civ.nation, "civID": civ.nation, "citiesCreated": civ.citiesCreated, "naturalWonders": civ.seenNaturalWonders,
                "resourceStockpiles": civ.resourceStockpiles, "leaderTitle": civ.leaderTitle ?? "",   // Unciv Civilization.leaderTitle is a non-null String defaulting to ""
                "notificationsLog": civ.notificationLog.enumerated().map { j, e -> [String: Any] in ["turn": e.turn - 1, "notifications": e.items.enumerated().map { notificationJSON($1, "civilizations/\(civs.count)/notificationsLog/\(j)/notifications/\($0)") }] },
                "cityStatePersonality": civ.cityStatePersonality, "cityStateUniqueUnit": civ.cityStateUniqueUnit as Any, "cityStateResource": civ.cityStateResource as Any, "hasEverOwnedOriginalCapital": civ.hasEverOwnedOriginalCapital,
            ]
            // Unciv Civilization.allyCivName (Civilization.kt:179-180), the saved name behind the allyCiv field - left out while
            // there is none. Ours read it and never wrote it: a city-state allied on our turn came back from an Unciv client
            // without an ally until its influence next changed, its ally's bonuses (Maritime food) missing meanwhile
            if civ.isCityState, let allyId = state.ally(of: civ.id), let ally = state.civ(allyId) { cj["allyCivName"] = ally.nation }
            // Unciv Civilization.passableImpassables (Civilization.kt:233), a HashSet<String> in its walk: the terrains Carthage's
            // "Land units may cross [Mountain] tiles after the first [Great General] is earned" unlocked. Never written, so the
            // game read back - by Unciv or by us - kept Carthage off the mountains until its next Great General
            cj["passableImpassables"] = javaHashMapOrder(Array(civ.passableImpassables))
            // Unciv Civilization.notificationCountAtStartTurn (Civilization.kt:184): the human's notification count once its turn
            // started (GameInfo.kt:495), null again at its end (TurnManager.kt:275) - what the Notifications overview marks as
            // this turn's (NotificationsOverviewTable.kt:73). Null is left out, as libGDX leaves out a field at its default
            cj["notificationCountAtStartTurn"] = civ.notificationCountAtStartTurn as Any
            cj["hasMovedAutomatedUnits"] = civ.hasMovedAutomatedUnits   // Unciv Civilization.hasMovedAutomatedUnits (Civilization.kt:275)
            if let v = civ.lastTurnProcessedWithVersion { cj["lastTurnProcessedWithVersion"] = ["text": v.text, "number": v.number] as [String: Any] }
            // Unciv Civilization.exploredRegion: `{}` while it is zero, a zero coordinate left out
            func regionPoint(_ p: ExploredRegion.Point) -> [String: Any] { var d: [String: Any] = [:]; if p.x != 0 { d["x"] = Double(p.x) }; if p.y != 0 { d["y"] = Double(p.y) }; return d }
            cj["exploredRegion"] = civ.exploredRegion.isZero ? [String: Any]() : ["topLeft": regionPoint(civ.exploredRegion.topLeft), "bottomRight": regionPoint(civ.exploredRegion.bottomRight)]
            var techsToResearch = civ.techQueue
            if let cur = civ.currentTech { techsToResearch.insert(cur, at: 0) }
            let techsInProgress = civ.techsInProgress
            // TechManager.techsResearched and PolicyManager.adoptedPolicies are HashSet<String>s, written in their walk -
            // bucket by bucket, insertion order inside a bucket (javaHashMapOrder of the order they were added in) - and
            // read back in file order into the UniqueMaps (setTransients). The policies were written in our Set's
            // per-process order, so an exported game read back walked its policy uniques differently on every launch;
            // the techs alphabetically, which kept neither Unciv's walk nor the order they were researched in.
            let adoptedInWalk = javaHashMapOrder(civ.orderedPolicies + civ.openBranches.subtracting(civ.policies).sorted())
            // the barbarians' set as BarbarianManager.updateBarbarianTech last made it (toHashSet: its own table), else as loaded
            let techWalk = civ.isBarbarian ? civ.barbarianTechsWalk.flatMap { Set($0) == civ.techs ? $0 : nil } : nil
            cj["tech"] = ["techsResearched": techWalk ?? javaHashMapOrder(civ.orderedTechs), "techsToResearch": techsToResearch, "techsInProgress": techsInProgress, "freeTechs": civ.freeTechs, "scienceFromResearchAgreements": Int(civ.scienceFromResearchAgreements), "repeatingTechsResearched": civ.futureTechs, "scienceOfLast8Turns": civ.scienceOfLast8Turns, "overflowScience": civ.overflowScience, "goldPercentConvertedToScience": Double(String(Float(civ.goldPercentConvertedToScience))) ?? civ.goldPercentConvertedToScience]   // the Float's own digits (0.6f writes "0.6", not 0.6000000238418579)
            cj["policies"] = ["adoptedPolicies": adoptedInWalk, "freePolicies": civ.freePolicies, "storedCulture": Int(civ.cultureStored), "numberOfAdoptedPolicies": civ.paidPolicyCount, "shouldOpenPolicyPicker": civ.shouldOpenPolicyPicker]
            // Unciv's scienceOfLast8Turns and cultureOfLast8Turns are IntArray(8) (TechManager.kt:63, PolicyManager.kt:38); libGDX's Json
            // leaves out a field deep-equal to the fresh object's, so an all-zero array (the barbarians', a city-state's) is not written
            if civ.scienceOfLast8Turns.allSatisfy({ $0 == 0 }), var tech = cj["tech"] as? [String: Any] { tech["scienceOfLast8Turns"] = nil; cj["tech"] = tech }
            if civ.cultureOfLast8Turns.count == 8, civ.cultureOfLast8Turns.contains(where: { $0 != 0 }), var pol = cj["policies"] as? [String: Any] { pol["cultureOfLast8Turns"] = civ.cultureOfLast8Turns; cj["policies"] = pol }
            // Unciv Civilization.setLastSeenImprovement returns at once for an AI or a spectator (Civilization.kt:1323-1329), as
            // ours does, so only a human's map is filled - but a human turned AI (a resignation, Multiplayer.kt:164) keeps
            // what it had, and Unciv writes it: no filter here
            if !civ.lastSeenImprovement.isEmpty {   // Unciv LastSeenImprovement.write: HexCoord.toPrettyString() keys
                cj["lastSeenImprovement"] = Dictionary(uniqueKeysWithValues: civ.lastSeenImprovement.map { (c, n) -> (String, Any) in let p = frame.unciv(col: c.offsetCol, row: c.offsetRow); return ("(\(p.x),\(p.y))", n) })
            }
            if !civ.attacksSinceTurnStart.isEmpty {   // Unciv Civilization.HistoricalAttackMemory: attackingUnit (omitted when null), source, target
                cj["attacksSinceTurnStart"] = civ.attacksSinceTurnStart.map { m -> [String: Any] in var d: [String: Any] = ["source": hex(m.source), "target": hex(m.target)]; if let n = m.attackingUnit { d["attackingUnit"] = n }; return d }
            }
            if !civ.temporaryUniques.isEmpty { cj["temporaryUniques"] = civ.temporaryUniques.map { var d: [String: Any] = ["unique": $0.unique, "turnsLeft": $0.turnsLeft]; if let n = $0.sourceObjectName { d["sourceObjectName"] = n }; if let t = $0.sourceObjectType { d["sourceObjectType"] = t }; return d } }
            cj["goldenAges"] = ["storedHappiness": Int(civ.goldenAgePoints), "turnsLeftForCurrentGoldenAge": civ.goldenAgeTurns, "numberOfGoldenAges": civ.goldenAgesHad]
            cj["greatPeople"] = ["greatPersonPointsCounter": civ.greatPersonPoints.mapValues { Int($0) }, "pointsForNextGreatPersonCounter": civ.pointsForNextGreatPersonCounter, "pointsForNextGreatGeneralCounter": civ.pointsForNextGreatGeneralCounter, "greatGeneralPointsCounter": civ.greatGeneralPoints, "freeGreatPeople": civ.freeGreatPeople, "pointsForNextGreatGeneral": civ.pointsForNextGreatGeneral,
                                 "mayaLimitedFreeGP": civ.mayaLimitedFreeGP, "longCountGPPool": javaHashMapOrder(civ.longCountGPPool, tableLength: civ.longCountGPPoolTable)]
            // Unciv ReligionState: FoundingReligion / EnhancingReligion while the prophet's beliefs are still to be chosen
            // (ours pendingReligion), else what the religion and pantheon say
            let religionState = civ.pendingReligion == "founding" ? "FoundingReligion" : civ.pendingReligion == "enhancing" ? "EnhancingReligion"
                : civ.religionName != nil ? (civ.religionEnhanced ? "EnhancedReligion" : "Religion") : (civ.pantheonBelief != nil ? "Pantheon" : "None")
            var rm: [String: Any] = ["storedFaith": Int(civ.faithStored), "religionState": religionState, "freeBeliefs": civ.freeBeliefsByType]
            // ReligionManager.foundingCityId (a City.id, null and left out but between the prophet and the beliefs) and
            // shouldChoosePantheonBelief (false and left out): foundReligion(prophet) sets it when the civ had no pantheon,
            // foundReligion(displayName, name) clears both (ReligionManager.kt:318-322, 485-490) - ours kept as
            // Civilization.shouldChoosePantheonBelief, a founding civ with no pantheon in a game from before it was
            if let id = civ.foundingCityId { rm["foundingCityId"] = state.uncivCityId(id) }
            if civ.shouldChoosePantheonBelief ?? (civ.pendingReligion == "founding" && civ.religionName == nil && civ.pantheonBelief == nil) { rm["shouldChoosePantheonBelief"] = true }
            if civ.religionName != nil || civ.pantheonBelief != nil {
                let name = civ.religionName ?? civ.pantheonBelief!   // Unciv names a pantheon after its belief
                // Unciv Religion.addBeliefs appends each belief to founderBeliefs (Founder, Enhancer) or followerBeliefs (Pantheon,
                // Follower) in the order chosen (Religion.kt:80-89), and foundReligion starts the religion from the pantheon's
                // getAllBeliefsOrdered() (ReligionManager.kt:475-480) - religionBeliefs holds that order; the pantheon goes first
                // only when it is not among them (a pantheon of its own). Ours always put the pantheon first, so a religion
                // whose pantheon was chosen with its follower belief (["Religious Community", "Desert Folklore"]) went out reordered.
                let founder = civ.religionBeliefs.filter { rs.beliefs[$0]?.type == "Founder" || rs.beliefs[$0]?.type == "Enhancer" }
                var follower = civ.religionBeliefs.filter { rs.beliefs[$0]?.type == "Follower" || rs.beliefs[$0]?.type == "Pantheon" }
                if let p = civ.pantheonBelief, !follower.contains(p) { follower.insert(p, at: 0) }
                // ...but both lists are HashSet<String>s (Religion.kt:22-23), so libGDX writes them in their walk - bucket by
                // bucket, the order above only inside a bucket (javaHashMapOrder). The 4.22.15 deity klon game's turn 80
                // (Christianity: "Defender of the Faith" bucket 5 before "Church Property" bucket 15) showed it; the earlier
                // references happened to choose their beliefs in bucket order.
                var rj: [String: Any] = ["name": name, "foundingCivName": civ.nation, "founderBeliefs": javaHashMapOrder(founder), "followerBeliefs": javaHashMapOrder(follower)]
                if civ.religionName != nil { rj["displayName"] = civ.religionDisplayName ?? name }
                let foundingTurn = civ.religionFoundingTurn ?? 0   // Unciv 4.22.12 Religion.foundingTurn - the pantheon's and the religion's alike
                if foundingTurn != 0 { rj["foundingTurn"] = foundingTurn }
                // not rm["religion"]: Unciv's ReligionManager.religion is @Transient (ReligionManager.kt:32-33), set from
                // gameInfo.religions by name on load
                religions[name] = rj
                // ...but a pantheon belief chosen with the religion never was a pantheon (foundPantheon's put: religionsOrder); a game
                // from before the order was kept holds neither name and writes it as it always did
                if let r = civ.religionName, let p = civ.pantheonBelief, state.religionsOrder.contains(p) || !state.religionsOrder.contains(r) {
                    var pj: [String: Any] = ["name": p, "foundingCivName": civ.nation, "founderBeliefs": [String](), "followerBeliefs": [p]]
                    if foundingTurn != 0 { pj["foundingTurn"] = foundingTurn }
                    religions[p] = pj
                }   // the pantheon keeps its own entry
            }
            cj["religionManager"] = rm
            cj["victoryManager"] = ["currentsSpaceshipParts": civ.spaceshipParts, "hasEverWonDiplomaticVote": civ.hasEverWonDiplomaticVote]
            cj["ruinsManager"] = ["lastChosenRewards": civ.lastRuinRewards]
            cj["civConstructions"] = ["boughtItemsWithIncreasingPrice": civ.boughtWithIncreasingPrice, "builtItemsWithIncreasingCost": civ.builtItemsWithIncreasingCost,
                                      "freeBuildings": Dictionary(civ.freeBuildingsOfCities.map { (state.uncivCityId($0.key), javaStringSet("civ:\(civ.nation)/civConstructions/freeBuildings/\(state.uncivCityId($0.key))", $0.value)) }, uniquingKeysWith: { a, _ in a }),
                                      "freeStatBuildingsProvided": Dictionary(uniqueKeysWithValues: civ.freeStatBuildingsProvided.map { ($0.key, javaStringSet("civ:\(civ.nation)/civConstructions/freeStatBuildingsProvided/\($0.key)", $0.value.map { state.uncivCityId($0) })) }),
                                      "freeSpecificBuildingsProvided": Dictionary(uniqueKeysWithValues: civ.freeSpecificBuildingsProvided.map { ($0.key, javaStringSet("civ:\(civ.nation)/civConstructions/freeSpecificBuildingsProvided/\($0.key)", $0.value.map { state.uncivCityId($0) })) })] as [String: Any]
            for (field, order, counter) in [("builtItemsWithIncreasingCost", civ.builtItemsOrder, civ.builtItemsWithIncreasingCost), ("boughtItemsWithIncreasingPrice", civ.boughtItemsOrder, civ.boughtWithIncreasingPrice)] where counter.count > 1 {
                let known = order.filter { counter[$0] != nil }   // Counter order (Counter.kt:82-87); a key the order lacks after it
                keyOrders["civilizations/\(civs.count)/civConstructions/\(field)"] = known + counter.keys.filter { !known.contains($0) }.sorted()
            }
            cj["totalCultureForContests"] = civ.totalCultureForContests; cj["totalFaithForContests"] = civ.totalFaithForContests; cj["numMinorCivsAttacked"] = civ.numMinorCivsAttacked
            cj["espionageManager"] = ["spyList": civ.spies.map { spy -> [String: Any] in
                var sj: [String: Any] = ["name": spy.name, "action": spy.action, "turnsRemainingForAction": spy.turnsRemaining, "progressTowardsStealingTech": Int(spy.progress)]
                if spy.rank != 1 { sj["rank"] = spy.rank }   // Spy.rank = 1 (Spy.kt:40), left out at its default
                if let cid = spy.cityId, let c = state.city(cid) { sj["location"] = hex(c.coord) }
                return sj
            }, "erasSpyEarnedFor": civ.spiesGrantedOrder.filter { civ.spiesGranted.contains($0) } + civ.spiesGranted.subtracting(civ.spiesGrantedOrder).sorted { rs.eraIndex($0) < rs.eraIndex($1) }]
            // dismissedShouldMoveSpies is not written: Unciv's is @Transient (EspionageManager.kt:21-26), false after every load
            cj["questManager"] = ["assignedQuests": civ.quests.filter { $0.completedBy == nil }.map { q -> [String: Any] in
                let data = state.uncivQuestData(q)
                return ["questName": q.name, "assigner": civ.nation, "assignee": q.assigneeId.flatMap { state.civ($0)?.nation } ?? "", "assignedOnTurn": q.startTurn - 1, "data1": data.data1, "data2": data.data2]
            }, "globalQuestCountdown": civ.globalQuestCountdown, "unitsToKillForCiv": Dictionary(civ.unitsToKillForCiv.compactMap { k, v in state.civ(k).map { ($0.nation, v) } }, uniquingKeysWith: { a, _ in a }), "unitsKilledFromCiv": Dictionary(civ.unitsKilledFromCiv.compactMap { k, v in state.civ(k).map { ($0.nation, Dictionary(v.compactMap { hk, hv in state.civ(hk).map { ($0.nation, javaInteger(hv)) } }, uniquingKeysWith: { a, _ in a })) } }, uniquingKeysWith: { a, _ in a }), "individualQuestCountdown": Dictionary(civ.individualQuestCountdown.compactMap { k, v in state.civ(k).map { ($0.nation, v) } }, uniquingKeysWith: { a, _ in a })]
            cj["notifications"] = civ.notificationItems.enumerated().map { notificationJSON($1, "civilizations/\(civs.count)/notifications/\($0)") }
            // Unciv resolves every alert against its own AlertType enum and refuses the whole save on an unknown
            // one, so our TradeRequest - which Unciv has no name for - is left out rather than exported.
            // Unciv keeps a demand and a Declaration of Friendship for their receiver as popupAlerts (the importer reads them
            // back into pendingDemands / pendingOffers). makeDemand and queueOffer add their alert to an AI's queue as Unciv
            // does, in the order the alerts came; one waiting without it (the headless run's player, a save from before) goes
            // after the queue, in the order it was made
            // Each value as Unciv writes it (uncivAlertValue: a civ by its name, a recaptured civilian by its tile...)
            // A Declaration of Friendship to the player waits as our TradeRequest alert (queueOffer): Unciv's
            // `otherCiv.popupAlerts.add(PopupAlert(DeclarationOfFriendship, civID))` (DiplomacyAutomation.kt:46), in its place
            var friendshipOffers: [Int: TradeOffer] = [:]
            for o in state.pendingOffers where o.to == civ.id && o.give.friendship && o.want.friendship { friendshipOffers[o.id] = o }
            var alerts: [(type: String, value: String)] = civ.popupAlerts.compactMap { a -> (type: String, value: String)? in
                if a.type == .TradeRequest {
                    guard let o = Int(a.value).flatMap({ friendshipOffers[$0] }), let from = state.civ(o.from) else { return nil }
                    return (AlertType.DeclarationOfFriendship.rawValue, from.nation)
                }
                return (a.type.rawValue, state.uncivAlertValue(a, uncivPos: { c in frame.unciv(col: c.offsetCol, row: c.offsetRow) }))
            }
            var waiting: [(id: Int, type: String, value: String)] = state.pendingDemands.filter { $0.to == civ.id }.compactMap { d in state.civ(d.from).map { (d.id, d.demand.demandAlert.rawValue, $0.nation) } }
            waiting += state.pendingOffers.filter { $0.to == civ.id && $0.give.friendship && $0.want.friendship }.compactMap { o in state.civ(o.from).map { (o.id, AlertType.DeclarationOfFriendship.rawValue, $0.nation) } }
            // the alert for it is already there: one waiting per alert of its kind and civ (two Declarations from one civ, two alerts)
            var placed: [String: Int] = [:]
            for a in alerts { placed[a.type + "@" + a.value, default: 0] += 1 }
            for w in waiting.sorted(by: { $0.id < $1.id }) {
                let k = w.type + "@" + w.value
                if let n = placed[k], n > 0 { placed[k] = n - 1 } else { alerts.append((w.type, w.value)) }
            }
            cj["popupAlerts"] = alerts.map { ["type": $0.type, "value": $0.value] }
            cj["flagsCountdown"] = civ.civFlags
            let civPathHere = "civilizations/\(civs.count)"
            keyOrders[civPathHere + "/flagsCountdown"] = javaInsertionKeys(civ.civFlagsOrder, civ.civFlags.keys)
            keyOrders[civPathHere + "/tech/techsInProgress"] = javaInsertionKeys(civ.techsInProgressOrder, techsInProgress.keys)
            keyOrders[civPathHere + "/civConstructions/freeStatBuildingsProvided"] = javaInsertionKeys(civ.freeStatBuildingsOrder, civ.freeStatBuildingsProvided.keys)
            keyOrders[civPathHere + "/civConstructions/freeSpecificBuildingsProvided"] = javaInsertionKeys(civ.freeSpecificBuildingsOrder, civ.freeSpecificBuildingsProvided.keys)
            do {   // freeBuildings by Unciv city id: the ids in the order our cities went in
                let present = Set(civ.freeBuildingsOfCities.keys)
                var seen = Set<Int>(), known: [String] = []
                for id in civ.freeBuildingsOrder where present.contains(id) && seen.insert(id).inserted { known.append(state.uncivCityId(id)) }
                keyOrders[civPathHere + "/civConstructions/freeBuildings"] = present.subtracting(seen).map { state.uncivCityId($0) }.sorted() + known
            }
            keyOrders[civPathHere + "/questManager/unitsToKillForCiv"] = civNames(civ.unitsToKillPutOrder, civ.unitsToKillForCiv.keys)
            keyOrders[civPathHere + "/questManager/unitsKilledFromCiv"] = civNames(civ.unitsKilledOrder, civ.unitsKilledFromCiv.keys)
            for (attacker, inner) in civ.unitsKilledFromCiv { if let n = state.civ(attacker)?.nation { keyOrders[civPathHere + "/questManager/unitsKilledFromCiv/" + n] = civNames(civ.unitsKilledInnerOrder[attacker] ?? [], inner.keys) } }
            // lastSeenImprovement's "(x,y)" keys: a tile the order lacks first, by row then column as before
            if civ.lastSeenImprovement.count > 1 {
                func key(_ c: HexCoord) -> String { let p = frame.unciv(col: c.offsetCol, row: c.offsetRow); return "(\(p.x),\(p.y))" }
                let present = Set(civ.lastSeenImprovement.keys)
                var seen = Set<HexCoord>(), known: [String] = []
                for c in civ.lastSeenImprovementOrder where present.contains(c) && seen.insert(c).inserted { known.append(key(c)) }
                let rest = present.subtracting(seen).map { frame.unciv(col: $0.offsetCol, row: $0.offsetRow) }.sorted { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }.map { "(\($0.x),\($0.y))" }
                keyOrders[civPathHere + "/lastSeenImprovement"] = rest + known
            }
            // Unciv Civilization.disabledCityConstructions, City.disabledConstructions and CityReligionManager.religionsAtSomePointAdopted
            // are HashSets (Civilization.kt:220, City.kt:90, CityReligionManager.kt:23), written in their walk - the order
            // each got its names in inside a bucket. Ours wrote them sorted
            if !civ.disabledCivConstructions.isEmpty { cj["disabledCityConstructions"] = javaHashMapOrder(javaInsertionKeys(civ.disabledCivConstructionsOrder, civ.disabledCivConstructions)) }
            let ids: [String: String] = ["Score": "S", "Population": "N", "Growth": "C", "Production": "P", "Gold": "G", "Territory": "T", "Force": "F", "Happiness": "H", "Technologies": "W", "Culture": "A", "Tiles Explored": "E"]
            var history: [String: String] = [:]
            for (turn, row) in civ.statsHistory { history["\(turn)"] = GameState.allRankingTypes.compactMap { t in row[t].map { "\(ids[t] ?? "S")\($0)" } }.joined() }
            cj["statsHistory"] = history
            var diplo: [String: Any] = [:]
            // Unciv's meeting is mutual (DiplomacyFunctions.makeCivilizationsMeet gives each side a DiplomacyManager), a
            // Spectator's too: a civ one side's diplomacy names must name it back, or Unciv's loader stops at the missing
            // manager (CivInfoTransientCache.updateCityStateBonuses' `cityState.getDiplomacyManager(civInfo)!!` for the
            // Spectator, whose own managers were written while no civ's had one for it)
            var others = civ.metCivs
            for o in state.civs where o.id != civ.id && o.metCivs.contains(civ.id) { others.insert(o.id) }
            for otherId in others.sorted() {   // Set<Int>: keep the order in the save fixed
                guard let other = state.civ(otherId), !other.isBarbarian, otherId != civ.id else { continue }
                var d: [String: Any] = ["otherCivName": other.nation, "diplomaticStatus": civ.isAtWar(with: otherId) ? "War" : (civ.defensivePacts.contains(otherId) ? "DefensivePact" : (civ.isCityState && other.protectedCityStates.contains(civ.id) ? "Protector" : "Peace"))]
                var mods: [String: Double] = [:]
                for (k, v) in civ.opinions[otherId] ?? [:] { mods[k] = v }
                d["diplomaticModifiers"] = mods
                // written in the HashMap's walk (writeJSON): the load puts the keys back in file order
                if mods.count > 1 { keyOrders["civilizations/\(civs.count)/diplomacy/\(other.nation)/diplomaticModifiers"] = civ.opinionWalk(otherId) }
                if let ra = civ.totalOfScienceDuringRA[otherId], ra != 0 { d["totalOfScienceDuringRA"] = ra }   // Unciv DiplomacyManager.totalOfScienceDuringRA
                var flags: [String: Int] = civ.diploFlags[otherId] ?? [:]
                flags["PeaceTreaty"] = nil   // Unciv DiplomacyFlags has no PeaceTreaty entry - the treaty goes into `trades` below
                d["flagsCountdown"] = flags
                keyOrders["civilizations/\(civs.count)/diplomacy/\(other.nation)/flagsCountdown"] = javaInsertionKeys(civ.diploFlagsOrder[otherId] ?? [], flags.keys)
                // A major's manager keeps an influence too: Unciv makePeaceOneSide's "Other City-States that are not our ally"
                // walks every known civ, majors included (no isCityState there, DiplomacyManager.kt:631-632), so a major at
                // war with the one a city-state made peace with holds -10 toward that city-state - written like any other
                // field (space t=100: three majors' -10 toward Singapore, Kathmandu, Sydney). Nothing reads it.
                if civ.isCityState || civ.influence[otherId] != nil { d["influence"] = civ.influence[otherId] ?? 0 }
                // hasOpenBorders is not written: Unciv's is @Transient (DiplomacyManager.kt:204-207), recomputed from the trades
                // on load (GameInfo.kt:760-764, updateHasOpenBorders :587-590)
                if let sm = civ.smoothedOpinion[otherId] { d["smoothedOpinionOfOtherCiv"] = sm }
                if let csm = civ.cachedSmoothedOpinion[otherId] { d["cachedSmoothedOpinionOfOtherCiv"] = csm }
                // Unciv DiplomacyManager.trades: this civ's copy of every trade with the other civ, in the order they were
                // added, each with every offer as that copy holds it - GameState.currentTrades, what the Trades overview
                // lists. A Peace Treaty traded together with a resource or gold per turn sits in that trade's two lists
                // (ourOffers at turnsToPeaceTreaty, theirOffers at peaceTreatyTheirOffersLeft - a PeaceProposal giver's one
                // offer in both lists written twice, as Unciv's save writes it), so the reloaded game cuts it short with its
                // trade (removeUntenableTrades' remakePeaceTreaty) and announces its end with the trade's; a treaty
                // remakePeaceTreaty made at 0 has both offers at 0 until this civ's next end of turn drops it; an immediate
                // offer (gold, an embassy, a city...) stays at -1 until this civ's next end of turn drops its trade. Ours
                // wrote the treaty as a trade of its own ahead of the deals, and left the immediate offers out.
                // Each offer carries its class, as Unciv's Json writes an element of a TradeOffersList (an ArrayList subclass
                // whose element type it cannot know): without it Unciv's reader casts a JsonValue to TradeOffer and throws -
                // no file of ours with a trade in it could be opened
                d["trades"] = (state.currentTrades(civ, withText: false)[otherId] ?? []).map { row -> [String: Any] in
                    func json(_ o: TradeOverviewOffer) -> [String: Any] { UncivSave.tradeOfferJSON(name: o.name, type: o.type, amount: o.amount, duration: o.duration) }
                    return ["ourOffers": row.ours.map(json), "theirOffers": row.theirs.map(json)]
                }
                // DiplomacyManager.diplomaticStatus = DiplomaticStatus.War (DiplomacyManager.kt:211): libGDX's Json leaves a field at
                // the fresh object's value out, so an Unciv save has no diplomaticStatus for a pair at war (read back as War, :689)
                if d["diplomaticStatus"] as? String == "War" { d.removeValue(forKey: "diplomaticStatus") }
                diplo[other.nation] = d
            }
            cj["diplomacy"] = diplo
            cj["tradeRequests"] = state.pendingOffers.filter { $0.to == civ.id && !$0.isFriendshipRequest }.compactMap { offer -> [String: Any]? in
                guard let proposer = state.civ(offer.from) else { return nil }
                return ["requestingCiv": proposer.nation,
                        "trade": ["ourOffers": tradeSideJSON(offer.want, tail: offer.evTailWant, state: state, rs: rs, offer: offer, part: "want"), "theirOffers": tradeSideJSON(offer.give, tail: offer.evTailGive, state: state, rs: rs, offer: offer, part: "give")]]
            }
            var prox: [String: String] = [:]   // Unciv Civilization.proximity: it is not recomputed on load
            // every stored entry, a "None" too: updateProximity stores None for a side with no city (CivInfoTransientCache.kt:
            // 419-422) and the HashMap keeps it - ours left those out
            for (otherId, level) in civ.proximityTo {
                guard otherId != civ.id, let other = state.civ(otherId), !other.isBarbarian, !other.isSpectator else { continue }
                switch Proximity(rawValue: level) ?? .none {
                case .neighbors: prox[other.nation] = "Neighbors"
                case .close: prox[other.nation] = "Close"
                case .far: prox[other.nation] = "Far"
                case .distant: prox[other.nation] = "Distant"
                case .none: prox[other.nation] = "None"
                }
            }
            cj["proximity"] = prox
            // Cities
            var cities: [[String: Any]] = []
            for city in state.cities(of: civ.id) {
                var queue: [String] = []
                if let p = city.currentProduction { queue.append(p.name) } else if !city.convertProductionTo.isEmpty { queue.append(city.convertProductionTo) }
                queue += city.productionQueue.map { $0.name }
                if city.currentProduction != nil && !city.convertProductionTo.isEmpty { queue.append(city.convertProductionTo) }   // the trailing perpetual
                var inProgress: [String: Int] = city.inProgressConstructions
                if let p = city.currentProduction, city.productionStored > 0 || city.workDoneOn == p.name { inProgress[p.name] = Int(city.productionStored) }   // "X":0 too
                var flags: [String: Int] = [:]
                if city.resistanceTurns > 0 { flags["Resistance"] = city.resistanceTurns }
                if city.wltkdTurns > 0 { flags["WeLoveTheKing"] = city.wltkdTurns }
                if city.resourceDemandCooldown >= 0 { flags["ResourceDemand"] = city.resourceDemandCooldown }
                var rj: [String: Any] = ["pressures": city.religionPressure.mapValues { Int($0) }, "isBlockedHolyCity": city.holyCityOf != nil && !city.isHolyCity]
                if let h = city.holyCityOf { rj["religionThisIsTheHolyCityOf"] = h }   // a blocked holy city keeps its religion in Unciv too
                if !city.religionsAtSomePointAdopted.isEmpty { rj["religionsAtSomePointAdopted"] = javaHashMapOrder(javaInsertionKeys(city.religionsAdoptedOrder, city.religionsAtSomePointAdopted)) }
                var cityJSON: [String: Any] = [
                    "location": hex(city.coord), "id": state.uncivCityId(city.id), "name": city.name,   // Unciv City.id (uncivCityId)
                    "foundingCiv": city.originalOwner < 0 ? "" : (state.civ(city.originalOwner)?.nation ?? civ.nation), "previousOwner": state.civ(city.previousOwner)?.nation ?? "", "turnAcquired": city.acquiredTurn, "health": city.health,
                    "population": ["population": city.population, "foodStored": Int(city.foodStored), "specialistAllocations": city.specialists],
                    // CityConstructions.builtBuildings is a HashSet<String> (CityConstructions.kt:96), written in its walk; our list
                    // keeps the order the buildings went in (reapplyJavaHashSetOrders), the walk's order inside a bucket
                    "cityConstructions": ["builtBuildings": javaHashMapOrder(city.buildings), "inProgressConstructions": inProgress, "constructionQueue": queue, "productionOverflow": city.productionOverflow, "currentConstructionIsUserSet": city.currentConstructionIsUserSet,
                                          "freeBuildingsProvidedFromThisCity": city.freeBuildingsProvidedFromThisCity.isEmpty ? [String: [[String: String]]]() : [state.uncivCityId(city.id): javaStringSet("city:\(state.uncivCityId(city.id))/cityConstructions/freeBuildingsProvidedFromThisCity/\(state.uncivCityId(city.id))", city.freeBuildingsProvidedFromThisCity, fresh: city.freeBuildingsFromThisCityCleared)]] as [String: Any],
                    "expansion": ["cultureStored": Int(city.expansionCulture)],
                    "religion": rj,
                    // Unciv City.tiles / workedTiles / lockedTiles are HashSet<HexCoord> (City.kt:104-110) and libGDX's Json writes a
                    // set in its walk; Unciv's reader adds them back in file order, so within a bucket the order we write IS the
                    // order Unciv walks from then on - and the walk settles ties (which of two equal tiles a citizen works, which
                    // sea resource a work boat takes). Ours wrote them sorted by our coordinates: from the same turn-45 state the
                    // Unciv client walked Greece's cities otherwise and reached turn 46 with Athens at 5 food stored where two Unciv
                    // clients had 10 (pure-vs-mixed, new 4242 game, first difference t=93). Now the walks Unciv itself would write.
                    "tiles": state.uncivTileWalk(city).map(hex), "workedTiles": state.workedTilesWalk(city).map(hex), "lockedTiles": state.lockedTilesWalk(city).map(hex),
                    "isBeingRazed": city.razing, "isPuppet": city.isPuppet, "isOriginalCapital": city.isOriginalCapital, "avoidGrowth": city.avoidGrowth, "cityAIFocus": city.cityFocus,
                    "demandedResource": city.demandedResource, "flagsCountdown": flags, "manualSpecialists": city.manualSpecialists, "hasSoldBuildingThisTurn": city.hasSoldBuildingThisTurn, "attackedThisTurn": city.attackedThisTurn,
                    "disabledConstructions": javaHashMapOrder(javaInsertionKeys(city.disabledConstructionsOrder, city.disabledConstructions)), "shouldReassignPopulation": city.shouldReassignPopulation,
                    // Unciv City.resourceStockpiles: the city's own stockpiles (a mod's city-wide stockpiled resources), never written
                    // so far - a load emptied them. A Counter holds no 0 (Counter.put), so none is written
                    "resourceStockpiles": city.resourceStockpiles.filter { $0.value != 0 },
                    "unitToPromotions": Dictionary(uniqueKeysWithValues: city.defaultPromotions.keys.compactMap { k in state.savedUnitPromotions(city, k).map { (k, ["XP": $0.xp, "promotions": javaHashMapOrder($0.promotions), "numberOfPromotions": $0.numberOfPromotions] as [String: Any]) } }), "unitShouldUseSavedPromotion": Dictionary(uniqueKeysWithValues: city.useDefaultPromotions.map { ($0, true) }),
                ]
                // Unciv Counter order (CityReligionManager.pressures, CityPopulationManager.specialistAllocations)
                let cityPath = "civilizations/\(civs.count)/cities/\(cities.count)"
                // the order the HashMap got its keys, for the walk's order inside a bucket (hashMapWalks)
                keyOrders["\(cityPath)/cityConstructions/inProgressConstructions"] = city.inProgressOrder.filter { inProgress[$0] != nil }
                keyOrders["\(cityPath)/religion/pressures"] = city.orderedPressureKeys
                keyOrders["\(cityPath)/population/specialistAllocations"] = city.orderedSpecialistKeys
                keyOrders["\(cityPath)/flagsCountdown"] = javaInsertionKeys(city.flagsOrder, flags.keys)
                keyOrders["\(cityPath)/unitToPromotions"] = javaInsertionKeys(city.defaultPromotionsOrder, ((cityJSON["unitToPromotions"] as? [String: Any]) ?? [:]).keys)
                keyOrders["\(cityPath)/unitShouldUseSavedPromotion"] = javaInsertionKeys(city.useDefaultPromotionsOrder, city.useDefaultPromotions)
                // Unciv City.connectedToCapitalStatus (City.kt:180), written as Json writes a non-default field: a load's
                // updateCitiesConnectedToCapital(initialSetup = true) takes the old connections from it, so without it every
                // connected city was announced "[X] has been connected to your capital!" again on the next load
                if city.connectedToCapital { cityJSON["connectedToCapitalStatus"] = true }
                cities.append(cityJSON)
            }
            cj["cities"] = cities
            // Unciv's walk of the civ's maps: diplomacy (a HashMap: bucket by bucket, met order inside a bucket), the
            // spaceship parts and the great person counters (Counters: first-added order)
            let civPath = "civilizations/\(civs.count)"
            keyOrders["\(civPath)/diplomacy"] = state.diplomacyOrder(civ.id).compactMap { state.civ($0)?.nation }
            keyOrders["\(civPath)/victoryManager/currentsSpaceshipParts"] = civ.spaceshipPartsInOrder
            keyOrders["\(civPath)/greatPeople/greatPersonPointsCounter"] = civ.greatPersonOrder
            keyOrders["\(civPath)/greatPeople/greatGeneralPointsCounter"] = civ.greatGeneralOrder
            // GreatPersonManager's pointsForNextGreatPersonCounter and pointsForNextGreatGeneralCounter, Counters (LinkedHashMaps):
            // the order their keys first went in (pointsForNextGreatPersonOrder / pointsForNextGreatGeneralOrder) - "Great
            // General" first from migrateGreatGeneralPools (BackwardCompatibility.kt:60-66), a great admiral's pool when its
            // first points come (GreatPersonManager.kt:69-70), a pool of great people on getPointsRequiredForGreatPerson's
            // first read (:61-62). Ours wrote the second alphabetically and the first's other keys sorted after "Great General".
            // A key the order lacks (a save from before it was kept) goes first, "Great General" ahead of the rest.
            func counterKeys(_ order: [String], _ counter: [String: Int]) -> [String] {
                let known = order.filter { counter[$0] != nil }, knownSet = Set(known)
                let rest = counter.keys.filter { !knownSet.contains($0) }
                return (rest.contains("Great General") ? ["Great General"] : []) + rest.filter { $0 != "Great General" }.sorted() + known
            }
            keyOrders["\(civPath)/greatPeople/pointsForNextGreatPersonCounter"] = counterKeys(civ.pointsForNextGreatPersonOrder, civ.pointsForNextGreatPersonCounter)
            keyOrders["\(civPath)/greatPeople/pointsForNextGreatGeneralCounter"] = counterKeys(civ.pointsForNextGreatGeneralOrder, civ.pointsForNextGreatGeneralCounter)
            // HashMaps keyed by civ name, in the order their keys were put in: QuestManager.individualQuestCountdown -
            // seedIndividualQuestsCountdowns' walk of getAliveMajorCivs() (QuestManager.kt:211-228), a major seeded later last -
            // and Civilization.proximity - every updateProximity's put (CivInfoTransientCache.kt:411-480), from each founding's
            // walk over the living majors and city-states (CityFounder.kt:75-86). Ours wrote both in the civ list's order, which
            // is theirs only while every civ founds its first city in that order and none is seeded late.
            keyOrders["\(civPath)/questManager/individualQuestCountdown"] = state.civNamesInPutOrder(civ.individualQuestCountdownOrder, civ.individualQuestCountdown.keys)
            keyOrders["\(civPath)/proximity"] = state.civNamesInPutOrder(civ.proximityOrder, civ.proximityTo.keys)
            civs.append(cj)
        }

        var gameParameters: [String: Any] = [
            "difficulty": state.settings.difficulty, "speed": state.settings.speed,
            // Unciv writes gameParameters.players as the game was set up (GameStarter never changes it); a game with no
            // seats (an old save of ours) writes its major civs
            "players": state.settings.players.isEmpty ? state.civs.filter { $0.isMajor }.map { ["chosenCiv": $0.nation, "playerType": $0.isPlayer ? "Human" : "AI", "playerId": $0.playerUserId ?? ""] }
                : state.settings.players.map { ["chosenCiv": $0.chosenCiv, "playerType": $0.isHuman ? "Human" : "AI", "playerId": $0.playerId] },
            // Unciv's GameStarter reads these and leaves them as set up (GameStarter.kt:276-346 - a random count is drawn
            // into a local), and GameSetupInfo(gameInfo) clones them for Start new game; a game with no seats (an old
            // save of ours) writes the city-states it has
            "numberOfCityStates": state.settings.players.isEmpty ? state.civs.filter { $0.isCityState }.count : (state.settings.cityStateCount >= 0 ? state.settings.cityStateCount : 6),
            "randomNumberOfPlayers": state.settings.randomNumberOfPlayers, "minNumberOfPlayers": state.settings.minNumberOfPlayers, "maxNumberOfPlayers": state.settings.maxNumberOfPlayers,
            "randomNumberOfCityStates": state.settings.randomNumberOfCityStates, "minNumberOfCityStates": state.settings.minNumberOfCityStates, "maxNumberOfCityStates": state.settings.maxNumberOfCityStates,
            "enableRandomNationsPool": state.settings.enableRandomNationsPool, "randomNationsPool": state.settings.randomNationsPool,
            "godMode": state.settings.godMode, "anyoneCanSpectate": state.settings.anyoneCanSpectate,
            "noCityRazing": state.settings.noCityRazing, "noBarbarians": !state.settings.barbarians, "ragingBarbarians": state.settings.ragingBarbarians,
            "oneCityChallenge": state.settings.oneCityChallenge, "nuclearWeaponsEnabled": state.settings.nuclearWeaponsEnabled, "espionageEnabled": state.settings.espionageEnabled,
            "noStartBias": state.settings.noStartBias, "shufflePlayerOrder": state.settings.shufflePlayerOrder,
            // Unciv's victoryTypes is a list, filled in the ruleset's order (NewGameScreen, quickstartNewGame's selectableVictories);
            // ours is a set, written in that order (a victory the ruleset lacks after it) where it was alphabetical
            "victoryTypes": rs.victories.map(\.name).filter { state.settings.victoryTypes.contains($0) } + state.settings.victoryTypes.subtracting(rs.victories.map(\.name)).sorted(), "startingEra": state.settings.startingEra.isEmpty ? rs.ancientEra.name : state.settings.startingEra,
            "isOnlineMultiplayer": state.settings.isOnline, "baseRuleset": state.settings.baseRuleset, "mods": state.settings.mods,
            "maxTurns": state.settings.maxTurns,
            // the online game's timers and the statistics screens' switches (Unciv GameParameters)
            "minutesUntilSkipTurn": state.settings.minutesUntilSkipTurn,
            "minutesUntilForceResign": state.settings.minutesUntilForceResign, "minutesRecoveredPerTurn": state.settings.minutesRecoveredPerTurn,
            "showDemographics": state.settings.showDemographics, "showRankings": state.settings.showRankings, "showCharts": state.settings.showCharts,
            "hideOtherCivilizationStats": state.settings.hideOtherCivilizationStats, "showAdditionalRankingTypes": state.settings.showAdditionalRankingTypes,
        ]
        // Unciv showCivilizationStats (Boolean?, GameParameters.kt:41-48): the field is written only once set (libGDX leaves a null
        // field out); its setter copies the value to the deprecated showVictoryStats (true by default, written only when false)
        if state.settings.showCivilizationStatsSet { gameParameters["showCivilizationStats"] = state.settings.showCivilizationStats }
        if !state.settings.showCivilizationStats { gameParameters["showVictoryStats"] = false }
        // Unciv GameParameters.multiplayerServerUrl (String?, null left out): the server the game was downloaded from
        if let url = state.settings.multiplayerServerUrl { gameParameters["multiplayerServerUrl"] = url }
        // Unciv GameParameters.acceptedModCheckErrors ("" left out): the mod problems accepted when the game was started
        if !state.settings.acceptedModCheckErrors.isEmpty { gameParameters["acceptedModCheckErrors"] = state.settings.acceptedModCheckErrors }
        let encampments: [[String: Any]] = state.encampments.map { ["position": hex($0.position), "countdown": $0.countdown, "spawnedUnits": $0.spawnedUnits, "destroyed": $0.destroyed] }
        var root: [String: Any] = [
            "version": ["number": compatibilityNumber, "createdWith": createdWith],
            "civilizations": civs, "barbarians": ["encampments": encampments], "religions": religions,
            "difficulty": state.settings.difficulty, "tileMap": tileMap, "gameParameters": gameParameters,
            "turns": state.turn - 1,   // Unciv counts turns from 0
            "oneMoreTurnMode": state.oneMoreTurnMode, "currentPlayer": state.currentHuman.nation,
            "currentTurnStartTime": Int(state.currentTurnStartTime > 0 ? state.currentTurnStartTime : Date().timeIntervalSince1970 * 1000), "gameId": state.settings.gameId ?? exportGameId(seed: state.settings.seed), "checksum": "",
            "diplomaticVictoryVotesCast": Dictionary(uniqueKeysWithValues: state.diplomaticVictoryVotesCast.compactMap { k, v -> (String, Any)? in guard let voter = state.civ(k) else { return nil }; return (voter.nation, v >= 0 ? (state.civ(v)?.nation ?? NSNull()) : NSNull()) }), "diplomaticVictoryVotesProcessed": state.diplomaticVictoryVotesProcessed, "historyStartTurn": state.historyStartTurn - 1, "unitNamesTaken": state.unitNamesTaken,
        ]
        // Unciv GameInfo.lastUnitId (private, saved): getNextUnitId's ++lastUnitId never hands out an id a unit holds. A game
        // read from Unciv carries Unciv's own counter back unchanged; one started here numbers units from the game's one
        // counter, so its last id is at least every unit's; 0 made Unciv rebuild it from the map (BackwardCompatibility.
        // ensureUnitIds → ensureLastUnitId, GameInfo.kt:229-233)
        root["lastUnitId"] = state.lastUnitId ?? max(state.nextId - 1, state.units.map(\.id).max() ?? 0)
        // libGDX Json leaves a field that holds its default out: Civilization.playerId and Player.playerId default to "", so
        // an AI seat's file has none (what Unciv writes; uncivserver.xyz's UncivSave schema takes a playerId as a UUID)
        func withoutEmptyPlayerId(_ list: Any?) -> [[String: Any]]? {
            (list as? [[String: Any]])?.map { var d = $0; if (d["playerId"] as? String)?.isEmpty == true { d["playerId"] = nil }; return d }
        }
        if let civs = withoutEmptyPlayerId(root["civilizations"]) { root["civilizations"] = civs }
        if var gp = root["gameParameters"] as? [String: Any], let players = withoutEmptyPlayerId(gp["players"]) { gp["players"] = players; root["gameParameters"] = gp }
        if let v = state.victoryData, let winner = state.civ(v.winningCiv) { root["victoryData"] = ["winningCiv": winner.nation, "victoryType": v.victoryType, "victoryTurn": v.victoryTurn] }
        keyOrders["diplomaticVictoryVotesCast"] = civNames(state.votesCastOrder, state.diplomaticVictoryVotesCast.keys)
        // GameInfo.religions (a HashMap, GameInfo.kt:109) in the order its names went in: foundPantheon's `religions[beliefName]`
        // and foundReligion's `religions[name]` (ReligionManager.kt:148, 483) - GameState.religionsOrder. Ours wrote them sorted.
        keyOrders["religions"] = javaInsertionKeys(state.religionsOrder, religions.keys)
        // Unciv 5.0.7 GameInfo.internationalProjects: one entry per such building of the ruleset (initializeInternationalProjects)
        var projects: [String: Any] = [:]
        for b in state.rs.buildings.values where b.isInternationalProject {
            guard let p = state.internationalProject(b.name) else { continue }
            var d: [String: Any] = ["name": p.name]
            var given: [String: Any] = [:]
            for (id, n) in p.contributions { if let nation = state.civ(id)?.nation { given[nation] = n } }
            if !given.isEmpty { d["contributions"] = given }
            if p.isClaimed { d["isClaimed"] = true }
            projects[b.name] = d
        }
        if !projects.isEmpty { root["internationalProjects"] = projects }
        var peaks: [String: Int] = [:]
        for civ in state.civs where civ.lastSeenImprovementPeak > civ.lastSeenImprovement.count { peaks["civ:\(civ.nation)/lastSeenImprovement"] = civ.lastSeenImprovementPeak }
        for city in state.cities where city.inProgressPeak > 0 {
            peaks["city:\(state.uncivCityId(city.id))/cityConstructions/inProgressConstructions"] = city.inProgressPeak
        }
        // each DiplomacyManager.flagsCountdown: flags run out every turn (DiplomacyTurnManager) while others are put, so the
        // table a turn grew stays bigger than what the map holds when it is written
        for civ in state.civs {
            for (other, peak) in civ.diploFlagsPeak where peak > (civ.diploFlags[other]?.count ?? 0) {
                if let n = state.civ(other)?.nation { peaks["civ:\(civ.nation)/diplomacy/\(n)/flagsCountdown"] = peak }
            }
        }
        let tables = hashMapWalks(root, &keyOrders, tables: state.uncivMapTables, peaks: peaks).merging(clonedSets) { a, _ in a }
        return (root, keyOrders, tables)
    }

    /// java.util.HashMap's walk (HashMap.HashIterator): bucket by bucket - `(h ^ (h >>> 16)) & (table length - 1)` - and in
    /// a bucket the order the keys were put in (`keys` is that order). The table starts at 16 and doubles once the map holds
    /// more than three quarters of it (javaHashMapOrder, for any key hash).
    /// `grownFor`: the most keys the map has held since its table was made (a HashMap never shrinks its table).
    static func javaHashWalk<K>(_ keys: [K], hash: (K) -> Int32, tableLength: Int = 16, grownFor: Int = 0) -> [K] {
        var capacity = max(1, tableLength)
        while max(keys.count, grownFor) > capacity * 3 / 4 { capacity <<= 1 }
        let mask = Int32(capacity - 1)
        return keys.enumerated().map { (i, k) -> (Int32, Int, K) in
            let h = hash(k)
            return ((h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 16)) & mask, i, k)
        }.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }.map { $0.2 }
    }

    /// The HashMaps libGDX writes in their own walk (Json.writeValue: `for (entry in map.entrySet())`), which ours wrote with
    /// their keys sorted (or a civ map in the civ list's order): GameInfo.religions (GameInfo.kt:109),
    /// diplomaticVictoryVotesCast (:124), Civilization.flagsCountdown / proximity / statsHistory (CivRankingHistory.kt:31-37, Int
    /// keys) / lastSeenImprovement (LastSeenImprovement.kt:19-24, HexCoord keys: `31 * x + y`), DiplomacyManager.flagsCountdown,
    /// TechManager.techsInProgress, CivConstructions' three free building maps, QuestManager's unitsToKillForCiv /
    /// unitsKilledFromCiv / individualQuestCountdown, City.flagsCountdown / unitToPromotions / unitShouldUseSavedPromotion,
    /// CityConstructions.inProgressConstructions, MapUnit.abilityToTimesUsed / statusMap. A bucket's own order is the order the
    /// keys went in, which the game keeps beside each map (javaInsertionOrder, City.inProgressOrder, GameState.religionsOrder)
    /// and the caller gives in `orders`. A game read from an Unciv file starts from the file's order (importGame:
    /// importHashMapOrders, as libGDX puts the keys back one by one); only a key no order knows - a save of ours from
    /// before the order was kept - goes first, sorted (javaInsertionKeys).
    ///
    /// The table is 16, doubled as the map grows, for a map put together key by key - a load's (libGDX: `new HashMap()`, then
    /// put after put) and the game's own - but every Next Turn plays a GameInfo.clone (WorldScreen.nextTurn), and the clones
    /// copy most of these maps with Java putAll into a fresh HashMap or with HashMap(map): JDK 19 putMapEntries sizes the
    /// table tableSizeFor(ceil(n / 0.75)) first - 2 buckets for one key, 4 for two or three, 8 for four to six - and puts the
    /// keys in the old walk's order (City.kt:208, CityConstructions.kt:113, Civilization.kt:330/335/347,
    /// DiplomacyManager.kt:273, TechManager.kt:83, QuestManager.kt:77/79/81, GameInfo.kt:212, MapUnit.kt:236,
    /// CivRankingHistory.kt:17); MapUnit's statusMap goes into `HashMap((n * 4 + 2) / 3)` (MapUnit.kt:240) - one bucket when
    /// empty. GameInfo.religions (`putAll` of a Sequence: put by put, GameInfo.kt:205) and the outer unitsKilledFromCiv
    /// (`[attacker] = ...`) are put together key by key again, and City.clone shares unitToPromotions and
    /// unitShouldUseSavedPromotion with the original (City.kt:215-216). `tables` (GameState.uncivMapTables) is the game's
    /// last clone, by the map's own name (`civ:<name>/...`, `city:<id>/...`, `unit:<id>/...`, `game/...`): its keys walk in
    /// that table, grown with the map (cloneAwareWalk). A map walked with `keepsOrder` already has the clone's order at the
    /// head of the game's own (GameState.adoptCloneTables), so a key removed and put again since stays last; for the
    /// others the clone's keys go first here. Returns what a clone of this game would make of them.
    @discardableResult
    ///
    /// `peaks`: by the map's name, the most keys a map has held since its last clone or load, where it held more than it
    /// holds now - the table it grew to stays (HashMap.removeNode never shrinks it): Civilization.lastSeenImprovementPeak.
    static func hashMapWalks(_ root: [String: Any], _ orders: inout [String: [String]], tables: [String: UncivMapTable] = [:], peaks: [String: Int] = [:]) -> [String: UncivMapTable] {
        var cloned: [String: UncivMapTable] = [:]
        /// The table a clone gives the map for `n` keys - nil where it puts them key by key (a fresh HashMap: 16) or shares it
        enum Copy { case putAll, byPut, statusMap }
        func walk(_ path: String, _ id: String, _ base: [String], copy: Copy, keepsOrder: Bool = false, hash: ((String) -> Int32)? = nil) {
            let w = cloneAwareWalk(base, tables[id], keepsOrder: keepsOrder, hash: hash, grownFor: peaks[id] ?? 0)
            if w.count > 1 { orders[path] = w }
            switch copy {
            case .putAll: if !w.isEmpty { cloned[id] = UncivMapTable(table: javaPutAllTableLength(w.count), order: w) }   // putMapEntries on no table: none for an empty map
            case .statusMap: cloned[id] = UncivMapTable(table: javaTableSizeFor((w.count * 4 + 2) / 3), order: w)
            case .byPut: break
            }
        }
        func strings(_ path: String, _ id: String, _ value: Any?, copy: Copy = .putAll, keepsOrder: Bool = false) {
            guard let d = value as? [String: Any] else { return }
            let given = (orders[path] ?? []).filter { d[$0] != nil }
            let base = given + d.keys.filter { !given.contains($0) }.sorted()
            walk(path, id, base, copy: copy, keepsOrder: keepsOrder)
        }
        strings("religions", "game/religions", root["religions"], copy: .byPut)
        // the maps whose put order the game keeps start it from the last clone's walk (GameState.adoptCloneTables): keepsOrder
        strings("diplomaticVictoryVotesCast", "game/diplomaticVictoryVotesCast", root["diplomaticVictoryVotesCast"], keepsOrder: true)
        func unit(_ path: String, _ u: Any?) {
            guard let u = u as? [String: Any] else { return }
            let id = "unit:\((u["id"] as? Int).map { String($0) } ?? path)"
            strings(path + "/abilityToTimesUsed", id + "/abilityToTimesUsed", u["abilityToTimesUsed"], keepsOrder: true)
            strings(path + "/statusMap", id + "/statusMap", u["statusMap"] ?? [String: Any](), copy: .statusMap, keepsOrder: true)   // left out when empty
        }
        let tileMap = root["tileMap"] as? [String: Any]
        for (i, t) in ((tileMap?["tileList"] as? [[String: Any]]) ?? []).enumerated() where t["militaryUnit"] != nil || t["civilianUnit"] != nil || t["airUnits"] != nil {
            let tp = "tileMap/tileList/\(i)"
            unit(tp + "/militaryUnit", t["militaryUnit"]); unit(tp + "/civilianUnit", t["civilianUnit"])
            for (k, a) in ((t["airUnits"] as? [Any]) ?? []).enumerated() { unit(tp + "/airUnits/\(k)", a) }
        }
        for (ci, c) in ((root["civilizations"] as? [[String: Any]]) ?? []).enumerated() {
            let cp = "civilizations/\(ci)"
            let cid = "civ:" + ((c["civName"] as? String) ?? cp)
            for f in ["flagsCountdown", "proximity"] { strings(cp + "/" + f, cid + "/" + f, c[f], keepsOrder: true) }
            if let h = c["statsHistory"] as? [String: Any] {   // Integer.hashCode: the turn; put turn by turn
                let turns = h.keys.compactMap { Int($0) }.sorted().map { String($0) }
                walk(cp + "/statsHistory", cid + "/statsHistory", turns, copy: .putAll, hash: { Int32(truncatingIfNeeded: Int($0) ?? 0) })
            }
            if let l = c["lastSeenImprovement"] as? [String: Any] {   // "(x,y)" of a HexCoord, data class hash 31 * x + y
                func coord(_ k: String) -> (Int32, Int32) {
                    let p = k.trimmingCharacters(in: CharacterSet(charactersIn: "()")).split(separator: ",").map { Int32($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
                    return (p.first ?? 0, p.count > 1 ? p[1] : 0)
                }
                // the order the civ saw the tiles in (exportJSON), else by row then column
                let given = (orders[cp + "/lastSeenImprovement"] ?? []).filter { l[$0] != nil }
                let keys = given.count == l.count ? given : l.keys.sorted { let a = coord($0), b = coord($1); return a.1 != b.1 ? a.1 < b.1 : a.0 < b.0 }
                walk(cp + "/lastSeenImprovement", cid + "/lastSeenImprovement", keys, copy: .putAll, keepsOrder: given.count == l.count, hash: { let p = coord($0); return p.0 &* 31 &+ p.1 })
            }
            strings(cp + "/tech/techsInProgress", cid + "/tech/techsInProgress", (c["tech"] as? [String: Any])?["techsInProgress"], keepsOrder: true)
            let cc = c["civConstructions"] as? [String: Any]
            for f in ["freeBuildings", "freeStatBuildingsProvided", "freeSpecificBuildingsProvided"] { strings(cp + "/civConstructions/" + f, cid + "/civConstructions/" + f, cc?[f], keepsOrder: true) }
            let qm = c["questManager"] as? [String: Any]
            for f in ["unitsToKillForCiv", "individualQuestCountdown"] { strings(cp + "/questManager/" + f, cid + "/questManager/" + f, qm?[f], keepsOrder: true) }
            strings(cp + "/questManager/unitsKilledFromCiv", cid + "/questManager/unitsKilledFromCiv", qm?["unitsKilledFromCiv"], copy: .byPut)
            for (k, v) in (qm?["unitsKilledFromCiv"] as? [String: Any]) ?? [:] { strings(cp + "/questManager/unitsKilledFromCiv/" + k, cid + "/questManager/unitsKilledFromCiv/" + k, v, keepsOrder: true) }   // HashMap(unitsKilled)
            for (k, v) in (c["diplomacy"] as? [String: Any]) ?? [:] { strings(cp + "/diplomacy/\(k)/flagsCountdown", cid + "/diplomacy/\(k)/flagsCountdown", (v as? [String: Any])?["flagsCountdown"], keepsOrder: true) }
            for (j, city) in ((c["cities"] as? [[String: Any]]) ?? []).enumerated() {
                let p = cp + "/cities/\(j)"
                let yid = "city:" + ((city["id"] as? String) ?? p)
                strings(p + "/flagsCountdown", yid + "/flagsCountdown", city["flagsCountdown"], keepsOrder: true)
                for f in ["unitToPromotions", "unitShouldUseSavedPromotion"] { strings(p + "/" + f, yid + "/" + f, city[f], copy: .byPut) }   // shared by City.clone
                // the city keeps the order its constructions went in (City.inProgressOrder; GameState.adoptCloneTables)
                strings(p + "/cityConstructions/inProgressConstructions", yid + "/cityConstructions/inProgressConstructions", (city["cityConstructions"] as? [String: Any])?["inProgressConstructions"], keepsOrder: true)
            }
        }
        return cloned
    }

    /// A HashMap's or HashSet's walk: bucket by bucket - `(h ^ (h >>> 16)) & (table length - 1)` - and in a bucket the order
    /// the keys went in. `base` is that order as the game has it (one it keeps, else the keys sorted) in a table of 16, grown
    /// with the map; `cloned`, the map as the game's last GameInfo.clone made it (GameState.uncivMapTables): its table, and
    /// its keys first in the order the clone put them in - the walk of the map it copied - unless `keepsOrder`, where the
    /// game's own order already starts with them (GameState.adoptCloneTables) and a key removed and put again since is last.
    static func cloneAwareWalk(_ base: [String], _ cloned: UncivMapTable?, keepsOrder: Bool, hash: ((String) -> Int32)? = nil, grownFor: Int = 0) -> [String] {
        var keys = base
        var table = 16
        if let c = cloned {
            table = c.table
            if !keepsOrder {
                let present = Set(base)
                let kept = c.order.filter { present.contains($0) }
                let keptSet = Set(kept)
                keys = kept + base.filter { !keptSet.contains($0) }
            }
        }
        if let hash { return javaHashWalk(keys, hash: hash, tableLength: table, grownFor: grownFor) }
        return javaHashMapOrder(keys, tableLength: table, grownFor: grownFor)
    }

    /// Unciv MapUnit.action and MapUnit.automated for our unit's order (the save and the SX dump write the same)
    static func uncivAction(_ u: Unit, _ state: GameState) -> (action: String?, automated: Bool) {
        var action: String? = nil
        var automated = false
        switch u.order {
        case .fortify: action = "Fortify"
        case .fortifyUntilHealed: action = "Fortify until healed"
        case .sleep: action = "Sleep"
        case .sleepUntilHealed: action = "Sleep until healed"
        case .explore: action = "Explore"   // Unciv UnitActions Explore sets only `unit.action`
        case .automate: automated = true
        case .guardPost: action = "Guard"
        case .connectRoad: automated = true; action = "Connect road"   // Unciv UnitActionType.ConnectRoad, as OverlayButtonData sets it
        case .moveTo(let c):
            let p = Frame.forMap(state.map).unciv(col: c.offsetCol, row: c.offsetRow); action = "moveTo \(p.x),\(p.y)"
        default: break
        }
        if u.automated { automated = true }
        if u.isSetUp { action = "Set up" }   // Unciv UnitActionType.SetUp.value: isSetUpForSiege() compares with it
        return (action, automated)
    }

    private static func unitJSON(_ u: Unit, _ state: GameState, hex: (HexCoord) -> [String: Any]) -> [String: Any] {
        let (action, automated) = uncivAction(u, state)
        var j: [String: Any] = [
            "owner": state.civ(u.civId)?.nation ?? "", "name": u.name, "currentMovement": u.movementLeft, "health": u.health, "id": u.id,
            "automated": automated, "attacksThisTurn": u.attacksThisTurn, "due": u.due,
            "promotions": ["XP": u.currentXP, "promotions": u.promotions, "numberOfPromotions": u.promotionNumber], "turnsFortified": u.turnsFortified,
            "movementMemories": u.movementMemories.map { ["position": hex($0.coord), "type": $0.type] as [String: Any] }, "mostRecentMoveType": u.mostRecentMoveType,
        ]
        // libGDX leaves a field at MapUnit's / UnitPromotions' default out (MapUnit.kt:64-100: currentMovement 0, health 100,
        // automated false, attacksThisTurn 0, due true, turnsFortified 0, no movementMemories, mostRecentMoveType UnitMoved;
        // UnitPromotions.kt:22-31: XP 0, no promotions, numberOfPromotions 0) - an Unciv save has `"promotions": {}`
        if u.movementLeft == 0 { j["currentMovement"] = nil }
        if u.health == 100 { j["health"] = nil }
        if !automated { j["automated"] = nil }
        if u.attacksThisTurn == 0 { j["attacksThisTurn"] = nil }
        if u.due { j["due"] = nil }
        if u.turnsFortified == 0 { j["turnsFortified"] = nil }
        if u.movementMemories.isEmpty { j["movementMemories"] = nil }
        if u.mostRecentMoveType == "UnitMoved" { j["mostRecentMoveType"] = nil }
        var promo: [String: Any] = [:]
        if u.currentXP != 0 { promo["XP"] = u.currentXP }
        if !u.promotions.isEmpty { promo["promotions"] = javaHashMapOrder(u.promotions) }   // UnitPromotions.promotions, a HashSet<String> (UnitPromotions.kt:25), in its walk
        if u.promotionNumber != 0 { promo["numberOfPromotions"] = u.promotionNumber }
        j["promotions"] = promo
        if !u.attacksSinceTurnStart.isEmpty { j["attacksSinceTurnStart"] = u.attacksSinceTurnStart.map { hex($0) } }
        if let a = action { j["action"] = a }
        if u.escorting { j["escorting"] = true }
        if !u.statuses.isEmpty { j["statusMap"] = Dictionary(uniqueKeysWithValues: u.statuses.map { ($0.key, ["name": $0.key, "turnsLeft": $0.value] as [String: Any]) }) }
        // Unciv MapUnit.originalOwner (MapUnit.kt:52): TileMap.placeUnitNearTile sets it to the placing civ for EVERY unit
        // (TileMap.kt:693) and a capture keeps it - so every saved unit carries it, its owner's name when never captured.
        // Ours wrote it only for a captured unit; a unit of ours with none (-1) was placed by its owner.
        if let o = state.civ(u.originalCiv >= 0 ? u.originalCiv : u.civId) { j["originalOwner"] = o.nation }
        if let r = u.religion { j["religion"] = r }
        if u.isTransported { j["isTransported"] = true }
        if case .connectRoad(let dest) = u.order { j["automatedRoadConnectionDestination"] = hex(dest) }
        if u.religiousStrengthLost > 0 { j["religiousStrengthLost"] = u.religiousStrengthLost }
        if let n = u.customName { j["instanceName"] = n }
        if !u.abilityToTimesUsed.isEmpty { j["abilityToTimesUsed"] = u.abilityToTimesUsed }   // Unciv MapUnit.abilityToTimesUsed
        return j
    }
}
