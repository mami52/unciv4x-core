// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv UncivFiles.gameInfoFromString / loadGameFromFile (UncivFiles.kt:251-256, 436-442): when libGDX's Json cannot read the
/// file as a GameInfo - ANY exception, a value of the wrong type among them - Unciv reads the file again as a
/// GameInfoSerializationVersion (its `version` alone, FIRST_WITHOUT when absent) and throws IncompatibleGameInfoVersionException
/// with that version: "The save was created with an incompatible version of Unciv: [..]", a user-fixable popup
/// (LoadOrSaveScreen.getLoadExceptionMessage: an UncivShowableException). When the version itself cannot be read, that
/// second read's SerializationException goes out: "The file data seems to be corrupted.". Our importer reads every field
/// leniently (`as? Int ?? 0`), so a value of the wrong type loaded with a default where Unciv refuses the file.
///
/// What libGDX refuses, measured on the 4.22.1 jar (tools/typeprobe/TypeProbe.kt, variants of m100.save, and
/// tools/typeprobe/ConvProbe.kt, Unciv's json() reading one value into a field of each kind): an int field takes a number
/// (a fraction cut off) or a string Integer.parseInt reads ("12", "-3" - not " 12", "12.0", "12.5", "abc", true, null, []
/// or {}); a long field the same with Long.parseLong; a float field a number or a string Float.parseFloat reads (" 1.5",
/// "1e2", "NaN"); a Boolean anything but null, [] or {} ("maybe" and 3 load); a String anything but [] or {} (a number
/// loads as its text); an enum one of its constants' names, or null (not "ai", 1 or true); a list or set an array or null;
/// a map or an object an object or null. Fields the class does not have are skipped. The kinds come from the Unciv sources
/// (uncivSchema, generated); nested objects are checked down the classes the schema knows, a list of such objects item by
/// item. What loads is then read as libGDX converts it (`normalized`).
enum UncivTypeCheck {
    /// The path of the first value libGDX would refuse, or nil
    static func firstError(_ root: [String: Any]) -> String? { object(root, "GameInfo", "") }

    private static func object(_ d: [String: Any], _ cls: String, _ path: String) -> String? {
        guard let fields = uncivSchema[cls] else { return nil }
        for key in d.keys.sorted() {
            guard let kind = fields[key], let v = d[key] else { continue }
            if let e = check(v, kind, path + "." + key) { return e }
        }
        return nil
    }
    private static func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
    private static func check(_ v: Any, _ kind: String, _ path: String) -> String? {
        let isNull = v is NSNull, isContainer = v is [Any] || v is [String: Any]
        let cls = kind.count > 2 ? String(kind.dropFirst(2)) : ""
        switch kind.first {
        case "I":
            if isNull || isContainer || isBool(v) { return path }
            if let s = v as? String, Int32(s) == nil { return path }   // Integer.parseInt: no blanks, no fraction, in range
        case "J":
            if isNull || isContainer || isBool(v) { return path }
            if let s = v as? String, Int64(s) == nil { return path }   // Long.parseLong
        case "E":
            // Json.readValue for an enum: the constant whose name() equals the string, else "Unable to convert value"
            if isNull { return nil }
            guard let s = v as? String, uncivEnums[cls]?.contains(s) == true else { return path }
        case "F":
            if isNull || isContainer || isBool(v) { return path }
            if let s = v as? String, Double(s.trimmingCharacters(in: .whitespaces)) == nil { return path }   // Float.parseFloat
        case "B", "S":
            if isContainer || (kind == "B" && isNull) { return path }
        case "L":
            if isNull { return nil }
            guard let a = v as? [Any] else { return path }
            if !cls.isEmpty {
                for (i, e) in a.enumerated() where !(e is NSNull) {
                    guard let o = e as? [String: Any] else { return "\(path)[\(i)]" }
                    if let err = object(o, cls, "\(path)[\(i)]") { return err }
                }
            }
        case "M":
            if isNull { return nil }
            guard let m = v as? [String: Any] else { return path }
            // a map's values are read as its second type argument (libGDX FieldMetadata.elementType), boxed: null loads
            // (proximity "Bogus" or 1, flagsCountdown "abc" or true, diplomaticModifiers "abc" are refused - laneB/probe)
            if kind.count > 2 {
                let valueKind = String(kind.dropFirst(2))
                for key in m.keys.sorted() {
                    guard let e = m[key], !(e is NSNull) else { continue }
                    if let err = check(e, valueKind, path + "." + key) { return err }
                }
            }
        case "C":
            // Counter.read (Counter.kt:89-97): `for (entry in jsonData)` - an object's entries, a list's items (nameless), and
            // none at all for a number, a string or a Boolean (an empty Counter: the jar loads greatPersonPointsCounter 5,
            // "abc" and []); every entry `if (entry.isValue) entry.asInt() else entry.getInt("value")` - a number or a
            // Boolean, a string Integer.parseInt reads, or an object holding such a "value"; null, a list, an object
            // without "value" and " 3" or "abc" are refused. A list's nameless entries: firstNullPointer.
            if isNull { return nil }
            let entries: [(String, Any)]
            if let m = v as? [String: Any] { entries = m.keys.sorted().map { ($0, m[$0] as Any) } }
            else if let a = v as? [Any] { entries = a.enumerated().map { ("[\($0.offset)]", $0.element) } }
            else { return nil }
            for (key, value) in entries {
                var e = value
                if let o = e as? [String: Any] { guard let inner = o["value"] else { return path + "." + key }; e = inner }
                if e is NSNull || e is [Any] || e is [String: Any] { return path + "." + key }
                if let s = e as? String, Int32(s) == nil { return path + "." + key }
            }
        case "N":
            // Notification.readActions (Notification.kt:131-138): `jsonData.get("actions").child` walked entry by entry - a
            // list's items, an object's values, nothing for anything else (the jar loads "abc", 5 and ["abc"]); each entry
            // is read by NotificationActionsDeserializer.read's readFields (NotificationActions.kt:257-279), so an object
            // entry's action fields are checked as that class's - each action class's own fields as well (MapUnitAction
            // "id": "abc", OverviewAction "page": "Bogus" are refused) - and an entry with no fields reads nothing. libGDX's
            // readFields takes every child's name (`child.name().replace(...)`): a list entry with items has nameless
            // children, a NullPointerException inside fromJson, which gameInfoFromString turns into the incompatible version
            let entries: [Any] = (v as? [Any]) ?? ((v as? [String: Any]).map { o in o.keys.sorted().compactMap { o[$0] } } ?? [])
            for (i, e) in entries.enumerated() {
                if let a = e as? [Any], !a.isEmpty { return "\(path)[\(i)]" }
                if let o = e as? [String: Any], let err = object(o, cls, "\(path)[\(i)]") { return err }
            }
        case "O":
            if isNull { return nil }
            guard let o = v as? [String: Any] else { return path }
            if !cls.isEmpty, let err = object(o, cls, path) { return err }
        default: break
        }
        return nil
    }

