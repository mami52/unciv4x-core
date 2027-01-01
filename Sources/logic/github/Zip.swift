// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Compression

/// Minimal ZIP archive reader (stored and deflate entries) so mods can be downloaded straight from GitHub.
enum Zip {
    struct Entry { let name: String; let data: Data }

    static func entries(in archive: Data) throws -> [Entry] {
        let bytes = [UInt8](archive)
        guard bytes.count > 22 else { throw ZipError.notAZip }
        // End of central directory record
        var eocd = bytes.count - 22
        while eocd >= 0 && !(bytes[eocd] == 0x50 && bytes[eocd + 1] == 0x4B && bytes[eocd + 2] == 0x05 && bytes[eocd + 3] == 0x06) { eocd -= 1 }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let entryCount = Int(u16(bytes, eocd + 10))
        var offset = Int(u32(bytes, eocd + 16))
        var out: [Entry] = []
        for _ in 0..<entryCount {
            guard offset + 46 <= bytes.count, u32(bytes, offset) == 0x02014b50 else { throw ZipError.malformed }
            let method = u16(bytes, offset + 10)
            let compressedSize = Int(u32(bytes, offset + 20)), uncompressedSize = Int(u32(bytes, offset + 24))
            let nameLen = Int(u16(bytes, offset + 28)), extraLen = Int(u16(bytes, offset + 30)), commentLen = Int(u16(bytes, offset + 32))
            let localOffset = Int(u32(bytes, offset + 42))
            let name = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLen)], as: UTF8.self)
            offset += 46 + nameLen + extraLen + commentLen
            guard localOffset + 30 <= bytes.count, u32(bytes, localOffset) == 0x04034b50 else { throw ZipError.malformed }
            let lNameLen = Int(u16(bytes, localOffset + 26)), lExtraLen = Int(u16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compressedSize <= bytes.count else { throw ZipError.malformed }
            if name.hasSuffix("/") { continue }
            let raw = Data(bytes[dataStart..<(dataStart + compressedSize)])
            switch method {
            case 0: out.append(Entry(name: name, data: raw))
            case 8: out.append(Entry(name: name, data: try inflate(raw, expected: uncompressedSize)))
            default: throw ZipError.unsupportedMethod(Int(method))
            }
        }
        return out
    }

    private static func inflate(_ data: Data, expected: Int) throws -> Data {
        guard expected > 0 else { return Data() }
        var dst = [UInt8](repeating: 0, count: expected)
        let produced = data.withUnsafeBytes { src -> Int in
            compression_decode_buffer(&dst, expected, src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
        }
        guard produced == expected else { throw ZipError.malformed }
        return Data(dst)
    }
    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }

    enum ZipError: Error { case malformed, notAZip, unsupportedMethod(Int) }
}

/// Fetches Unciv mods from GitHub (repositories tagged `unciv-mod`) into Documents/Mods.
enum ModDownloader {
    /// Unciv GithubAPI.Repo: a repository as the API returns it (fields it leaves out keep Unciv's defaults), plus
    /// Unciv's own `hasUpdatedSize`, `direct_zip_url` and `release_tag` (GithubAPI.kt:182-205).
    struct Repo: Identifiable, Codable {
        var name = ""
        var full_name = ""
        var description: String? = nil
        var stargazers_count = 0
        var default_branch = ""
        var html_url = ""
        var updated_at: String? = nil
        /// Unciv GithubAPI.Repo.pushed_at: "don't use updated_at - see #6106" - GitHub moves updated_at on any change
        /// to the repository's metadata (its description, its topics), pushed_at only when commits are pushed.
        var pushed_at: String? = nil
        var owner: Owner? = Owner()          // Unciv ModUIData.author
        struct Owner: Codable { var login = ""; var avatar_url: String? = nil
            init() {}
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                login = try c.decodeIfPresent(String.self, forKey: .login) ?? ""
                avatar_url = try c.decodeIfPresent(String.self, forKey: .avatar_url)
            }
            enum CodingKeys: String, CodingKey { case login, avatar_url }
        }
        var topics: [String]? = nil
        /// Unciv Repo.size: the repository's size in kB as the API reports it (ModInfoAndActionPane shows it until getRepoSize answers)
        var size = 0
        /// Unciv Repo.direct_zip_url / release_tag: not GitHub's - set by parseUrl for a release, a commit or any other zip link
        var direct_zip_url = ""
        var release_tag = ""
        var id: String { full_name.isEmpty ? direct_zip_url : full_name }
        /// Unciv Github.repoNameToFolderName: the local folder (and display) name of a repo.
        /// GitHub replaces every special character with '-', so '-' becomes a blank again; a
        /// leading/trailing blank would break folder names, so it becomes '=' instead.
        var folderName: String { ModDownloader.repoNameToFolderName(name) }
        /// Unciv Repo.toString: `name.ifEmpty { direct_zip_url }`
        var display: String { name.isEmpty ? direct_zip_url : name }

