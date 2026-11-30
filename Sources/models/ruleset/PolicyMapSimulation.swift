// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Unciv's Ruleset.policies / Ruleset.policyBranches as Ruleset.load builds them and Ruleset.add merges them - by object,
/// not by name - for BaseRulesetValidator.addPolicyErrors' "More than one policy with the name [] exists!" (BaseRulesetValidator.kt:
/// 211-213): a policy (or branch) of a branch that is not the object `policies` holds under its name. That happens to a policy
/// named like another (or like a branch), to a policy at the row and column of an earlier one of its branch (Ruleset.load
/// takes the earlier one out of the map), to a finisher whose json name is not "<branch> Complete" (the map keeps the json
/// name, the policy is renamed), and to the policies of a base branch a mod adds a same-named policy of its own to.
struct PolicyMapSimulation {
    /// One Policy object: the source that read it, its branch, its place there (-1: the branch itself)
    struct ID: Equatable { let source: Int; let branch: String; let index: Int }
    struct Entry { let id: ID; var name: String; let row: Int; let column: Int; let branch: String; let uniques: [String] }
    struct Branch { var own: Entry; var policies: [Entry] }

    private var policyKeys: [String] = []
    private var policies: [String: Entry] = [:]
    private var branchKeys: [String] = []
    private var branches: [String: Branch] = [:]

    /// Ruleset.load of one Policies file (Ruleset.kt:451-490): the branches by name (a name given again replaces the
    /// earlier one in its place), each into `policies`, then its policies - one at the row and column of an earlier entry
    /// of the same branch taking that entry's key out first (not for the last, the finisher, which is renamed
    /// "<branch> Complete" after it went in under its json name)
    static func load(_ raw: Any?, source: Int) -> PolicyMapSimulation {
        var sim = PolicyMapSimulation()
        for b in (raw as? [[String: Any]]) ?? [] {
            guard let name = b["name"] as? String else { continue }
            let own = Entry(id: ID(source: source, branch: name, index: -1), name: name, row: int(b["row"]), column: int(b["column"]), branch: name, uniques: b["uniques"] as? [String] ?? [])
            let list = ((b["policies"] as? [[String: Any]]) ?? []).enumerated().map { i, p in
                Entry(id: ID(source: source, branch: name, index: i), name: p["name"] as? String ?? "", row: int(p["row"]), column: int(p["column"]), branch: name, uniques: p["uniques"] as? [String] ?? [])
            }
            if sim.branches[name] == nil { sim.branchKeys.append(name) }
            sim.branches[name] = Branch(own: own, policies: list)
        }
        for key in sim.branchKeys {
            guard var branch = sim.branches[key] else { continue }
            sim.put(branch.own.name, branch.own)
            for (i, p) in branch.policies.enumerated() {
                if i != branch.policies.count - 1,
                   let conflicting = sim.policyKeys.first(where: { k in sim.policies[k].map { $0.branch == p.branch && $0.column == p.column && $0.row == p.row } ?? false }) {
                    sim.remove(conflicting)
                }
                sim.put(p.name, p)
            }
            if !branch.policies.isEmpty {
                branch.policies[branch.policies.count - 1].name = branch.own.name + " Complete"
                // the map holds the same object: its name changes there too
                let last = branch.policies[branch.policies.count - 1]
                for k in sim.policyKeys where sim.policies[k]?.id == last.id { sim.policies[k]?.name = last.name }
            }
            sim.branches[key] = branch
        }
        return sim
    }
    private static func int(_ v: Any?) -> Int { (v as? Int) ?? (v as? Double).map { Int($0) } ?? 0 }

    /// Ruleset.add's policy part (Ruleset.kt:251-284): the branches the mod's policyBranchesToRemove match and the ones it
    /// overrides leave with their policies (by their names now), the mod's branches go in at the end, its policies into
    /// the map (a name already there keeps its place), then the policies its policiesToRemove match leave the map and every
    /// branch
    mutating func add(_ other: PolicyMapSimulation, branchesToRemove: [String], policiesToRemove: [String]) {
        func removeBranch(_ key: String) {
            guard let b = branches.removeValue(forKey: key) else { return }
            branchKeys.removeAll { $0 == key }
            for p in b.policies { remove(p.name) }
        }
        for f in branchesToRemove { for k in branchKeys where branches[k].map({ PolicyMapSimulation.matches($0.own, f) }) == true { removeBranch(k) } }
        for k in branchKeys where other.branches[k] != nil { removeBranch(k) }
        for k in other.branchKeys { if let b = other.branches[k] { if branches[k] == nil { branchKeys.append(k) }; branches[k] = b } }
        for k in other.policyKeys { if let p = other.policies[k] { put(k, p) } }
        for f in policiesToRemove {
            for k in policyKeys where policies[k].map({ PolicyMapSimulation.matches($0, f) }) == true { remove(k) }
            for k in branchKeys { branches[k]?.policies.removeAll { PolicyMapSimulation.matches($0, f) } }
        }
    }
    /// Policy.matchesFilter without a state: "All"/"all", its name, "[<branch>] branch", or a tag unique of it
    private static func matches(_ p: Entry, _ filter: String) -> Bool {
        MultiFilter.multiFilter(filter) { f in
            f == "All" || f == "all" || f == p.name || f == "[\(p.branch)] branch" || p.uniques.contains { Unique($0).pattern == f }
        }
    }
    private mutating func put(_ key: String, _ e: Entry) { if policies[key] == nil { policyKeys.append(key) }; policies[key] = e }
    private mutating func remove(_ key: String) { if policies.removeValue(forKey: key) != nil { policyKeys.removeAll { $0 == key } } }

    /// The policies (then the branch itself) of each branch, in policyBranches' order, that `policies` does not hold under
    /// their name - each with its branch
    var duplicates: [(name: String, branch: String)] {
        var out: [(String, String)] = []
        for k in branchKeys {
            guard let b = branches[k] else { continue }
            for p in b.policies + [b.own] where policies[p.name]?.id != p.id { out.append((p.name, b.own.name)) }
        }
        return out
    }
}