    /// What libGDX reads and GameInfo.setTransients then trips over - a NullPointerException, "Unhandled problem" on the
    /// load screen (measured on the 4.22.1 jar: laneB/probe TypeProbe, variants of m100.save): a civilization's diplomacy
    /// entry or a religion read as null, `for (diplomacyManager in civInfo.diplomacy.values) diplomacyManager.civInfo =
    /// civInfo` and `for (religion in religions.values) religion.setTransients(this)` (GameInfo.kt:767-772, 794); and a
    /// Counter written as a list with entries, which Counter.read keys by their name, null (`entry.name as K`), where
    /// the load walks the keys: greatPersonPointsCounter and greatGeneralPointsCounter (GreatPersonManager), a city's
    /// specialistAllocations (CityStats.getStatsOfSpecialist). Counter.read puts every entry under that one null key and
    /// Counter.put removes a key whose value is 0, so only a list whose last entry is not 0 keeps it ([0], [false], ["0"],
    /// [{"value":0}] load as an empty Counter). The other Counters keep the nameless entry and load (`normalized`: under
    /// "null", the name Counter.write gives it), a null map value elsewhere (City.unitToPromotions) as well. The path of
    /// the first, or nil. On a `normalized` root: what was found on the file before the Counters were converted.
    static func firstNullPointer(_ root: [String: Any]) -> String? {
        if let found = root[nullPointerKey] { return found as? String }
        let civs = (root["civilizations"] as? [Any]) ?? []
        for (i, c) in civs.enumerated() {
            guard let cj = c as? [String: Any], let d = cj["diplomacy"] as? [String: Any] else { continue }
            if let k = d.keys.sorted().first(where: { d[$0] is NSNull }) { return "civilizations[\(i)].diplomacy.\(k)" }
        }
        if let r = root["religions"] as? [String: Any], let k = r.keys.sorted().first(where: { r[$0] is NSNull }) { return "religions.\(k)" }
        func listWithEntries(_ v: Any?) -> Bool { ((v as? [Any])?.last).map { counterInt($0) != 0 } ?? false }
        for (i, c) in civs.enumerated() {
            guard let cj = c as? [String: Any] else { continue }
            let gp = cj["greatPeople"] as? [String: Any]
            for key in ["greatPersonPointsCounter", "greatGeneralPointsCounter"] where listWithEntries(gp?[key]) { return "civilizations[\(i)].greatPeople.\(key)" }
            for (j, city) in ((cj["cities"] as? [Any]) ?? []).enumerated() {
                if listWithEntries(((city as? [String: Any])?["population"] as? [String: Any])?["specialistAllocations"]) {
                    return "civilizations[\(i)].cities[\(j)].population.specialistAllocations"
                }
            }
        }
        return nil
    }

    /// The file as libGDX's Json hands its values to the fields (ConvProbe on the 4.22.1 jar), for the fields the schema
    /// knows: an int a number cut to its integer - a long-valued one wrapped to 32 bits, a fraction truncated, saturating
    /// (Java's `(int)` of a double) - or its string parsed; a long the same in 64 bits; a float the number or the parsed
    /// string; a Boolean true only for `true` or a string equal to "true" ignoring case (a number, "1" or "yes" is false);
    /// a String a number's text or "true"/"false". Called once firstError found nothing, so every value converts.
    ///
    /// A String field holding a number keeps the number's source text in libGDX (JsonValue.asString() returns the text
    /// the reader saw: "12.50", "1e3", "1.0E10" - ConvProbe), which JSONSerialization does not keep: `data`, the file's
    /// JSON, is read again with every such number quoted (quotingNumbersInStringFields) - only when a String field holds
    /// a number at all, which a saved game never has.
    static func normalized(_ root: [String: Any], data: Data? = nil) -> [String: Any] {
        let found = NumberInString()
        var out = normObject(root, "GameInfo", found)
        if found.any || found.actionsObject, let data, let quoted = quotingNumbersInStringFields(data),
           let again = (try? JSONSerialization.jsonObject(with: quoted)) as? [String: Any] {
            out = normObject(again, "GameInfo", NumberInString())
        }
        out[nullPointerKey] = firstNullPointer(root) ?? NSNull()
        return out
    }
    /// Where `normalized` keeps firstNullPointer of the file it read (NSNull: none) - no name a GameInfo field has
    private static let nullPointerKey = "\u{0}firstNullPointer"
    /// Counter.read's value of one entry: `if (entry.isValue) entry.asInt() else entry.getInt("value")` - a Boolean 1 or
    /// 0, a number as (int), a string parsed (firstError refused what does not parse)
    private static func counterInt(_ e: Any) -> Int {
        let inner = (e as? [String: Any])?["value"] ?? e
        if let n = inner as? NSNumber, isBool(n) { return n.boolValue ? 1 : 0 }
        return (norm(inner, "I", NumberInString()) as? NSNumber)?.intValue ?? 0
    }
    private final class NumberInString { var any = false; var actionsObject = false }

    private static func normObject(_ d: [String: Any], _ cls: String, _ found: NumberInString) -> [String: Any] {
        guard let fields = uncivSchema[cls] else { return d }
        var out = d
        for (key, v) in d {
            guard let kind = fields[key] else { continue }
            out[key] = norm(v, kind, found)
        }
        return out
    }
    private static func isIntegral(_ n: NSNumber) -> Bool {
        let t = String(cString: n.objCType)
        return t != "d" && t != "f"
    }
    private static func javaIntOfDouble(_ d: Double, _ lo: Double, _ hi: Double) -> Int64 {
        if d.isNaN { return 0 }
        if d <= lo { return Int64(lo) }
        if d >= hi { return Int64(hi) }
        return Int64(d.rounded(.towardZero))
    }
    private static func norm(_ v: Any, _ kind: String, _ found: NumberInString) -> Any {
        if v is NSNull { return v }
        let cls = kind.count > 2 ? String(kind.dropFirst(2)) : ""
        switch kind.first {
        // a value already of its field's shape is handed on as it is; a converted one as an NSNumber, as JSONSerialization's
        case "I":
            if let s = v as? String { return NSNumber(value: Int(Int32(s) ?? 0)) }
            guard let n = v as? NSNumber else { return v }
            if isIntegral(n) {
                let w = Int32(truncatingIfNeeded: n.int64Value)   // (int) of a long
                return Int64(w) == n.int64Value ? v : NSNumber(value: Int(w))
            }
            return NSNumber(value: Int(javaIntOfDouble(n.doubleValue, Double(Int32.min), Double(Int32.max))))
        case "J":
            if let s = v as? String { return NSNumber(value: Int(Int64(s) ?? 0)) }
            guard let n = v as? NSNumber else { return v }
            if isIntegral(n) { return v }
            return NSNumber(value: Int(javaIntOfDouble(n.doubleValue, -9.223372036854775808e18, 9.223372036854775807e18)))
        case "F":
            if let s = v as? String { return NSNumber(value: Double(s.trimmingCharacters(in: .whitespaces)) ?? 0) }
            return v
        case "B":
            if let n = v as? NSNumber { return isBool(n) ? v : NSNumber(value: false) }
            if let s = v as? String { return NSNumber(value: s.lowercased() == "true") }   // equalsIgnoreCase("true")
            return NSNumber(value: false)
        case "S":
            if let n = v as? NSNumber {
                if isBool(n) { return n.boolValue ? "true" : "false" }
                found.any = true
                return n.stringValue
            }
            return v
        case "L":
            guard !cls.isEmpty, let a = v as? [Any] else { return v }
            return a.map { e -> Any in (e as? [String: Any]).map { normObject($0, cls, found) } ?? e }
        case "M":
            guard kind.count > 2, let m = v as? [String: Any] else { return v }
            let valueKind = String(kind.dropFirst(2))
            return m.mapValues { norm($0, valueKind, found) }
        case "C":
            // Counter.read's asInt(): a Boolean 1 or 0, a number as (int), a string parsed; an object's "value" likewise.
            // Counter.put removes a key put with 0; a list's nameless entries all go under the null key, which
            // Counter.write writes as "null" (`key.toString()`) - the last entry's value, the key gone when that is 0
            if let a = v as? [Any] {
                guard let last = a.last else { return [String: Any]() }
                let n = counterInt(last)
                let out: [String: Any] = n == 0 ? [:] : ["null": NSNumber(value: n)]
                return out
            }
            guard let m = v as? [String: Any] else { return v }
            return m.compactMapValues { e -> Any? in
                let n = counterInt(e)
                return n == 0 ? nil : NSNumber(value: n)
            }
        case "N":
            // Notification.readActions walks the entries in the file's order - an object's values as well, an order
            // JSONSerialization does not keep: the file is read again with such an object written as the list of its
            // values (quotingNumbersInStringFields), the values by key until then
            let entries: [Any]
            if let a = v as? [Any] { entries = a }
            else if let o = v as? [String: Any] { found.actionsObject = true; entries = o.keys.sorted().compactMap { o[$0] } }
            else { return v }
            return entries.map { e -> Any in (e as? [String: Any]).map { normObject($0, cls, found) } ?? e }
        case "O":
            guard !cls.isEmpty, let o = v as? [String: Any] else { return v }
            return normObject(o, cls, found)
        default: return v
        }
    }