        init() {}
        enum CodingKeys: String, CodingKey { case name, full_name, description, stargazers_count, default_branch, html_url, updated_at, pushed_at, owner, topics, size, direct_zip_url, release_tag }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            full_name = try c.decodeIfPresent(String.self, forKey: .full_name) ?? ""
            description = try c.decodeIfPresent(String.self, forKey: .description)
            stargazers_count = try c.decodeIfPresent(Int.self, forKey: .stargazers_count) ?? 0
            default_branch = try c.decodeIfPresent(String.self, forKey: .default_branch) ?? ""
            html_url = try c.decodeIfPresent(String.self, forKey: .html_url) ?? ""
            updated_at = try c.decodeIfPresent(String.self, forKey: .updated_at)
            pushed_at = try c.decodeIfPresent(String.self, forKey: .pushed_at)
            owner = try c.decodeIfPresent(Owner.self, forKey: .owner) ?? Owner()
            topics = try c.decodeIfPresent([String].self, forKey: .topics)
            size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
            // Unciv's own fields - GitHub never sends them; the mod list cache (ModListCache.json) keeps them
            direct_zip_url = try c.decodeIfPresent(String.self, forKey: .direct_zip_url) ?? ""
            release_tag = try c.decodeIfPresent(String.self, forKey: .release_tag) ?? ""
        }
    }

    /// Unciv Github.repoNameToFolderName.
    static func repoNameToFolderName(_ name: String, onlyOuterBlanks: Bool = false) -> String {
        var result = onlyOuterBlanks ? name : name.replacingOccurrences(of: "-", with: " ")
        if result.hasSuffix(" ") { result = String(result.reversed().drop { $0 == " " }.reversed()) + "=" }
        if result.hasPrefix(" ") { result = "=" + result.drop { $0 == " " } }
        return result
    }
    /// Unciv ModCategories.Category: a GitHub topic and its label; createDate / modifyDate copy GitHub's created_at /
    /// updated_at and serve nothing but evaluation.
    struct ModCategory {
        var label: String, topic: String, hidden: Bool = false, createDate: String = "", modifyDate: String = ""
    }
    /// Unciv ModCategories' INSTANCE, read from jsons/ModCategories.json as shipped (android/assets): eight categories, none
    /// hidden. "Update Mod categories" (mergeOnline) adds GitHub's other topics to it - hidden - for the rest of the run.
    @MainActor static var allCategories: [ModCategory] = [
        ModCategory(label: "All mods", topic: "unciv-mod", createDate: "2020-08-26T11:35:39Z", modifyDate: "2023-06-08T05:39:47Z"),
        ModCategory(label: "Rulesets", topic: "unciv-mod-rulesets", createDate: "2022-07-23T06:41:09Z", modifyDate: "2022-11-22T01:58:08Z"),
        ModCategory(label: "Expansions", topic: "unciv-mod-expansions", createDate: "2022-07-23T03:55:05Z", modifyDate: "2023-02-25T19:44:45Z"),
        ModCategory(label: "Graphics", topic: "unciv-mod-graphics", createDate: "2022-06-26T11:55:31Z", modifyDate: "2022-11-06T00:09:20Z"),
        ModCategory(label: "Audio", topic: "unciv-mod-audio", createDate: "2022-06-26T11:55:15Z", modifyDate: "2023-02-19T11:55:56Z"),
        ModCategory(label: "Maps", topic: "unciv-mod-maps", createDate: "2022-07-28T20:24:37Z", modifyDate: "2022-07-28T21:17:57Z"),
        ModCategory(label: "Fun", topic: "unciv-mod-fun", createDate: "2022-07-24T08:15:47Z", modifyDate: "2023-04-07T16:32:11Z"),
        ModCategory(label: "Mods of mods", topic: "unciv-mod-modsofmods", createDate: "2022-08-05T10:00:15Z", modifyDate: "2022-12-13T23:01:19Z"),
    ]
    /// Unciv ModCategories.default() - Category.All, "All mods" - its topic
    static let allModsTopic = "unciv-mod"
    /// Unciv ModCategories.asSequence(): the categories not hidden (GitHub topics), in their order - All mods first.
    @MainActor static var categories: [(label: String, topic: String)] { allCategories.filter { !$0.hidden }.map { ($0.label, $0.topic) } }

    /// Unciv GithubAPI.TopicSearchResponse: the topics GitHub found (only the fields Unciv reads)
    struct TopicSearchResponse: Decodable {
        struct Topic: Decodable { var name: String = ""; var display_name: String? = nil; var created_at: String = ""; var updated_at: String = "" }
        var items: [Topic] = []
    }
    /// Unciv Github.tryGetGithubTopics → GithubAPI.fetchGithubTopics: `/search/topics`, sorted by name ascending, for
    /// `unciv-mod repositories:>1` ("ignore unused or practically unused topics"); a failing status is null.
    static func tryGetGithubTopics() async throws -> TopicSearchResponse? {
        let (data, http) = try await apiRequest("/search/topics", query: [
            URLQueryItem(name: "sort", value: "name"), URLQueryItem(name: "order", value: "asc"),
            URLQueryItem(name: "q", value: "unciv-mod repositories:>1")])
        guard isSuccess(http) else { return nil }
        return try JSONDecoder().decode(TopicSearchResponse.self, from: data)
    }
    /// (Unciv 5.0.1, fd9786cc6: the button is the Debug tab's now and Desktop-only, so nothing on a phone calls this.)
    /// Unciv ModCategories.mergeOnline (AdvancedTab "Update Mod categories"): every topic GitHub returns, by name - a known
    /// one takes the topic's updated_at as its modifyDate, a new one is added hidden, labelled with its display_name or
    /// else its name less "unciv-mod-", capitalised (Category.labelSuggestion) - then the list is saved to the local
    /// jsons/ModCategories.json; the button shows "[n] new categories", or "Failed" when GitHub answers with an error.
    /// (A request that cannot be made at all - no connection - goes to Unciv's crash handler; here it is "Failed" too.)
    static func mergeOnlineCategories() async -> String {
        guard let topics = try? await tryGetGithubTopics() else { return "Failed" }
        return await MainActor.run {
            var newCount = 0
            for topic in topics.items.sorted(by: { $0.name < $1.name }) {
                if let i = allCategories.firstIndex(where: { $0.topic == topic.name }) {
                    allCategories[i].modifyDate = topic.updated_at
                } else {
                    let display = topic.display_name.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                    var label = display ?? (topic.name.hasPrefix("unciv-mod-") ? String(topic.name.dropFirst("unciv-mod-".count)) : topic.name)
                    if display == nil, let first = label.first { label = first.uppercased() + label.dropFirst() }
                    allCategories.append(ModCategory(label: label, topic: topic.name, hidden: true, createDate: topic.created_at, modifyDate: topic.updated_at))
                    newCount += 1
                }
            }
            saveCategories()
            return "[\(newCount)] new categories"   // Unciv ModCategories.mergeOnline: a translatable template
        }
    }
    /// Unciv ModCategories.save: the list, pretty-printed, to the local jsons/ModCategories.json (a field at its default -
    /// hidden false - left out, as Unciv's Json writes it)
    @MainActor private static func saveCategories() {
        let list: [[String: Any]] = allCategories.map { c in
            var d: [String: Any] = ["label": c.label, "topic": c.topic, "createDate": c.createDate, "modifyDate": c.modifyDate]
            if c.hidden { d["hidden"] = true }
            return d
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys]) else { return }
        let dir = localDirectory.appendingPathComponent("jsons")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent("ModCategories.json"))
    }
    /// Unciv GithubAPI.RepoSearch
    struct RepoSearch: Decodable {
        let items: [Repo]; var incomplete_results: Bool? = nil; var total_count: Int? = nil
        /// not in the response: its Link header names a next page (5.0.12)
        var hasNext = false
        private enum CodingKeys: String, CodingKey { case items, incomplete_results, total_count }
    }
    /// Unciv GithubAPI.MAX_SEARCH_RESULTS: GitHub serves no more per search, a page past it is a 422
    static let maxSearchResults = 1000
    /// Unciv ModManagementScreen.amountPerPage
    static let amountPerPage = 100

    /// Unciv GithubAPI.baseUrl. A DEBUG build may point it elsewhere with the MODAPI_BASE environment variable
    /// (SIMCTL_CHILD_MODAPI_BASE) - the mod manager's local mock server; a release build always asks GitHub.
    static let apiBase: String = {
        #if DEBUG
        if let b = ProcEnv["MODAPI_BASE"], !b.isEmpty { return b }
        #endif
        return "https://api.github.com"
    }()

    /// Unciv GithubAPI.request (GithubAPI.kt:69-79): an API request with Unciv's headers, waiting out a rate limit
    /// up to three times (consumeRateLimit, :128-135: only a 403/429 that carries `x-ratelimit-remaining` - 5.0.12: a 0 too, the usual case - waits
    /// until `x-ratelimit-reset` and asks again). The response comes back whatever its status.
    static func apiRequest(_ path: String, query: [URLQueryItem] = [], maxRateLimitedRetries: Int = 3) async throws -> (Data, HTTPURLResponse?) {
        var comps = URLComponents(string: apiBase + path)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        if let http, http.statusCode == 403 || http.statusCode == 429 {
            let remaining = Int(http.value(forHTTPHeaderField: "x-ratelimit-remaining") ?? "") ?? -1
            if remaining >= 0 {
                let reset = Double(http.value(forHTTPHeaderField: "x-ratelimit-reset") ?? "") ?? 0
                let wait = reset - Date().timeIntervalSince1970
                if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                if maxRateLimitedRetries <= 0 { return (data, http) }
                return try await apiRequest(path, query: query, maxRateLimitedRetries: maxRateLimitedRetries - 1)
            }
        }
        return (data, http)
    }
    private static func isSuccess(_ http: HTTPURLResponse?) -> Bool { (200..<300).contains(http?.statusCode ?? 200) }

    /// Unciv Github.tryGetGithubReposWithTopic → GithubAPI.fetchGithubReposWithTopic(search, page, amountPerPage): one
    /// page of the repositories tagged unciv-mod, forks included, by stars - `q = "$search topic:unciv-mod fork:true"`
    /// (the mod manager's list passes an empty search). A failing status is Unciv's `null` (ModError.modList).
    static func fetchPage(_ page: Int, amountPerPage: Int = ModDownloader.amountPerPage, search: String = "") async throws -> RepoSearch {
        let (data, http) = try await apiRequest("/search/repositories", query: [
            URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "per_page", value: "\(amountPerPage)"),
            URLQueryItem(name: "sort", value: "stars"), URLQueryItem(name: "q", value: "\(search) topic:unciv-mod fork:true")])
        guard isSuccess(http) else { throw ModError.modList }
        var result = try JSONDecoder().decode(RepoSearch.self, from: data)
        result.hasNext = http?.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") ?? false
        return result
    }

    /// Unciv ModManagementScreen.reloadOnlineMods → tryDownloadPage(1) → addModInfoFromRepoSearch (ModManagementScreen.kt:287-376):
    /// every page in turn until no next one is named, one is empty or the count is reached (5.0.12: a short page is not the
    /// end, GitHub leaves results out of any page). Each repository's name becomes its folder name
    /// (`repo.name = repo.name.repoNameToFolderName()`); an installed copy whose ModOptions.lastUpdated is set and differs
    /// from pushed_at has an update (decided before anything is rewritten), and an installed copy whose ModOptions has no
    /// author gets the repository's metadata written into it (Github.rewriteModOptions). The page goes on with the names
    /// that have an update; any page marked incomplete_results makes it "Online query result is incomplete".
    static func fetchAllMods(onPage: @MainActor ([Repo], Set<String>) -> Void) async throws -> Bool {
        var page = 1, incomplete = false
        while true {
            let result: RepoSearch
            do { result = try await fetchPage(page) } catch ModError.modList where page > 1 { return incomplete }   // Unciv's null: past the end
            incomplete = incomplete || result.incomplete_results == true
            var items = result.items
            var updated = Set<String>()
            for i in items.indices {
                items[i].name = repoNameToFolderName(items[i].name)
                let repo = items[i]
                let folder = Ruleset.modsDirectory.appendingPathComponent(repo.name)
                guard FileManager.default.fileExists(atPath: folder.path) else { continue }
                let lastUpdated = installedLastUpdated(repo.name)
                if lastUpdated != "" && lastUpdated != (repo.pushed_at ?? "") && !legacyUpToDate(repo) { updated.insert(repo.name) }
                if ((installedModOptions(repo.name)["author"] as? String) ?? "").isEmpty { rewriteModOptions(repo, folder: folder) }
            }
            await onPage(items, updated)
            if !result.hasNext || result.items.isEmpty || page * amountPerPage >= min(result.total_count ?? 0, maxSearchResults) { return incomplete }
            if Task.isCancelled { return false }
            page += 1
        }
    }

    /// Unciv ModUIData.matchesFilter: the category first (All mods passes everything, otherwise the topic must be
    /// among the mod's topics), then an empty text, or the text in the name or the author (case-insensitive).
    static func matchesFilter(name: String, author: String, topics: [String], text: String, topic: String) -> Bool {
        if topic != allModsTopic && !topics.contains(topic) { return false }
        if text.isEmpty { return true }
        return name.range(of: text, options: .caseInsensitive) != nil || author.range(of: text, options: .caseInsensitive) != nil
    }
    /// Unciv ModOptions of an installed mod (jsons/ModOptions.json), where Github.rewriteModOptions puts the repository's
    /// metadata. A copy an earlier Epochs installed kept author / topics / lastUpdated in `.author`, `.topics` and
    /// `.lastUpdated` beside the files instead - read when the ModOptions has none.
    static func installedAuthor(_ mod: String) -> String {
        if let a = installedModOptions(mod)["author"] as? String, !a.isEmpty { return a }
        return legacyMarker(mod, ".author") ?? ""
    }
    static func installedTopics(_ mod: String) -> [String] {
        if let t = installedModOptions(mod)["topics"] as? [String], !t.isEmpty { return t }
        return legacyMarker(mod, ".topics")?.split(separator: "\n").map(String.init) ?? []
    }
    /// Unciv Ruleset.getSummary of an installed mod's own ruleset: "Base Ruleset", then "[n] Techs", Nations, Units,
    /// Buildings, Resources, Improvements, Religions, Beliefs for each file with entries (a name given twice counts once)
    static func installedSummary(_ mod: String) -> String {
        if let dir = builtinRulesetDirectory(mod) { return rulesetSummary(dir: dir, isBaseRuleset: true) }
        return rulesetSummary(dir: Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons"), isBaseRuleset: Ruleset.isBaseRulesetMod(mod))
    }
    /// A shipped base ruleset's own folder (Unciv's RulesetCache holds them beside the mods, BaseRuleset), nil for a mod
    static func builtinRulesetDirectory(_ name: String) -> URL? {
        guard Ruleset.builtinBaseRulesets.contains(name), let root = Bundle.main.resourceURL?.appendingPathComponent("GameData/Rulesets/\(name)") else { return nil }
        return root
    }
    private static func rulesetSummary(dir: URL, isBaseRuleset: Bool) -> String {
        func count(_ file: String) -> Int {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent(file + ".json")), let c = Ruleset.cleanModJSON(d),
                  let a = (try? JSONSerialization.jsonObject(with: c)) as? [Any] else { return 0 }
            if file == "Religions" { return Set(a.compactMap { $0 as? String }).count }
            return Set(a.compactMap { ($0 as? [String: Any])?["name"] as? String }).count
        }
        var parts: [String] = []
        if isBaseRuleset { parts.append(L("Base Ruleset")) }
        for (file, label) in [("Techs", "Techs"), ("Nations", "Nations"), ("Units", "Units"), ("Buildings", "Buildings"), ("TileResources", "Resources"),
                              ("TileImprovements", "Improvements"), ("Religions", "Religions"), ("Beliefs", "Beliefs")] {
            let n = count(file); if n > 0 { parts.append(L("[\(n)] \(label)")) }
        }
        return parts.joined(separator: ", ")
    }
    /// Unciv `ruleset.nations.any()` of an installed mod's own ruleset (jsons/Nations.json has an entry)
    static func installedHasNations(_ mod: String) -> Bool {
        let url = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons/Nations.json")
        guard let d = try? Data(contentsOf: url), let c = Ruleset.cleanModJSON(d), let a = (try? JSONSerialization.jsonObject(with: c)) as? [Any] else { return false }
        return !a.isEmpty
    }
    /// Unciv ModOptions.lastUpdated (ModUIData.lastUpdated, the date sort and the update check)
    static func installedLastUpdated(_ mod: String) -> String {
        if let d = installedModOptions(mod)["lastUpdated"] as? String, !d.isEmpty { return d }
        return legacyMarker(mod, ".lastUpdated") ?? ""
    }
    /// Unciv ModOptions.modUrl / defaultBranch / modSize (ModInfoAndActionPane.update(mod: Ruleset))
    static func installedModUrl(_ mod: String) -> String { (installedModOptions(mod)["modUrl"] as? String) ?? "" }
    static func installedBranch(_ mod: String) -> String { (installedModOptions(mod)["defaultBranch"] as? String) ?? "" }
    static func installedModSize(_ mod: String) -> Int { (installedModOptions(mod)["modSize"] as? Int) ?? 0 }
    private static func legacyMarker(_ mod: String, _ file: String) -> String? {
        try? String(contentsOf: Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent(file), encoding: .utf8)
    }
    static func installedModOptions(_ mod: String) -> [String: Any] {
        let url = Ruleset.modsDirectory.appendingPathComponent(mod).appendingPathComponent("jsons/ModOptions.json")
        guard let raw = try? Data(contentsOf: url), let cleaned = Ruleset.cleanedModJSON(raw),
              let obj = (try? JSONSerialization.jsonObject(with: cleaned)) as? [String: Any] else { return [:] }
        return obj
    }

    /// Unciv Github.rewriteModOptions (Github.kt:166-198): the repository's metadata into the mod's jsons/ModOptions.json
    /// (a fresh ModOptions when it has none) - modUrl, defaultBranch, lastUpdated (pushed_at), author, modSize, topics;
    /// a GitHub repository overwrites them all, a direct zip link only fills what the zip's own ModOptions leaves at its
    /// default. The rest of the file is kept. A mod without preview.jpg/png first gets the owner's avatar saved as one
    /// (trySaveAvatarAsPreview).
    static func rewriteModOptions(_ repo: Repo, folder: URL) {
        // Github.kt:203-204: a mod without a preview gets the owner's avatar as one, so a local mod always has a preview
        let fm = FileManager.default
        if !fm.fileExists(atPath: folder.appendingPathComponent("preview.jpg").path) && !fm.fileExists(atPath: folder.appendingPathComponent("preview.png").path) {
            trySaveAvatarAsPreview(folder, repo)
        }
        let file = folder.appendingPathComponent("jsons/ModOptions.json")
        var opts: [String: Any] = [:]
        if let raw = try? Data(contentsOf: file), let cleaned = Ruleset.cleanedModJSON(raw),
           let obj = (try? JSONSerialization.jsonObject(with: cleaned)) as? [String: Any] { opts = obj }
        let overwriteAlways = repo.direct_zip_url.isEmpty
        func str(_ k: String, _ d: String = "") -> String { (opts[k] as? String) ?? d }
        if overwriteAlways || str("modUrl").isEmpty { opts["modUrl"] = repo.html_url }
        if overwriteAlways || str("defaultBranch", "master") == "master" && !repo.default_branch.isEmpty { opts["defaultBranch"] = repo.default_branch }
        if overwriteAlways || str("lastUpdated").isEmpty { opts["lastUpdated"] = repo.pushed_at ?? "" }
        if overwriteAlways || str("author").isEmpty { opts["author"] = repo.owner?.login ?? "" }
        if overwriteAlways || ((opts["modSize"] as? Int) ?? 0) == 0 { opts["modSize"] = repo.size }
        if overwriteAlways || ((opts["topics"] as? [String]) ?? []).isEmpty { opts["topics"] = repo.topics ?? [] }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: opts, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: file) }
    }

    enum ModError: LocalizedError {
        /// Unciv Github.tryGetGithubReposWithTopic returns null for a failing status: LoadOrSaveScreen.loadMissingMods says
        /// "Could not download mod list." (the mod manager's own list, ModManagementScreen.tryDownloadPage, says nothing).
        case modList
        /// Unciv GithubAPI.downloadAndExtract's UncivShowableException; its message is translated when shown
        /// (UncivShowableException.getLocalizedMessage = message.tr()).
        case download(String)
        case zipSlip
        /// Unciv downloadAndExtract returning null: ModManagementScreen.downloadMod's "Could not download [name]"
        case failed
        var errorDescription: String? {
            switch self {
            case .modList: return L("Could not download mod list.")
            case .download(let message): return L(message)
            case .zipSlip: return L("That is not a valid ZIP file")
            case .failed: return nil
            }
        }
    }

    /// Unciv GithubAPI.downloadAndExtract, the archive's response before it is unpacked - in this order: 404 "Mod archive
    /// not found"; 403 with a `CF-RAY` header and `cf-mitigated: challenge` "Blocked by Cloudflare"; 401-403 and 407
    /// "Servers requiring authentication are not supported"; 300-499 "Unexpected response: [body]"; 500-599 "Server
    /// failure: [body}]" (Unciv's own `}}]` leaves a "}" after the body); anything else not 2xx "Unknown Issue!" with the
    /// status and the body.
    static func downloadFailure(status: Int, header: (String) -> String?, body: () -> String) -> ModError? {
        switch status {
        case 200...299: return nil
        case 404: return .download("Mod archive not found")
        case 403 where header("CF-RAY") != nil && (header("cf-mitigated") ?? "") == "challenge": return .download("Blocked by Cloudflare")
        case 401...403, 407: return .download("Servers requiring authentication are not supported")
        case 300...499: return .download("Unexpected response: [\(body())]")
        case 500...599: return .download("Server failure: [\(body())}]")
        default: return .download("Unknown Issue!\nStatus: \(status)\nBody:[\(body())}]")
        }
    }

    // MARK: Unciv GithubAPI.parseUrl (GithubAPI.kt:283-365)
    private static func matchEntire(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.range == NSRange(s.startIndex..., in: s) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
    /// Unciv Repo.parseUrl: a repository page (asked of the API for its default branch), a branch zip, a branch page,
    /// a release tag zip or page, a commit zip - and any other http(s) link as a direct zip download. `nil` is an
    /// invalid link (not http/https).
    static func parseUrl(_ url: String) async -> Repo? {
        var repo = Repo()
        func processMatch(_ g: [String]) -> Repo { repo.html_url = g[1]; repo.owner = Repo.Owner(); repo.owner?.login = g[2]; repo.name = g[3]; repo.default_branch = g[4]; return repo }
        repo.html_url = url
        repo.default_branch = "master"
        if let g = matchEntire(#"^(.*/(.*)/(.*))/archive/(?:.*/)?heads/([^.]+).zip$"#, url) { return processMatch(g) }
        if let g = matchEntire(#"^(.*/(.*)/(.*))/tree/(.+?)/?$"#, url) { return processMatch(g) }
        if let g = matchEntire(#"^(.*/(.*)/(.*))/archive/(?:.*/)?tags/(.+).zip$"#, url) {
            repo = processMatch(g); repo.release_tag = repo.default_branch; repo.direct_zip_url = url; return repo
        }
        if let g = matchEntire(#"^(.*/(.*)/(.*))/releases/(?:.*/)?tag/(.+?)/?$"#, url) {
            repo = processMatch(g); repo.release_tag = repo.default_branch
            repo.direct_zip_url = "\(repo.html_url)/archive/refs/tags/\(repo.release_tag).zip"   // getUrlForReleaseZip
            return repo
        }
        if let g = matchEntire(#"^(.*/(.*)/(.*))/archive/([0-9a-z]{40})\.zip$"#, url) {
            repo = processMatch(g); repo.direct_zip_url = url; return repo
        }
        if let g = matchEntire(#"^.*//.*/(.+)/(.+?)/?$"#, url) {
            // Repo.query: the API's repository, or null for a failing status
            if let (data, http) = try? await apiRequest("/repos/\(g[1])/\(g[2])"), isSuccess(http),
               let r = try? JSONDecoder().decode(Repo.self, from: data) { return r }
        }
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") { return nil }
        repo.html_url = ""
        repo.direct_zip_url = url
        repo.owner = Repo.Owner(); repo.owner?.login = "-unknown-"
        repo.default_branch = "master"
        if let g = matchEntire(#"^.*//(?:.*/)*([^/]+\.zip)$"#, url) { repo.name = g[1] }
        repo.full_name = repo.name
        return repo
    }

    /// Unciv GithubAPI.getUrlForBranchZip: the github.com archive of the branch (`$gitRepoUrl/archive/refs/heads/$branch.zip`,
    /// or `/archive/$sha.zip` for a 40-digit commit)
    static func branchZipURL(_ gitRepoUrl: String, _ branch: String) -> String {
        let isSha = branch.count == 40 && branch.allSatisfy { $0.isHexDigit }
        return gitRepoUrl + (isSha ? "/archive/\(branch).zip" : "/archive/refs/heads/\(branch).zip")
    }
    /// Kotlin String.hashCode().toString(16) (the temp folder's name)
    private static func javaHashHex(_ s: String) -> String {
        var h: Int32 = 0
        for u in s.utf16 { h = h &* 31 &+ Int32(u) }
        return String(Int(h), radix: 16)
    }
    /// Unciv parseNameFromDisposition (GithubAPI.kt:466-475)
    static func parseNameFromDisposition(_ disposition: String?, _ def: String) -> String {
        func removeZipExtension(_ s: String) -> String { (s.hasSuffix(".zip") ? String(s.dropLast(4)) : s).replacingOccurrences(of: ".", with: " ") }
        guard let disposition, let re = try? NSRegularExpression(pattern: #"attachment;\s*filename\s*=\s*(["'])?(.*?)\1(;|$)"#),
              let m = re.firstMatch(in: disposition, options: .anchored, range: NSRange(disposition.startIndex..., in: disposition)),
              let r = Range(m.range(at: 2), in: disposition) else { return removeZipExtension(def) }
        return removeZipExtension(String(disposition[r]))
    }
    private static func matchesAny(_ name: String, _ patterns: [String]) -> Bool {
        patterns.contains { matchEntireCI($0, name) }
    }
    private static func matchEntireCI(_ p: String, _ s: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: "^(?:" + p + ")$", options: .caseInsensitive) else { return false }
        return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    private static let goodFolders = ["Images", "jsons", "maps", "music", "scenarios", "sounds", "voices", "Images\\..*", "\\.github"]
    private static let goodFiles = [".*\\.atlas", ".*\\.png", "preview.jpg", ".*\\.md", "Atlases.json", "\\.nomedia", "license"]
    private static func list(_ dir: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] }
    private static func isDir(_ u: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    /// Unciv isValidModFolder (GithubAPI.kt:516-525)
    static func isValidModFolder(_ dir: URL) -> Bool {
        var good = 0, bad = 0
        for f in list(dir) { if matchesAny(f.lastPathComponent, isDir(f) ? goodFolders : goodFiles) { good += 1 } else { bad += 1 } }
        return good > 0 && good > bad
    }
    /// Unciv choosePrettierName (GithubAPI.kt:541-556)
    static func choosePrettierName(_ folderName: String, _ defaultModName: String) -> String {
        let isHex: (Character) -> Bool = { c in c.isASCII && c.isHexDigit }
        if defaultModName.allSatisfy(isHex) && folderName.hasSuffix(defaultModName) {
            var s = String(folderName.dropLast(defaultModName.count)); if s.hasSuffix("-") { s.removeLast() }; return s
        }
        func isMixedCase(_ s: String) -> Bool { s != s.lowercased() && s != s.uppercased() }
        if defaultModName.lowercased().hasPrefix(folderName.lowercased()) && isMixedCase(defaultModName) && !isMixedCase(folderName) {
            var s = defaultModName
            if s.hasSuffix("-main") { s.removeLast(5) }
            if s.hasSuffix("-master") { s.removeLast(7) }
            return s
        }
        return folderName
    }

    /// Unciv GithubAPI.downloadAndExtract (GithubAPI.kt:375-457): the archive unpacked into a temp folder in Mods; its
    /// structure resolved (the mod at the root, or in its one subfolder - else "Invalid Mod archive structure"); the
    /// folder name the subfolder's (or the Content-Disposition file name), less "-<branch>", through repoNameToFolderName;
    /// an existing copy moved aside to "<name>.updating" while the new one moves in, then removed; and
    /// Github.rewriteModOptions. Returns the mod's folder name.
    /// Unciv DownloadAndExtractState.message: "{Downloading...} n%" (0..100), "Finishing..." past 101%
    static func progressMessage(_ percent: Int64) -> String {
        percent > 101 ? L("Finishing...") : L("Downloading...") + " \(min(100, max(0, percent)))%"
    }
    /// Unciv GithubAPI.Repo.downloadAndExtract's reportProgress (onDownload): the bytes received over the Content-Length,
    /// or without one over the reported size (kB) * 1024 * 4 / 5; nothing when that is not positive
    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let fallbackSize: Int64
        let report: @MainActor (String) -> Void
        init(fallbackSize: Int64, report: @escaping @MainActor (String) -> Void) { self.fallbackSize = fallbackSize; self.report = report }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let fallback = fallbackSize, report = report
            Task.detached {
                while task.state == .running || task.state == .suspended {
                    let expected = task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : fallback
                    let received = task.countOfBytesReceived
                    if expected > 0, received > 0 { let msg = progressMessage(received * 100 / expected); await MainActor.run { report(msg) } }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
    }
    static func downloadAndExtract(_ repo: Repo, progress: (@MainActor (String) -> Void)? = nil) async throws -> String {
        let modsFolder = Ruleset.modsDirectory
        let fm = FileManager.default
        var modNameFromFileName = repo.name
        let defaultBranch = repo.default_branch
        let zipUrl: String, tempName: String
        if repo.direct_zip_url.isEmpty {
            zipUrl = branchZipURL(repo.html_url, defaultBranch)
            tempName = "temp-" + javaHashHex(repo.html_url)
        } else {
            zipUrl = repo.direct_zip_url
            tempName = "temp-" + javaHashHex(repo.display)
        }
        let unzipDestination = modsFolder.appendingPathComponent(tempName)
        try? fm.removeItem(at: unzipDestination)
        guard let url = URL(string: zipUrl) else { throw ModError.failed }
        let delegate = progress.map { ProgressDelegate(fallbackSize: Int64(repo.size) * 1024 * 4 / 5, report: $0) }
        let (data, resp) = try await URLSession.shared.data(from: url, delegate: delegate)
        let http = resp as? HTTPURLResponse
        if let http, let failure = downloadFailure(status: http.statusCode, header: { http.value(forHTTPHeaderField: $0) },
                                                    body: { String(decoding: data, as: UTF8.self) }) { throw failure }
        modNameFromFileName = parseNameFromDisposition(http?.value(forHTTPHeaderField: "Content-Disposition"), modNameFromFileName)
        // extractZipStream: a ZipException (and an entry pointing outside the destination) is "That is not a valid ZIP file";
        // a body that is no zip at all yields no entries (ZipInputStream.nextEntry is null)
        let entries: [Zip.Entry]
        do { entries = try Zip.entries(in: data) } catch Zip.ZipError.notAZip { entries = [] } catch { throw ModError.zipSlip }
        let root = unzipDestination.standardizedFileURL.path + "/"
        for e in entries {
            let target = unzipDestination.appendingPathComponent(e.name)
            guard target.standardizedFileURL.path.hasPrefix(root) else { try? fm.removeItem(at: unzipDestination); throw ModError.zipSlip }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try e.data.write(to: target)
        }
        if fm.fileExists(atPath: unzipDestination.path) && list(unzipDestination).isEmpty { try? fm.removeItem(at: unzipDestination); throw ModError.failed }
        // resolveZipStructure (GithubAPI.kt:531-539)
        let innerFolder: URL, modName: String
        if isValidModFolder(unzipDestination) { innerFolder = unzipDestination; modName = modNameFromFileName }
        else {
            let subdirs = list(unzipDestination).filter(isDir)
            guard subdirs.count == 1, isValidModFolder(subdirs[0]) else { try? fm.removeItem(at: unzipDestination); throw ModError.download("Invalid Mod archive structure") }
            innerFolder = subdirs[0]; modName = choosePrettierName(subdirs[0].lastPathComponent, modNameFromFileName)
        }
        let finalDestinationName = repoNameToFolderName(modName.replacingOccurrences(of: "-\(defaultBranch)", with: ""))
        let finalDestination = modsFolder.appendingPathComponent(finalDestinationName)
        var tempBackup: URL? = nil
        if fm.fileExists(atPath: finalDestination.path) {
            let b = modsFolder.appendingPathComponent("\(finalDestinationName).updating")
            try? fm.removeItem(at: b)
            try fm.moveItem(at: finalDestination, to: b); tempBackup = b
        }
        try fm.createDirectory(at: finalDestination, withIntermediateDirectories: true)
        for item in list(innerFolder).sorted(by: { ($0.pathExtension == "atlas" ? 1 : 0) < ($1.pathExtension == "atlas" ? 1 : 0) }) {
            try fm.moveItem(at: item, to: finalDestination.appendingPathComponent(item.lastPathComponent))
        }
        try? fm.removeItem(at: unzipDestination)
        if let b = tempBackup { try? fm.removeItem(at: b) }
        rewriteModOptions(repo, folder: finalDestination)
        return finalDestinationName
    }
    /// The mod manager's and the URL popup's download (ModManagementScreen.downloadMod's work part)
    static func install(_ repo: Repo, progress: (@MainActor (String) -> Void)? = nil) async throws -> String { try await downloadAndExtract(repo, progress: progress) }

    /// Unciv Github.getRepoSize (Github.kt:132-146): the repository's tree at the default branch (recursive), its blob
    /// sizes summed and rounded to kB; nil (Unciv's -1) for a failing status or a truncated tree.
    static func repoSize(_ repo: Repo) async -> Int? {
        guard let (data, http) = try? await apiRequest("/repos/\(repo.full_name)/git/trees/\(repo.default_branch)", query: [URLQueryItem(name: "recursive", value: "true")]),
              isSuccess(http), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if (root["truncated"] as? Bool) == true { return nil }
        let total = ((root["tree"] as? [[String: Any]]) ?? []).reduce(Int64(0)) { $0 + Int64(($1["size"] as? Int) ?? 0) }
        return Int((total + 512) / 1024)
    }

    /// Unciv ModInfoAndActionPane.updateSize: kilobytes below 2048, megabytes above, rounded the way Unciv rounds them.
    static func sizeText(_ kB: Int) -> String {
        kB <= 0 ? "" : kB < 2048 ? "Size: [\(kB)] kB" : "Size: [\((kB + 512) / 1024)] MB"
    }

    /// A copy an earlier Epochs installed stored the repository's updated_at as its `.lastUpdated`: while that still
    /// matches the listing nothing has been pushed since (a push moves updated_at too), so it is not out of date.
    private static func legacyUpToDate(_ repo: Repo) -> Bool {
        guard installedModOptions(repo.folderName)["lastUpdated"] == nil, let mine = legacyMarker(repo.folderName, ".lastUpdated") else { return false }
        return mine == repo.updated_at
    }
    /// Unciv ModManagementScreen.addModInfoFromRepoSearch: `it.lastUpdated != "" && it.lastUpdated != repo.pushed_at` -
    /// the installed copy is out of date when the repository has been pushed since.
    static func installedIsOutdated(_ repo: Repo) -> Bool {
        let mine = installedLastUpdated(repo.folderName)
        guard !mine.isEmpty, let theirs = repo.pushed_at else { return false }
        if legacyUpToDate(repo) { return false }
        return mine != theirs
    }

    static func remove(_ name: String) { try? FileManager.default.removeItem(at: Ruleset.modsDirectory.appendingPathComponent(name)) }

    // MARK: Unciv Github.trySaveAvatarAsPreview / getPreviewImageOrNull (Github.kt:120-155, 246-288)

    /// Unciv Github.tryGetMissingAvatar: the owner's avatar_url, else `https://github.com/<login>.png` (a redirecting
    /// endpoint), nothing without a login. A DEBUG build pointed at the local mock (MODAPI_BASE) asks the mock instead.
    static func avatarURL(_ repo: Repo) -> String? {
        if let a = repo.owner?.avatar_url, !a.isEmpty { return a }
        guard let login = repo.owner?.login, !login.isEmpty else { return nil }
        #if DEBUG
        if apiBase != "https://api.github.com" { return apiBase + "/\(login).png" }
        #endif
        return "https://github.com/\(login).png"
    }
    /// Unciv UncivKtor.getOrNull: the response of a successful request, nil for a failing status or any error
    static func getOrNull(_ url: String) async -> (Data, HTTPURLResponse)? {
        guard let u = URL(string: url), let (data, resp) = try? await URLSession.shared.data(from: u),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return (data, http)
    }
    /// Unciv Github.trySaveAvatarAsPreview: in the background, the avatar written as preview.png or preview.jpg as its
    /// Content-Type says (image/png, image/jpeg); any other type or a failure writes nothing
    static func trySaveAvatarAsPreview(_ folder: URL, _ repo: Repo) {
        guard let avatar = avatarURL(repo) else { return }
        Task.detached {
            guard let (data, http) = await getOrNull(avatar), let type = http.value(forHTTPHeaderField: "Content-Type") else { return }
            let ext: String
            switch type { case "image/png": ext = "png"; case "image/jpeg": ext = "jpg"; default: return }
            try? data.write(to: folder.appendingPathComponent("preview.\(ext)"))
        }
    }
    /// Unciv Github.getPreviewImageOrNull: preview.jpg, preview.png at the root of the repository's default branch
    /// (GithubAPI.fetchPreviewImageOrNull: the mod's url with the host raw.githubusercontent.com) and the owner's avatar,
    /// asked at once; the first of them, in that order, that came back. A DEBUG build pointed at the local mock keeps
    /// the mock's host.
    static func previewImageData(repoUrl: String, defaultBranch: String, avatarUrl: String?) async -> Data? {
        func rawURL(_ ext: String) -> String {
            var c = URLComponents(string: "\(repoUrl)/\(defaultBranch)/preview.\(ext)")
            #if DEBUG
            if apiBase != "https://api.github.com" { return c?.string ?? "" }
            #endif
            c?.host = "raw.githubusercontent.com"
            return c?.string ?? ""
        }
        async let jpg = getOrNull(rawURL("jpg"))
        async let png = getOrNull(rawURL("png"))
        async let avatar: (Data, HTTPURLResponse)? = { if let a = avatarUrl { return await getOrNull(a) }; return nil }()
        let all = await [jpg, png, avatar]
        return all.compactMap { $0?.0 }.first
    }

    // MARK: Unciv UncivFiles mod caching (UncivFiles.kt:357-390)

    /// Unciv ModUIData as ModListCache.json keeps it for the online list: the repository and its hasUpdate
    struct CachedMod: Codable { var repo: Repo; var hasUpdate: Bool }
    private static var localDirectory: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    /// Unciv UncivFiles.saveModCache: "Not a huge deal if this fails"
    static func saveModCache(_ mods: [CachedMod]) {
        if let data = try? JSONEncoder().encode(mods) { try? data.write(to: localDirectory.appendingPathComponent("ModListCache.json")) }
    }
    /// Unciv UncivFiles.loadModCache: empty without the file or when it does not read
    static func loadModCache() -> [CachedMod] {
        guard let data = try? Data(contentsOf: localDirectory.appendingPathComponent("ModListCache.json")) else { return [] }
        return (try? JSONDecoder().decode([CachedMod].self, from: data)) ?? []
    }
    /// Unciv UncivFiles.loadExcludedModAuthors: the lines of ExcludedModAuthors.txt beside the settings, if the player
    /// put one there (the online list leaves those authors' mods out)
    static func loadExcludedModAuthors() -> [String] {
        guard let text = try? String(contentsOf: localDirectory.appendingPathComponent("ExcludedModAuthors.txt"), encoding: .utf8) else { return [] }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }   // BufferedReader.readLines: no empty line after the last newline
        return lines
    }

    // MARK: Unciv LoadOrSaveScreen.Helpers.loadMissingMods (LoadOrSaveScreen.kt:218-247)

    /// Unciv Github.folderNameToRepoName: the inverse of repoNameToFolderName - blanks back to '-', an outer '=' to '-'
    static func folderNameToRepoName(_ name: String) -> String {
        var result = name.replacingOccurrences(of: " ", with: "-")
        if result.hasSuffix("=") { result = String(result.reversed().drop { $0 == "=" }.reversed()) + "-" }
        if result.hasPrefix("=") { result = "-" + result.drop { $0 == "=" } }
        return result
    }
    /// Unciv UncivShowableException as loadMissingMods throws it: its message is translated when shown
    struct ShowableError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    /// Unciv loadMissingMods: each missing name as a repository name (folderNameToRepoName, lower case) is looked up in the
    /// mod list cache by its name, else in GitHub's search (page 1, ten per page, the name as the search text) - a failing
    /// search is "Could not download mod list.", no result of exactly that name (ignoring case) "Could not find a mod named
    /// \"[name]\"." - and downloaded (downloadAndExtract; Unciv's null for a failing archive is "Unexpected 404 error").
    /// onModDownloaded names each mod as it is in. The failures are gathered and thrown together, one per line, after all
    /// were tried; otherwise onCompleted runs.
    static func loadMissingMods(_ missingMods: [String], onModDownloaded: @MainActor (String) -> Void, onCompleted: @MainActor () -> Void) async throws {
        // "Load mod cache to check for repo information before querying GitHub" (associateBy: the last of a name wins)
        var cachedReposByName: [String: Repo] = [:]
        for m in loadModCache() { cachedReposByName[m.repo.name] = m.repo }
        func getRepo(_ repoName: String) async throws -> Repo {
            if let cached = cachedReposByName[repoName] { return cached }
            // a failing status is ModError.modList, "Could not download mod list."; a network failure is its own message
            let reposFromGithub = try await fetchPage(1, amountPerPage: 10, search: repoName)
            guard let repo = reposFromGithub.items.first(where: { $0.name.lowercased() == repoName }) else {
                throw ShowableError(message: L("Could not find a mod named \"[\(repoName)]\"."))
            }
            return repo
        }
        var exceptions: [String] = []
        for rawModName in missingMods {
            do {
                let repoName = folderNameToRepoName(rawModName).lowercased()
                let repo = try await getRepo(repoName)
                do { _ = try await downloadAndExtract(repo) }
                catch ModError.failed { throw ShowableError(message: "Unexpected 404 error") }
                await onModDownloaded(repo.name)
            } catch {
                // `if (e.message != null) exceptions.add(e.message!!)`
                if let m = (error as? LocalizedError)?.errorDescription ?? Optional(error.localizedDescription), !m.isEmpty { exceptions.append(m) }
            }
        }
        if !exceptions.isEmpty { throw ShowableError(message: exceptions.joined(separator: "\n")) }
        await onCompleted()
    }
}

extension Ruleset {
    /// Unciv RulesetCache.loadRulesets after mods came or went: what is read of the installed mods is read again
    static func reloadRulesets() {
        clearModOptionsCache()
        clearBaseRulesetModCache()
    }
}
