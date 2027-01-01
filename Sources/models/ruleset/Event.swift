// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
struct EventChoiceDef: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let text: String
    let uniques: [String]
    let uniqueObjects: [Unique]
    let civilopediaText: [CivilopediaLine]
    let keyShortcut: String
    private enum CodingKeys: String, CodingKey { case name, text, uniques, civilopediaText, keyShortcut }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        uniques = try c.decodeIfPresent([String].self, forKey: .uniques) ?? []
        uniqueObjects = uniques.map(Unique.init)
        civilopediaText = try c.decodeIfPresent([CivilopediaLine].self, forKey: .civilopediaText) ?? []
        keyShortcut = try c.decodeIfPresent(String.self, forKey: .keyShortcut) ?? ""
    }
}

struct EventDef: Decodable, Identifiable {
    enum Presentation: String, Decodable { case None, Alert, Floating }
    var id: String { name }
    let name: String
    let presentation: Presentation
    let text: String
    let uniques: [String]
    let uniqueObjects: [Unique]
    let civilopediaText: [CivilopediaLine]
    let choices: [EventChoiceDef]
    private enum CodingKeys: String, CodingKey { case name, presentation, text, uniques, civilopediaText, choices }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        presentation = try c.decodeIfPresent(Presentation.self, forKey: .presentation) ?? .Alert
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        uniques = try c.decodeIfPresent([String].self, forKey: .uniques) ?? []
        uniqueObjects = uniques.map(Unique.init)
        civilopediaText = try c.decodeIfPresent([CivilopediaLine].self, forKey: .civilopediaText) ?? []
        choices = try c.decodeIfPresent([EventChoiceDef].self, forKey: .choices) ?? []
    }
    /// Unciv Event: tutorial tasks are events named "Tutorial Task: [X]".
    var isTutorialTask: Bool { name.hasPrefix("Tutorial Task: [") }
    var tutorialTaskName: String? { isTutorialTask ? Translations.placeholderParameters(name).first : nil }
    var description: String { civilopediaText.map { $0.text }.filter { !$0.isEmpty }.joined(separator: " ") }
}

