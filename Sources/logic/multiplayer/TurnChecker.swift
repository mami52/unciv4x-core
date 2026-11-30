// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import UserNotifications
import BackgroundTasks

/// Unciv's out-of-game turn notifier (android/.../MultiplayerTurnCheckWorker.kt, started from AndroidLauncher.onPause and
/// cancelled in onResume) on iOS. Unciv's worker is a WorkManager OneTimeWorkRequest that re-enqueues itself after
/// turnCheckerDelay; iOS has no such worker - the nearest is a BGAppRefreshTask, whose `earliestBeginDate` is only a lower
/// bound: the system runs it when it chooses (in practice minutes to hours apart, never while the app is force-quit).
/// The rules are Unciv's: which games are checked, the first check a minute after leaving, the next after the configured
/// delay, a retry a minute after a failure and the stop after the fourth, no further checks once one game is ours, and
/// the texts of Unciv's notifications (android/res/values/strings.xml Notify_*). Unciv's persistent "Last online turn
/// check" notification has no iOS counterpart (a notification cannot stay or be updated in place) and is left out.
enum TurnChecker {
    /// Info.plist BGTaskSchedulerPermittedIdentifiers (project.yml)
    static let taskId = "com.epochs.multiplayer.turnchecker"
    /// Unciv NOTIFICATION_ID_INFO: the "your turn" and the error notification share it
    static let notificationId = "epochs.turnchecker.info"