    /// The file's JSON with every number that stands where the schema reads a String (a field of kind S, a map of S
    /// values) put in quotes as it was written, so the String it becomes is libGDX's (JsonValue.asString(): the source
    /// text) - and a Notification's actions written as an object as the list of its values, in the file's order. nil
    /// when there is none of either. The walk follows uncivSchema as firstError does: an object's fields by its class,
    /// a list's items by its element class, a map's values by its value kind; what the schema does not know is copied.
    static func quotingNumbersInStringFields(_ data: Data) -> Data? {
        let b = [UInt8](data)
        var out: [UInt8] = []; out.reserveCapacity(b.count + 64)
        var i = 0, changed = false
        func space() { while i < b.count, b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 { out.append(b[i]); i += 1 } }
        func copyString() -> String {
            let start = i; i += 1
            var escaped = false
            while i < b.count && b[i] != 0x22 { if b[i] == 0x5C { escaped = true; i += 1 }; i += 1 }
            i = min(i + 1, b.count)
            out.append(contentsOf: b[start..<i])
            if !escaped { return String(decoding: b[(start + 1)..<max(start + 1, i - 1)], as: UTF8.self) }
            return (try? JSONSerialization.jsonObject(with: Data(b[start..<i]), options: .fragmentsAllowed) as? String) ?? ""
        }
        func value(_ kind: String?) {
            space()
            guard i < b.count else { return }
            switch b[i] {
            case 0x7B where kind?.hasPrefix("N:") == true: valuesAsArray(kind)
            case 0x7B: object(kind)
            case 0x5B: array(kind)
            case 0x22: _ = copyString()
            default:
                let start = i
                while i < b.count, ![0x2C, 0x7D, 0x5D, 0x20, 0x0A, 0x0D, 0x09].contains(b[i]) { i += 1 }
                let isNumber = b[start] == 0x2D || (0x30...0x39).contains(b[start])
                if kind == "S" && isNumber { out.append(0x22); out.append(contentsOf: b[start..<i]); out.append(0x22); changed = true }
                else { out.append(contentsOf: b[start..<i]) }
            }
        }
        func object(_ kind: String?) {
            out.append(b[i]); i += 1
            let fields: [String: String]? = kind.flatMap { k -> [String: String]? in k.hasPrefix("O:") ? uncivSchema[String(k.dropFirst(2))] : nil }
            let mapValues: String? = kind.flatMap { k -> String? in k.hasPrefix("M:") ? String(k.dropFirst(2)) : nil }
            while i < b.count {
                space()
                guard i < b.count else { return }
                if b[i] == 0x7D { out.append(b[i]); i += 1; return }
                if b[i] == 0x2C { out.append(b[i]); i += 1; continue }
                guard b[i] == 0x22 else { out.append(b[i]); i += 1; continue }
                let key = copyString()
                space()
                if i < b.count, b[i] == 0x3A { out.append(b[i]); i += 1 }
                value(fields?[key] ?? mapValues)
            }
        }
        /// Notification.actions written as an object: the list of its values, in the file's order (Notification.readActions)
        func valuesAsArray(_ kind: String?) {
            out.append(0x5B); i += 1; changed = true
            let item: String? = kind.map { "O:" + String($0.dropFirst(2)) }
            while i < b.count {
                space()
                guard i < b.count else { return }
                if b[i] == 0x7D { out.append(0x5D); i += 1; return }
                if b[i] == 0x2C { out.append(b[i]); i += 1; continue }
                guard b[i] == 0x22 else { out.append(b[i]); i += 1; continue }
                let mark = out.count
                _ = copyString()
                space()
                if i < b.count, b[i] == 0x3A { i += 1 }
                out.removeSubrange(mark...)
                value(item)
            }
        }
        func array(_ kind: String?) {
            out.append(b[i]); i += 1
            let item: String? = kind.flatMap { k -> String? in
                if k.hasPrefix("N:") { return "O:" + String(k.dropFirst(2)) }
                return k.hasPrefix("L:") && k.count > 2 ? "O:" + String(k.dropFirst(2)) : nil
            }
            while i < b.count {
                space()
                guard i < b.count else { return }
                if b[i] == 0x5D { out.append(b[i]); i += 1; return }
                if b[i] == 0x2C { out.append(b[i]); i += 1; continue }
                value(item)
            }
        }
        value("O:GameInfo")
        if i < b.count { out.append(contentsOf: b[i...]) }
        return changed ? Data(out) : nil
    }

    /// Unciv GameInfoSerializationVersion read from the same JSON: `version` (CompatibilityVersion: number, createdWith:
    /// Version(text, number)), FIRST_WITHOUT = CompatibilityVersion(1, Version("4.1.14", 731)) when the file has none.
    /// nil: libGDX could not read even that - the SerializationException ("corrupted") goes out.
    static func readVersion(_ root: [String: Any]) -> (text: String, number: Int)? {
        guard let raw = root["version"], !(raw is NSNull) else { return ("4.1.14", 731) }
        if check(raw, "O:CompatibilityVersion", ".version") != nil { return nil }
        guard let v = raw as? [String: Any] else { return nil }
        guard let w = v["createdWith"], !(w is NSNull) else { return ("", -1) }   // Version() = ("", -1)
        guard let with = w as? [String: Any] else { return nil }
        func text(_ x: Any?) -> String? {
            guard let x, !(x is NSNull) else { return nil }
            if let s = x as? String { return s }
            if let n = x as? NSNumber { return isBool(n) ? (n.boolValue ? "true" : "false") : n.stringValue }
            return nil
        }
        func int(_ x: Any?) -> Int? {
            if let s = x as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
            return (x as? NSNumber).map { Int($0.doubleValue) }
        }
        return (text(with["text"]) ?? "", int(with["number"]) ?? -1)
    }
}