/// Unciv Event / EventChoice (models/ruleset/Event.kt + UniqueTriggerActivation "Triggers a [event] event"):
/// an event is available when its OnlyAvailable/Unavailable conditionals hold; Alert presentation asks the player,
/// None picks a random matching choice, Floating just shows the text.
extension GameState {
    /// Unciv IHasUniques.isAvailable: every "Only available" holds and no "Unavailable" does, in the given context.
    private func eventObjectIsAvailable(_ uniques: [Unique], _ ctx: UniqueContext) -> Bool {
        if uniques.contains(where: { $0.pattern == "Only available" && !conditionalsHold($0, ctx) }) { return false }
        return !uniques.contains(where: { $0.pattern == "Unavailable" && conditionalsHold($0, ctx) })
    }
    /// The context the event popup checks with (Unciv RenderEvent: the viewing civ and the event's unit).
    private func eventPopupContext(civId: Int, unitId: Int?) -> UniqueContext {
        UniqueContext(civId: civId, unit: unitId.flatMap { unit($0) })
    }
    func eventIsAvailable(_ e: EventDef, civId: Int, unitId: Int? = nil) -> Bool {
        eventObjectIsAvailable(e.uniqueObjects, eventPopupContext(civId: civId, unitId: unitId))
    }
    func matchingChoices(_ e: EventDef, civId: Int, unitId: Int? = nil) -> [EventChoiceDef] {
        matchingChoices(e, eventPopupContext(civId: civId, unitId: unitId)) ?? []
    }
    /// Unciv AlertType.Event.getActions (5.0.12): the choices of an Event alert ("name|unitId") available right now. None
    /// (the event unknown, unavailable or without choices) leaves the alert no action: its popup does not open.
    func eventAlertChoices(_ a: PopupAlert, civId: Int) -> [EventChoiceDef] {
        let parts = a.value.split(separator: "|", maxSplits: 1).map(String.init)
        guard let e = rs.events.first(where: { $0.name == parts.first }) else { return [] }
        return matchingChoices(e, civId: civId, unitId: parts.count > 1 ? Int(parts[1]) : nil)
    }
    /// Unciv Event.getMatchingChoices: nil when the event itself is unavailable or no choice is; an event without
    /// choices gives an empty list.
    func matchingChoices(_ e: EventDef, _ ctx: UniqueContext) -> [EventChoiceDef]? {
        guard eventObjectIsAvailable(e.uniqueObjects, ctx) else { return nil }
        if e.choices.isEmpty { return [] }
        let available = e.choices.filter { eventObjectIsAvailable($0.uniqueObjects, ctx) }
        if available.isEmpty { return nil }
        // Unciv 4.22.8: "Only the first available choice is offered" (OnlyFirstAvailableChoiceIsChosen) - a when/case event
        if e.uniqueObjects.contains(where: { $0.pattern == "Only the first available choice is offered" && conditionalsHold($0, ctx) }) {
            return [available[0]]
        }
        return available
    }
    /// Unciv UniqueTriggerActivation.getTriggerFunction, TriggerEvent: `ctx` is the trigger's own
    /// GameContext(civInfo, city, unit, tile) - the city or unit that fired it, never the capital in their place.
    @discardableResult
    func triggerEvent(_ name: String, civId: Int, unitId: Int? = nil, triggerUniqueText: String = "", context: UniqueContext? = nil) -> Bool {
        let ctx = context ?? UniqueContext(civId: civId, unit: unitId.flatMap { unit($0) }, tile: unitId.flatMap { unit($0) }.flatMap { map[$0.coord] })
        guard let e = rs.events.first(where: { $0.name == name }), let choices = matchingChoices(e, ctx) else { return false }
        // Unciv 4.22.8: `if (choices.isEmpty()) return null` - a choiceless event triggers nothing, for any presentation
        guard !choices.isEmpty else { return false }
        // `if (civInfo.isAI() || event.presentation == Event.Presentation.None)` - the headless run plays its human as an AI
        if civ(civId)?.isPlayer != true || epochsAutoplay || e.presentation == .None {
            let pick = pickEventChoice(choices, ctx, uniqueText: triggerUniqueText)
            return triggerChoice(pick, civId: civId, unitId: unitId)
        }
        if e.presentation == .Alert { addAlert(civId, .Event, name + (unitId.map { "|\($0)" } ?? "")); return true }
        // Unciv throws NotImplementedError for a Floating event fired this way; it is shown as a notification here
        notify(civId, e.text.isEmpty ? e.name : e.text, category: .General)
        return false
    }
    /// Unciv `choices.toList().randomWeighted(rng) { it.getWeightForAiDecision(gameContext) }` with
    /// `rng = gameContext.stateBasedRandom("UniqueTriggerActivation.getTriggerFunction", unique.text.hashCode())`:
    /// a choice weighs the product of the `toPercent()` of its AiChoiceWeight uniques whose conditionals hold
    /// (no lower bound), and the walk adds `weight / total` in Float until it passes the drawn Double.
    private func pickEventChoice(_ list: [EventChoiceDef], _ ctx: UniqueContext, uniqueText: String) -> EventChoiceDef {
        var g = stateBasedRandom("UniqueTriggerActivation.getTriggerFunction", ctx, seed: javaStringHash(uniqueText))
        let weights: [Float] = list.map { c in
            c.uniqueObjects.filter { $0.pattern == "[]% weight to this choice for AI decisions" && conditionalsHold($0, ctx) }
                .reduce(Float(1)) { $0 * Float(Stats.toPercent($1.double(0))) }
        }
        let total = weights.reduce(Float(0), +)
        let roll = g.double()
        var sum: Float = 0
        if ProcEnv["EVTRACE"] != nil { print("EVTRACE t=\(uncivTurns) civ=\(civ(ctx.civId)?.nation ?? "-") text=\(uniqueText) choices=\(list.map { $0.text }) w=\(weights) roll=\(roll)") }
        for (c, w) in zip(list, weights) {
            sum += w / total
            if roll <= Double(sum) { return c }
        }
        return list[list.count - 1]
    }

    /// Unciv EventChoice.triggerChoice: fire every triggerable unique of the choice.
    @discardableResult
    /// Unciv EventChoice.triggerChoice: each triggerable unique whose conditionals hold in GameContext(civ, unit = unit),
    /// as many times as its multiplier says; whether any of them did something.
    func triggerChoice(_ choice: EventChoiceDef, civId: Int, unitId: Int? = nil) -> Bool {
        let ctx = UniqueContext(civId: civId, unit: unitId.flatMap { unit($0) })
        var success = false
        for u in multiplied(choice.uniqueObjects.filter { conditionalsHold($0, ctx) }, ctx) {
            if triggerUniques([u], civId: civId, cityId: nil, unitId: unitId) { success = true }
        }
        return success
    }
}