    /// Unciv GameSettingsMultiplayer.turnCheckerEnabled (default true) - Options ▸ Multiplayer
    /// "Enable out-of-game turn notifications"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "epochs.turnCheckerEnabled") as? Bool ?? true }
        set { SettingsStore.set(newValue, forKey: "epochs.turnCheckerEnabled") }
    }
    /// Unciv GameSettingsMultiplayer.turnCheckerDelay: `Duration.ofMinutes(5)`, offered as SECONDS 30 + MINUTES 1, 2, 5, 15
    /// ("Out-of-game, update status of all games every:")
    static var delaySeconds: Int {
        get { UserDefaults.standard.object(forKey: "epochs.turnCheckerDelay") as? Int ?? 300 }
        set { SettingsStore.set(newValue, forKey: "epochs.turnCheckerDelay") }
    }

    /// Unciv `game.gameInfo` at onPause: the game the world screen holds (it stays so from the main menu). Held weakly;
    /// once the controller is gone its last game id and whether it was our turn stand in.
    @MainActor private static weak var controller: GameController?
    @MainActor private static var lastGame: (gameId: String?, ourTurn: Bool)? = nil
    @MainActor static func noteGameLoaded(_ c: GameController) { controller = c; lastGame = (c.state.settings.gameId, ourTurn(c.state)) }
    /// Unciv `currentGameInfo.getCurrentPlayerCivilization().playerId == settings.getUserId()` - false for a game on this
    /// device alone, whose civilizations carry no player id
    @MainActor private static func ourTurn(_ s: GameState) -> Bool { s.settings.isOnline && s.currentHuman.playerUserId == Multiplayer.userId }

    // MARK: the worker's input data (Unciv workDataOf: GAME_ID, GAME_NAME, FAIL_COUNT), kept between runs
    private static var inputGameIds: [String] {
        get { UserDefaults.standard.stringArray(forKey: "epochs.turnChecker.ids") ?? [] }
        set { SettingsStore.set(newValue, forKey: "epochs.turnChecker.ids") }
    }
    private static var failCount: Int {
        get { UserDefaults.standard.integer(forKey: "epochs.turnChecker.fails") }
        set { SettingsStore.set(newValue, forKey: "epochs.turnChecker.fails") }
    }
    /// Unciv MultiplayerTurnCheckWorker.notFoundRemotely: games whose preview the server no longer has are not asked again
    private static var notFoundRemotely: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "epochs.turnChecker.notFound") ?? []) }
        set { SettingsStore.set(Array(newValue), forKey: "epochs.turnChecker.notFound") }
    }

    /// At launch, before it ends (BGTaskScheduler requires it)
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            let work = Task { await doWork(task) }
            task.expirationHandler = { work.cancel() }
        }
    }

    /// Unciv AndroidLauncher.onPause → startTurnChecker: only with a game loaded, the checker enabled and some online
    /// game listed; games not updated for a week are left out ("considered stale"). When the game in hand waits for us
    /// the player is reminded at once and nothing is scheduled; otherwise the first check comes after a minute
    /// ("ignoring delay config. Better user experience this way").
    @MainActor static func start() {
        guard CommandLine.arguments.count == 1, enabled else { return }
        let game: (gameId: String?, ourTurn: Bool)?
        if let c = controller { game = (c.state.settings.gameId, ourTurn(c.state)) } else { game = lastGame }
        guard let game else { return }
        // `gameFiles.filter { it.lastModified() > now - oneWeekWorthOfMilliseconds }` - the preview file's time alone
        let week: TimeInterval = 7 * 24 * 3600
        let ids = Multiplayer.knownGames.filter { id in
            guard let last = Multiplayer.previewFile(id)?.modified else { return true }
            return Date().timeIntervalSince(last) < week
        }
        guard !ids.isEmpty else { return }   // "no games to update"
        if game.ourTurn {
            // "May be useful to remind a player that he forgot to complete his turn."
            if let id = game.gameId, ids.contains(id) { notifyUserAboutTurn(gameName: Multiplayer.name(of: id), gameId: id) }
        } else {
            inputGameIds = ids
            failCount = 0
            enqueue(after: 60)
        }
    }

    /// Unciv AndroidLauncher.onResume: `cancelAllWorkByTag(WORK_TAG)` and both notifications cancelled
    static func stop() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskId)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [notificationId])
        center.removeDeliveredNotifications(withIdentifiers: [notificationId])
    }

    /// Unciv MultiplayerTurnCheckWorker.enqueue: `setInitialDelay(delay)`
    private static func enqueue(after seconds: Int) {
        let request = BGAppRefreshTaskRequest(identifier: taskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(seconds))
        try? BGTaskScheduler.shared.submit(request)   // (refused in the simulator and with Background App Refresh off)
    }

    /// Unciv MultiplayerTurnCheckWorker.doWork: every listed game's preview is downloaded and kept (so the multiplayer
    /// screen shows it); the first game where it is our turn is the one notified, and then no further check is
    /// scheduled. With none, the next check comes after the configured delay and the fail count starts over. A preview
    /// the server does not have is not asked for again; any other failure retries after a minute, and after the
    /// fourth in a row the checker stops with Unciv's error notification.
    private static func doWork(_ task: BGAppRefreshTask) async {
        var found: String? = nil
        do {
            for id in inputGameIds where !id.isEmpty && !notFoundRemotely.contains(id) {
                try Task.checkCancellation()
                do {
                    let preview = try await Multiplayer.downloadPreview(id, server: await MainActor.run { MultiplayerStatus.shared.previews[id]?.multiplayerServerUrl })
                    await MainActor.run { MultiplayerStatus.shared.previews[id] = preview; Multiplayer.savePreviewFile(id, preview) }   // "Save game so MultiplayerScreen gets updated"
                    if Multiplayer.isMyTurn(preview) && found == nil { found = id }
                } catch Multiplayer.MPError.notFound {
                    notFoundRemotely.insert(id)
                }
            }
            if let found {
                notifyUserAboutTurn(gameName: Multiplayer.name(of: found), gameId: found)
            } else {
                failCount = 0
                enqueue(after: delaySeconds)
            }
            task.setTaskCompleted(success: true)
        } catch {
            if failCount > 3 {
                notify(title: "An error has occurred", body: "Multiplayer turn notifier service terminated.")
                task.setTaskCompleted(success: false)
                return
            }
            failCount += 1
            enqueue(after: 60)   // "If check fails, retry in one minute."
            task.setTaskCompleted(success: false)
        }
    }

    /// Unciv notifyUserAboutTurn: Notify_YourTurn_Short "Unciv - It's your turn!" and Notify_YourTurn_Long
    /// "Your friends are waiting for your turn in [gameName]." with the game's name. Unciv's content intent is
    /// ACTION_VIEW `https://unciv.app/<gameId>`, the game a tap opens (AndroidGame.setDeepLinkedGame →
    /// UncivGame.tryLoadDeepLinkedGame); here the game id rides in the notification's userInfo (`gameIdKey`), which
    /// AppDelegate's didReceive hands to DeepLinkedGame.
    static let gameIdKey = "gameId"
    static func notifyUserAboutTurn(gameName: String, gameId: String) {
        notify(title: "Unciv - It's your turn!", body: "Your friends are waiting for your turn in [gameName].".replacingOccurrences(of: "[gameName]", with: gameName),
               userInfo: [gameIdKey: gameId])
    }

    private static func notify(title: String, body: String, userInfo: [String: String] = [:]) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { s in
            guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title; content.body = body; content.sound = .default; content.userInfo = userInfo
            center.add(UNNotificationRequest(identifier: notificationId, content: content, trigger: nil))
        }
    }
}