/// Generated by tools/typeprobe/gen_schema.py from the Unciv 4.22.1 sources: each class's stored fields
/// and the JSON kind libGDX's Json reads them as (I int, J long, F float/double, S String, E enum [class], B Boolean, L list or set
/// [of class], M map [:kind of its values], C Counter, O object [class], N Notification.actions [entry class]). Fields @Transient,
/// delegated, getter-only or of a kind not inferred are left out.
let uncivSchema: [String: [String: String]] = [
    "AssignedQuest": ["assignedOnTurn": "I", "assignee": "S", "assigner": "S", "data1": "S", "data2": "S", "questName": "S"],
    "City": ["attackedThisTurn": "B", "avoidGrowth": "B", "cityAIFocus": "S", "cityConstructions": "O:CityConstructions", "connectedToCapitalStatus": "B", "demandedResource": "S", "disabledConstructions": "L:", "expansion": "O:CityExpansionManager", "flagsCountdown": "M:I", "foundingCiv": "S", "hasJustBeenConquered": "B", "hasSoldBuildingThisTurn": "B", "health": "I", "id": "S", "isBeingRazed": "B", "isOriginalCapital": "B", "isPuppet": "B", "location": "O:Vector2", "lockedTiles": "L:", "manualSpecialists": "B", "name": "S", "population": "O:CityPopulationManager", "previousOwner": "S", "religion": "O:CityReligionManager", "resourceStockpiles": "C", "shouldReassignPopulation": "B", "tiles": "L:", "turnAcquired": "I", "unitShouldUseSavedPromotion": "M:B", "unitToPromotions": "M:O:UnitPromotions", "workedTiles": "L:"],
    "CityAction": ["city": "O:Vector2"],
    "CityConstructions": ["builtBuildings": "L:", "constructionQueue": "L:", "currentConstructionIsUserSet": "B", "freeBuildingsProvidedFromThisCity": "M:L:", "inProgressConstructions": "M:I", "productionOverflow": "I"],
    "CityExpansionManager": ["cultureStored": "I"],
    "CityPopulationManager": ["foodStored": "I", "population": "I", "specialistAllocations": "C"],
    "CityReligionManager": ["isBlockedHolyCity": "B", "pressures": "C", "religionThisIsTheHolyCityOf": "S", "religionsAtSomePointAdopted": "L:"],
    "CivConstructions": ["boughtItemsWithIncreasingPrice": "C", "builtItemsWithIncreasingCost": "C", "freeBuildings": "M:L:", "freeSpecificBuildingsProvided": "M:L:", "freeStatBuildingsProvided": "M:L:"],
    "Civilization": ["allyCivName": "S", "attacksSinceTurnStart": "L:", "cities": "L:City", "citiesCreated": "I", "cityStatePersonality": "E:CityStatePersonality", "cityStateResource": "S", "cityStateUniqueUnit": "S", "civConstructions": "O:CivConstructions", "civID": "S", "civName": "S", "diplomacy": "M:O:DiplomacyManager", "disabledCityConstructions": "L:", "espionageManager": "O:EspionageManager", "flagsCountdown": "M:I", "gold": "I", "goldenAges": "O:GoldenAgeManager", "greatPeople": "O:GreatPersonManager", "hasEverOwnedOriginalCapital": "B", "hasMovedAutomatedUnits": "B", "lastTurnProcessedWithVersion": "O:Version", "leaderTitle": "S", "naturalWonders": "L:", "notifications": "L:Notification", "notificationsLog": "L:NotificationsLog", "numMinorCivsAttacked": "I", "passableImpassables": "L:", "playerId": "S", "playerType": "E:PlayerType", "policies": "O:PolicyManager", "popupAlerts": "L:PopupAlert", "proximity": "M:E:Proximity", "questManager": "O:QuestManager", "religionManager": "O:ReligionManager", "resourceStockpiles": "C", "ruinsManager": "O:RuinsManager", "tech": "O:TechManager", "temporaryUniques": "L:TemporaryUnique", "totalCultureForContests": "I", "totalFaithForContests": "I", "totalTurnTimeSeconds": "I", "tradeRequests": "L:TradeRequest", "turnsPlayedAsHuman": "I", "victoryManager": "O:VictoryManager"],
    "CivilopediaAction": ["link": "S"],
    "CompatibilityVersion": ["createdWith": "O:Version", "number": "I"],
    "DiplomacyAction": ["otherCivName": "S", "showTrade": "B"],
    "DiplomacyManager": ["diplomaticModifiers": "M:F", "diplomaticStatus": "E:DiplomaticStatus", "flagsCountdown": "M:I", "hasOpenBorders": "B", "influence": "F", "otherCivName": "S", "totalOfScienceDuringRA": "I", "trades": "L:Trade"],
    "EspionageAction": [:],
    "EspionageManager": ["erasSpyEarnedFor": "L:", "spyList": "L:Spy"],
    "GameInfo": ["checksum": "S", "civilizations": "L:Civilization", "currentPlayer": "S", "customSaveLocation": "S", "difficulty": "S", "diplomaticVictoryVotesCast": "M:S", "diplomaticVictoryVotesProcessed": "B", "gameParameters": "O:GameParameters", "historyStartTurn": "I", "internationalProjects": "M", "lastUnitId": "I", "oneMoreTurnMode": "B", "religions": "M:O:Religion", "tileMap": "O:TileMap", "turns": "I", "unitNamesTaken": "L:", "version": "O:CompatibilityVersion"],
    "GameParameters": ["acceptedModCheckErrors": "S", "allowDuplicateCivs": "B", "anyoneCanSpectate": "B", "baseRuleset": "S", "difficulty": "S", "enableRandomNationsPool": "B", "espionageEnabled": "B", "godMode": "B", "hideOtherCivilizationStats": "B", "isOnlineMultiplayer": "B", "maxNumberOfCityStates": "I", "maxNumberOfPlayers": "I", "maxTurns": "I", "minNumberOfCityStates": "I", "minNumberOfPlayers": "I", "mods": "L:", "multiplayerServerUrl": "S", "noBarbarians": "B", "noCityRazing": "B", "noStartBias": "B", "nuclearWeaponsEnabled": "B", "numberOfCityStates": "I", "oneCityChallenge": "B", "players": "L:", "ragingBarbarians": "B", "randomNationsPool": "L:", "randomNumberOfCityStates": "B", "randomNumberOfPlayers": "B", "showAdditionalRankingTypes": "B", "showCharts": "B", "showCivilizationStats": "B", "showDemographics": "B", "showRankings": "B", "showVictoryStats": "B", "shufflePlayerOrder": "B", "speed": "S", "startingEra": "S", "victoryTypes": "L:"],
    "GoldenAgeManager": ["numberOfGoldenAges": "I", "storedHappiness": "I", "turnsLeftForCurrentGoldenAge": "I"],
    "GreatPersonManager": ["freeGreatPeople": "I", "greatGeneralPoints": "I", "greatGeneralPointsCounter": "C", "greatPersonPointsCounter": "C", "longCountGPPool": "L:", "mayaLimitedFreeGP": "I", "pointsForNextGreatGeneral": "I", "pointsForNextGreatGeneralCounter": "C", "pointsForNextGreatPersonCounter": "C"],
    "LinkAction": ["url": "S"],
    "LocationAction": ["location": "O:Vector2"],
    "MapUnit": ["abilityToTimesUsed": "M:I", "action": "S", "attacksSinceTurnStart": "L:", "attacksThisTurn": "I", "automated": "B", "currentMovement": "F", "due": "B", "escorting": "B", "health": "I", "id": "I", "instanceName": "S", "isTransported": "B", "mostRecentMoveType": "E:UnitMovementMemoryType", "movementMemories": "L:", "name": "S", "originalOwner": "S", "owner": "S", "promotions": "O:UnitPromotions", "religion": "S", "religiousStrengthLost": "I", "statusMap": "M", "turnsFortified": "I"],
    "MapUnitAction": ["id": "I", "location": "O:Vector2"],
    "MayaLongCountAction": [:],
    "Notification": ["actions": "N:NotificationActionsDeserializer", "category": "E:NotificationCategory", "icons": "L:", "text": "S"],
    "NotificationActionsDeserializer": ["CityAction": "O:CityAction", "CivilopediaAction": "O:CivilopediaAction", "DiplomacyAction": "O:DiplomacyAction", "EspionageAction": "O:EspionageAction", "LinkAction": "O:LinkAction", "LocationAction": "O:LocationAction", "MapUnitAction": "O:MapUnitAction", "MayaLongCountAction": "O:MayaLongCountAction", "OverviewAction": "O:OverviewAction", "PolicyAction": "O:PolicyAction", "PromoteUnitAction": "O:PromoteUnitAction", "ReligionAction": "O:ReligionAction", "TechAction": "O:TechAction"],
    "NotificationsLog": ["notifications": "L:Notification", "turn": "I"],
    "OverviewAction": ["page": "E:EmpireOverviewCategories", "select": "S"],
    "PolicyAction": ["select": "S"],
    "PolicyManager": ["adoptedPolicies": "L:", "freePolicies": "I", "numberOfAdoptedPolicies": "I", "shouldOpenPolicyPicker": "B", "storedCulture": "I"],
    "PopupAlert": ["type": "E:AlertType", "value": "S"],
    "PromoteUnitAction": ["id": "I", "location": "O:Vector2", "name": "S"],
    "QuestManager": ["assignedQuests": "L:AssignedQuest", "globalQuestCountdown": "I", "individualQuestCountdown": "M:I", "unitsKilledFromCiv": "M:M", "unitsToKillForCiv": "M:I"],
    "Religion": ["displayName": "S", "followerBeliefs": "L:", "founderBeliefs": "L:", "foundingCivName": "S", "foundingTurn": "I", "name": "S"],
    "ReligionAction": ["religionName": "S"],
    "ReligionManager": ["foundingCityId": "S", "freeBeliefs": "C", "religionState": "E:ReligionState", "shouldChoosePantheonBelief": "B", "storedFaith": "I"],
    "RuinsManager": ["lastChosenRewards": "L:"],
    "Spy": ["action": "E:SpyAction", "name": "S", "progressTowardsStealingTech": "I", "rank": "I", "turnsRemainingForAction": "I"],
    "TechAction": ["techName": "S"],
    "TechManager": ["freeTechs": "I", "goldPercentConvertedToScience": "F", "overflowScience": "I", "repeatingTechsResearched": "I", "scienceFromResearchAgreements": "I", "techsInProgress": "M:I", "techsResearched": "L:", "techsToResearch": "L:"],
    "TemporaryUnique": ["sourceObjectName": "S", "sourceObjectType": "E:UniqueTarget", "turnsLeft": "I", "unique": "S"],
    "Tile": ["airUnits": "L:MapUnit", "baseTerrain": "S", "civilianUnit": "O:MapUnit", "continent": "I", "exploredBy": "L:", "hasBottomLeftRiver": "B", "hasBottomRightRiver": "B", "hasBottomRiver": "B", "hasVegetation": "B", "humidity": "F", "improvement": "S", "improvementIsPillaged": "B", "improvementQueue": "L:", "militaryUnit": "O:MapUnit", "naturalWonder": "S", "position": "O:Vector2", "resource": "S", "resourceAmount": "I", "roadIsPillaged": "B", "roadOwner": "S", "roadStatus": "E:RoadStatus", "temperature": "F", "terrainFeatures": "L:"],
    "TileMap": ["continentSizes": "M:I", "continentsSortedBySize": "L:", "description": "S", "startingLocations": "L:", "tileList": "L:Tile"],
    "Trade": ["ourOffers": "L:TradeOffer", "theirOffers": "L:TradeOffer"],
    "TradeOffer": ["amount": "I", "duration": "I", "name": "S", "type": "E:TradeOfferType"],
    "TradeRequest": ["requestingCiv": "S", "trade": "O:Trade"],
    "UnitPromotions": ["XP": "I", "numberOfPromotions": "I", "promotions": "L:"],
    "Vector2": ["x": "F", "y": "F"],
    "Version": ["number": "I", "text": "S"],
    "VictoryManager": ["currentsSpaceshipParts": "C", "hasEverWonDiplomaticVote": "B"],
]
/// The constants of the enums uncivSchema names (E:<enum>), as Enum.name() gives them
let uncivEnums: [String: Set<String>] = [
    "AlertType": ["Defeated", "WonderBuilt", "TechResearched", "WarDeclaration", "FirstContact", "CityConquered", "CityTraded", "BorderConflict", "TilesStolen", "DemandToStopSettlingCitiesNear", "CitySettledNearOtherCivDespiteOurPromise", "DemandToStopSpreadingReligion", "ReligionSpreadDespiteOurPromise", "DemandToStopSpyingOnUs", "SpyingOnUsDespiteOurPromise", "DemandToNotAttackUs", "AttackedUsDespitePromise", "AcceptingDemand", "RejectingDemand", "GoldenAge", "DeclarationOfFriendship", "StartIntro", "DiplomaticMarriage", "BulliedProtectedMinor", "AttackedProtectedMinor", "AttackedAllyMinor", "RecapturedCivilian", "GameHasBeenWon", "Event", "Denounced"],
    "CityStatePersonality": ["Friendly", "Neutral", "Hostile", "Irrational"],
    "DiplomaticStatus": ["Peace", "Protector", "War", "DefensivePact"],
    "EmpireOverviewCategories": ["Cities", "Stats", "Trades", "Units", "Politics", "Resources", "Religion", "Wonders", "Projects", "Notifications"],
    "NotificationCategory": ["General", "Trade", "Diplomacy", "Production", "Units", "War", "Religion", "Espionage", "Cities"],
    "PlayerType": ["AI", "Human"],
    "Proximity": ["None", "Neighbors", "Close", "Far", "Distant"],
    "ReligionState": ["None", "Pantheon", "FoundingReligion", "Religion", "EnhancingReligion", "EnhancedReligion"],
    "RoadStatus": ["None", "Road", "Railroad"],
    "SpyAction": ["None", "Moving", "EstablishNetwork", "Surveillance", "StealingTech", "RiggingElections", "Coup", "CounterIntelligence", "Dead"],
    "TradeOfferType": ["Embassy", "Gold", "Gold_Per_Turn", "Treaty", "Agreement", "Luxury_Resource", "Strategic_Resource", "Stockpiled_Resource", "Technology", "Introduction", "WarDeclaration", "PeaceProposal", "City"],
    "UniqueTarget": ["Triggerable", "UnitTriggerable", "Global", "Nation", "Personality", "Era", "Tech", "Policy", "FounderBelief", "FollowerBelief", "Building", "Wonder", "InternationalProject", "UnitAction", "Unit", "UnitType", "Promotion", "Terrain", "Improvement", "Resource", "Ruins", "GlobalUniques", "Speed", "Difficulty", "Tutorial", "CityState", "ModOptions", "Event", "EventChoice", "Victory", "Conditional", "TriggerCondition", "UnitTriggerCondition", "UnitActionModifier", "MetaModifier"],
    "UnitMovementMemoryType": ["UnitMoved", "UnitAttacked", "UnitWithdrew", "UnitTeleported"],
]

/// Unciv's json() writes a GameInfo with libGDX's usePrototypes: Json.writeFields leaves out every field whose value equals
/// (`equals`, or Arrays.deepEquals) the one on a fresh instance of its class (getDefaultValues: newInstance), and writes the
/// rest in Json.getFields order - super class first, getDeclaredFields order, no transient, static, synthetic or @Deprecated
/// field. Generated from the 4.22.1 jar by tools/typeprobe/DefaultsProbe.kt (`DefaultsProbe com.unciv.logic.GameInfo
/// com.unciv.logic.GameInfoPreview`): every class reachable from GameInfo, each field with the class it holds (O: object,
/// L: list or set items, M: map values) and its default as Unciv's json() writes it - `null` (left out only when null),
/// `volatile` (new per instance: gameId, a time, a new manager object), `identity` (equals is identity: never left out).
let uncivWriteFields: [String: [(name: String, holds: String, defaultJSON: String)]] = [
    "GameInfo": [("version", "O:CompatibilityVersion", #"{"number":1,"createdWith":{"text":"4.1.14","number":731}}"#), ("civilizations", "L:Civilization", #"[]"#), ("barbarians", "O:BarbarianManager", #"volatile"#), ("religions", "M:Religion", #"{}"#), ("difficulty", "", #""Chieftain""#), ("tileMap", "O:TileMap", #"volatile"#), ("gameParameters", "O:GameParameters", #"volatile"#), ("turns", "", #"0"#), ("oneMoreTurnMode", "", #"false"#), ("currentPlayer", "", #""""#), ("currentTurnStartTime", "", #"volatile"#), ("gameId", "", #"volatile"#), ("checksum", "", #""""#), ("lastUnitId", "", #"0"#), ("victoryData", "O:VictoryData", #"null"#), ("diplomaticVictoryVotesCast", "M:", #"{}"#), ("diplomaticVictoryVotesProcessed", "", #"false"#), ("historyStartTurn", "", #"-1"#), ("customSaveLocation", "", #"null"#), ("unitNamesTaken", "L:", #"[]"#)],
    "CompatibilityVersion": [("number", "", #"-1"#), ("createdWith", "O:Version", #"{}"#)],
    "Version": [("text", "", #""""#), ("number", "", #"-1"#)],
    "Civilization": [("playerType", "", #""AI""#), ("playerId", "", #""""#), ("playerMinutesBeforeForceResign", "", #"4320"#), ("totalTurnTimeSeconds", "", #"0"#), ("turnsPlayedAsHuman", "", #"0"#), ("lastTurnProcessedWithVersion", "O:Version", #"null"#), ("gold", "", #"0"#), ("civName", "", #""""#), ("civID", "", #""""#), ("tech", "O:TechManager", #"volatile"#), ("policies", "O:PolicyManager", #"volatile"#), ("civConstructions", "O:CivConstructions", #"volatile"#), ("questManager", "O:QuestManager", #"volatile"#), ("religionManager", "O:ReligionManager", #"volatile"#), ("goldenAges", "O:GoldenAgeManager", #"volatile"#), ("greatPeople", "O:GreatPersonManager", #"volatile"#), ("espionageManager", "O:EspionageManager", #"volatile"#), ("victoryManager", "O:VictoryManager", #"volatile"#), ("ruinsManager", "O:RuinsManager", #"volatile"#), ("diplomacy", "M:DiplomacyManager", #"{}"#), ("proximity", "M:", #"{}"#), ("popupAlerts", "L:PopupAlert", #"[]"#), ("allyCivName", "", #"null"#), ("naturalWonders", "L:", #"[]"#), ("notifications", "L:Notification", #"[]"#), ("notificationCountAtStartTurn", "", #"null"#), ("notificationsLog", "L:NotificationsLog", #"[]"#), ("tradeRequests", "L:TradeRequest", #"[]"#), ("flagsCountdown", "M:", #"{}"#), ("resourceStockpiles", "M:", #"{}"#), ("temporaryUniques", "L:TemporaryUnique", #"[]"#), ("cities", "L:City", #"[]"#), ("citiesCreated", "", #"0"#), ("disabledCityConstructions", "L:", #"[]"#), ("exploredRegion", "O:ExploredRegion", #"volatile"#), ("lastSeenImprovement", "M:", #"{}"#), ("hasEverOwnedOriginalCapital", "", #"false"#), ("passableImpassables", "L:", #"[]"#), ("numMinorCivsAttacked", "", #"0"#), ("totalCultureForContests", "", #"0"#), ("totalFaithForContests", "", #"0"#), ("leaderTitle", "", #""""#), ("attacksSinceTurnStart", "L:HistoricalAttackMemory", #"[]"#), ("hasMovedAutomatedUnits", "", #"false"#), ("statsHistory", "M:", #"{}"#), ("cityStatePersonality", "", #""Neutral""#), ("cityStateResource", "", #"null"#), ("cityStateUniqueUnit", "", #"null"#)],
    "TechManager": [("freeTechs", "", #"0"#), ("repeatingTechsResearched", "", #"0"#), ("scienceOfLast8Turns", "L:", #"[0,0,0,0,0,0,0,0]"#), ("scienceFromResearchAgreements", "", #"0"#), ("techsResearched", "L:", #"[]"#), ("techsToResearch", "L:", #"[]"#), ("overflowScience", "", #"0"#), ("techsInProgress", "M:", #"{}"#), ("goldPercentConvertedToScience", "", #"0.6"#)],
    "PolicyManager": [("freePolicies", "", #"0"#), ("storedCulture", "", #"0"#), ("adoptedPolicies", "L:", #"[]"#), ("numberOfAdoptedPolicies", "", #"0"#), ("cultureOfLast8Turns", "L:", #"[0,0,0,0,0,0,0,0]"#), ("shouldOpenPolicyPicker", "", #"false"#)],
    "CivConstructions": [("boughtItemsWithIncreasingPrice", "M:", #"{}"#), ("builtItemsWithIncreasingCost", "M:", #"{}"#), ("freeBuildings", "M:", #"{}"#), ("freeStatBuildingsProvided", "M:", #"{}"#), ("freeSpecificBuildingsProvided", "M:", #"{}"#)],
    "QuestManager": [("assignedQuests", "L:AssignedQuest", #"[]"#), ("globalQuestCountdown", "", #"-1"#), ("individualQuestCountdown", "M:", #"{}"#), ("unitsToKillForCiv", "M:", #"{}"#), ("unitsKilledFromCiv", "M:", #"{}"#)],
    "AssignedQuest": [("questName", "", #""""#), ("assigner", "", #""""#), ("assignee", "", #""""#), ("assignedOnTurn", "", #"0"#), ("data1", "", #""""#), ("data2", "", #""""#)],
    "ReligionManager": [("storedFaith", "", #"0"#), ("religionState", "", #""None""#), ("freeBeliefs", "M:", #"{}"#), ("foundingCityId", "", #"null"#), ("shouldChoosePantheonBelief", "", #"false"#)],
    "GoldenAgeManager": [("storedHappiness", "", #"0"#), ("numberOfGoldenAges", "", #"0"#), ("turnsLeftForCurrentGoldenAge", "", #"0"#)],
    "GreatPersonManager": [("pointsForNextGreatPersonCounter", "M:", #"{}"#), ("pointsForNextGreatGeneral", "", #"200"#), ("pointsForNextGreatGeneralCounter", "M:", #"{}"#), ("greatPersonPointsCounter", "M:", #"{}"#), ("greatGeneralPointsCounter", "M:", #"{}"#), ("greatGeneralPoints", "", #"0"#), ("freeGreatPeople", "", #"0"#), ("mayaLimitedFreeGP", "", #"0"#), ("longCountGPPool", "L:", #"[]"#)],
    "EspionageManager": [("spyList", "L:Spy", #"[]"#), ("erasSpyEarnedFor", "L:", #"[]"#)],
    "Spy": [("name", "", #"null"#), ("rank", "", #"1"#), ("location", "O:HexCoord", #"null"#), ("action", "", #""None""#), ("turnsRemainingForAction", "", #"0"#), ("progressTowardsStealingTech", "", #"0"#)],
    "VictoryManager": [("currentsSpaceshipParts", "M:", #"{}"#), ("hasEverWonDiplomaticVote", "", #"false"#)],
    "RuinsManager": [("lastChosenRewards", "L:", #"[{"class":"java.lang.String","value":""},{"class":"java.lang.String","value":""}]"#)],
    "DiplomacyManager": [("otherCivName", "", #"null"#), ("trades", "L:Trade", #"[]"#), ("diplomaticStatus", "", #""War""#), ("flagsCountdown", "M:", #"{}"#), ("diplomaticModifiers", "M:", #"{}"#), ("influence", "", #"0"#), ("totalOfScienceDuringRA", "", #"0"#), ("smoothedOpinionOfOtherCiv", "", #"-250"#), ("cachedSmoothedOpinionOfOtherCiv", "", #"-250"#)],
    "Trade": [("theirOffers", "L:TradeOffer", #"[]"#), ("ourOffers", "L:TradeOffer", #"[]"#)],
    "TradeOffer": [("name", "", #""""#), ("type", "", #""Gold""#), ("amount", "", #"1"#), ("duration", "", #"-1"#)],
    "PopupAlert": [("type", "", #"null"#), ("value", "", #"null"#)],
    "NotificationsLog": [("turn", "", #"0"#), ("notifications", "L:Notification", #"[]"#)],
    "TradeRequest": [("requestingCiv", "", #"null"#), ("trade", "O:Trade", #"null"#)],
    "TemporaryUnique": [("unique", "", #""""#), ("sourceObjectType", "", #"null"#), ("sourceObjectName", "", #"null"#), ("turnsLeft", "", #"0"#)],
    "City": [("location", "O:HexCoord", #"{}"#), ("id", "", #""00000000-0000-0000-0000-000000000000""#), ("name", "", #""""#), ("foundingCiv", "", #""""#), ("previousOwner", "", #""""#), ("turnAcquired", "", #"0"#), ("health", "", #"200"#), ("population", "O:CityPopulationManager", #"volatile"#), ("cityConstructions", "O:CityConstructions", #"volatile"#), ("expansion", "O:CityExpansionManager", #"volatile"#), ("religion", "O:CityReligionManager", #"volatile"#), ("disabledConstructions", "L:", #"[]"#), ("resourceStockpiles", "M:", #"{}"#), ("tiles", "L:HexCoord", #"[]"#), ("workedTiles", "L:HexCoord", #"[]"#), ("lockedTiles", "L:HexCoord", #"[]"#), ("manualSpecialists", "", #"false"#), ("isBeingRazed", "", #"false"#), ("attackedThisTurn", "", #"false"#), ("hasSoldBuildingThisTurn", "", #"false"#), ("isPuppet", "", #"false"#), ("shouldReassignPopulation", "", #"false"#), ("unitShouldUseSavedPromotion", "M:", #"{}"#), ("unitToPromotions", "M:UnitPromotions", #"{}"#), ("cityAIFocus", "", #""NoFocus""#), ("avoidGrowth", "", #"false"#), ("isOriginalCapital", "", #"false"#), ("demandedResource", "", #""""#), ("flagsCountdown", "M:", #"{}"#), ("connectedToCapitalStatus", "", #"false"#)],
    "CityPopulationManager": [("population", "", #"1"#), ("foodStored", "", #"0"#), ("specialistAllocations", "M:", #"{}"#)],
    "CityConstructions": [("builtBuildings", "L:", #"[]"#), ("inProgressConstructions", "M:", #"{}"#), ("currentConstructionIsUserSet", "", #"false"#), ("constructionQueue", "L:", #"[]"#), ("productionOverflow", "", #"0"#), ("freeBuildingsProvidedFromThisCity", "M:", #"{}"#)],
    "CityExpansionManager": [("cultureStored", "", #"0"#)],
    "CityReligionManager": [("religionsAtSomePointAdopted", "L:", #"[]"#), ("pressures", "M:", #"{"The religion of TheLegend27":100}"#), ("religionThisIsTheHolyCityOf", "", #"null"#), ("isBlockedHolyCity", "", #"false"#)],
    "UnitPromotions": [("XP", "", #"0"#), ("promotions", "L:", #"[]"#), ("numberOfPromotions", "", #"0"#)],
    "ExploredRegion": [("topLeft", "", #"{}"#), ("bottomRight", "", #"{}"#)],
    "HistoricalAttackMemory": [("attackingUnit", "", #"null"#), ("source", "O:HexCoord", #"null"#), ("target", "O:HexCoord", #"null"#)],
    "BarbarianManager": [("encampments", "L:BarbarianEncampment", #"[]"#)],
    "BarbarianEncampment": [("position", "O:HexCoord", #"{}"#), ("countdown", "", #"0"#), ("spawnedUnits", "", #"-1"#), ("destroyed", "", #"false"#)],
    "Religion": [("name", "", #"null"#), ("displayName", "", #"null"#), ("foundingTurn", "", #"0"#), ("founderBeliefs", "L:", #"[]"#), ("followerBeliefs", "L:", #"[]"#), ("foundingCivName", "", #"null"#)],   // foundingTurn: Unciv 4.22.12 (8a4535232), declared after displayName
    "TileMap": [("mapParameters", "O:MapParameters", #"volatile"#), ("tileList", "L:Tile", #"[]"#), ("startingLocations", "L:StartingLocation", #"[]"#), ("description", "", #""""#)],
    "MapParameters": [("name", "", #""""#), ("type", "", #""Pangaea""#), ("shape", "", #""Hexagonal""#), ("mapSize", "O:MapSize", #"volatile"#), ("mapResources", "", #""Default""#), ("mirroring", "", #""None""#), ("noRuins", "", #"false"#), ("noNaturalWonders", "", #"false"#), ("worldWrap", "", #"false"#), ("strategicBalance", "", #"false"#), ("legendaryStart", "", #"false"#), ("mods", "L:", #"[]"#), ("baseRuleset", "", #""Civ V - Gods & Kings""#), ("createdWithVersion", "", #""""#), ("seed", "", #"volatile"#), ("tilesPerBiomeArea", "", #"6"#), ("maxCoastExtension", "", #"3"#), ("elevationExponent", "", #"0.7"#), ("temperatureintensity", "", #"0.6"#), ("vegetationRichness", "", #"0.4"#), ("rareFeaturesRichness", "", #"0.05"#), ("resourceRichness", "", #"0.1"#), ("waterThreshold", "", #"0"#), ("temperatureShift", "", #"0"#)],
    "MapSize": [("name", "", #""""#), ("radius", "", #"0"#), ("width", "", #"0"#), ("height", "", #"0"#)],
    "Tile": [("militaryUnit", "O:MapUnit", #"null"#), ("civilianUnit", "O:MapUnit", #"null"#), ("airUnits", "L:MapUnit", #"[]"#), ("position", "O:HexCoord", #"{}"#), ("baseTerrain", "", #"null"#), ("terrainFeatures", "L:", #"[]"#), ("exploredBy", "L:", #"[]"#), ("naturalWonder", "", #"null"#), ("resource", "", #"null"#), ("resourceAmount", "", #"0"#), ("improvement", "", #"null"#), ("improvementIsPillaged", "", #"false"#), ("improvementQueue", "L:ImprovementQueueEntry", #"[]"#), ("roadStatus", "", #""None""#), ("roadIsPillaged", "", #"false"#), ("roadOwner", "", #""""#), ("hasBottomRightRiver", "", #"false"#), ("hasBottomRiver", "", #"false"#), ("hasBottomLeftRiver", "", #"false"#), ("history", "O:TileHistory", #"{}"#), ("continent", "", #"-1"#)],
    "MapUnit": [("owner", "", #"null"#), ("originalOwner", "", #"null"#), ("name", "", #"null"#), ("instanceName", "", #"null"#), ("currentMovement", "", #"0"#), ("health", "", #"100"#), ("id", "", #"-1"#), ("action", "", #"null"#), ("automated", "", #"false"#), ("escorting", "", #"false"#), ("automatedRoadConnectionDestination", "O:HexCoord", #"null"#), ("attacksThisTurn", "", #"0"#), ("promotions", "O:UnitPromotions", #"{}"#), ("due", "", #"true"#), ("isTransported", "", #"false"#), ("turnsFortified", "", #"0"#), ("abilityToTimesUsed", "M:", #"{}"#), ("religion", "", #"null"#), ("religiousStrengthLost", "", #"0"#), ("movementMemories", "L:UnitMovementMemory", #"[]"#), ("mostRecentMoveType", "", #""UnitMoved""#), ("attacksSinceTurnStart", "L:HexCoord", #"[]"#), ("statusMap", "M:UnitStatus", #"{}"#)],
    "UnitMovementMemory": [("position", "O:HexCoord", #"{}"#), ("type", "", #""UnitMoved""#)],
    "UnitStatus": [("name", "", #""""#), ("turnsLeft", "", #"1"#)],
    "ImprovementQueueEntry": [("improvement", "", #""""#), ("turnsToImprovement", "", #"0"#)],
    "TileHistoryState": [("owningCivName", "", #"null"#), ("cityCenterType", "", #""None""#)],
    "StartingLocation": [("position", "O:HexCoord", #"{}"#), ("nation", "", #""""#), ("usage", "", #""Player""#)],
    "GameParameters": [("difficulty", "", #""Prince""#), ("speed", "", #""Quick""#), ("randomNumberOfPlayers", "", #"false"#), ("minNumberOfPlayers", "", #"3"#), ("maxNumberOfPlayers", "", #"3"#), ("players", "L:Player", #"volatile"#), ("randomNumberOfCityStates", "", #"false"#), ("minNumberOfCityStates", "", #"6"#), ("maxNumberOfCityStates", "", #"6"#), ("numberOfCityStates", "", #"6"#), ("enableRandomNationsPool", "", #"false"#), ("randomNationsPool", "L:", #"[]"#), ("noCityRazing", "", #"false"#), ("noBarbarians", "", #"false"#), ("ragingBarbarians", "", #"false"#), ("oneCityChallenge", "", #"false"#), ("godMode", "", #"false"#), ("nuclearWeaponsEnabled", "", #"true"#), ("espionageEnabled", "", #"false"#), ("noStartBias", "", #"false"#), ("shufflePlayerOrder", "", #"false"#), ("allowDuplicateCivs", "", #"false"#), ("victoryTypes", "L:", #"[]"#), ("startingEra", "", #""Ancient era""#), ("showVictoryStats", "", #"true"#), ("showCivilizationStats", "", #"null"#), ("showDemographics", "", #"false"#), ("showRankings", "", #"true"#), ("showCharts", "", #"true"#), ("hideOtherCivilizationStats", "", #"false"#), ("showAdditionalRankingTypes", "", #"false"#), ("isOnlineMultiplayer", "", #"false"#), ("multiplayerServerUrl", "", #"null"#), ("anyoneCanSpectate", "", #"true"#), ("minutesUntilSkipTurn", "", #"1440"#), ("minutesUntilForceResign", "", #"4320"#), ("minutesRecoveredPerTurn", "", #"1440"#), ("baseRuleset", "", #""Civ V - Gods & Kings""#), ("mods", "L:", #"[]"#), ("maxTurns", "", #"500"#), ("acceptedModCheckErrors", "", #""""#)],
    "Player": [("chosenCiv", "", #""Random""#), ("playerType", "", #""AI""#), ("playerId", "", #""""#)],
    "VictoryData": [("winningCiv", "", #""""#), ("victoryType", "", #""""#), ("victoryTurn", "", #"0"#)],
    "GameInfoPreview": [("civilizations", "L:CivilizationInfoPreview", #"[]"#), ("difficulty", "", #""Chieftain""#), ("gameParameters", "O:GameParameters", #"volatile"#), ("turns", "", #"0"#), ("gameId", "", #""""#), ("currentPlayer", "", #""""#), ("currentTurnStartTime", "", #"volatile"#)],
    "CivilizationInfoPreview": [("civName", "", #""""#), ("civID", "", #""""#), ("playerType", "", #""AI""#), ("playerId", "", #""""#), ("playerMinutesBeforeForceResign", "", #"4320"#), ("totalTurnTimeSeconds", "", #"0"#), ("turnsPlayedAsHuman", "", #"0"#), ("isAlive", "", #"null"#)],   // isAlive: Unciv 4.22.11 (9ee81aafe)
]
/// Written by their own serializer (Json.Serializable: Notification.kt:84, TileHistory.kt:65; json()'s HexCoord.Serializer,
/// HexMath.kt:425-433), not field by field: compared as a whole, never walked into.
let uncivOpaqueClasses: Set<String> = ["HexCoord", "Notification", "TileHistory"]
