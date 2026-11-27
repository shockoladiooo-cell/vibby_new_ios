import SwiftUI
import UserNotifications
import BackgroundTasks

/// Уведомления iOS. Три уровня, от надёжного к «вдруг заработает»:
/// 1) локальные уведомления, пока приложение живо (и ~30 с после сворачивания);
/// 2) фоновое обновление BGAppRefresh (система запускает приложение редко и непредсказуемо);
/// 3) настоящий push через APNs — работает только если сборка подписана платным
///    аккаунтом с правом Push Notifications и на сервере настроен APNs-ключ.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    static let refreshId = "app.vibby.refresh"

    @Published var status: UNAuthorizationStatus = .notDetermined
    @Published var apnsToken = ""
    @Published var apnsError = ""
    @Published var pendingChat: String?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    func setup() {
        UNUserNotificationCenter.current().delegate = self
        refreshStatus()
    }

    func refreshStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            Task { @MainActor in
                self.status = s.authorizationStatus
                if s.authorizationStatus == .authorized { UIApplication.shared.registerForRemoteNotifications() }
            }
        }
    }

    @discardableResult
    func request() async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        refreshStatus()
        if ok { UIApplication.shared.registerForRemoteNotifications() }
        return ok
    }

    func saveToken() {
        let api = Api.shared
        guard !apnsToken.isEmpty, !api.uid.isEmpty else { return }
        let hex = apnsToken
        let topic = Bundle.main.bundleIdentifier ?? "app.vibby.vibby"
        Task { try? await api.patch("devices/\(api.uid)/\(api.did)", ["apns": hex, "apnsTopic": topic, "fts": SV]) }
    }

    func show(title: String, body: String, chat: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.threadIdentifier = chat
        c.userInfo = ["chat": chat]
        let r = UNNotificationRequest(identifier: "m_\(chat)_\(nowMs())", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(r)
    }

    func testLocal() {
        show(title: "Vibby", body: "Проверка уведомлений: всё работает", chat: "")
    }

    // MARK: делегат

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        let chat = (n.request.content.userInfo["chat"] as? String) ?? ""
        let open = await MainActor.run { Store.shared.openId }
        if !chat.isEmpty && chat == open { return [] }
        return [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let chat = (r.notification.request.content.userInfo["chat"] as? String) ?? ""
        if chat.isEmpty { return }
        await MainActor.run { Notifier.shared.pendingChat = chat }
    }

    // MARK: сворачивание: даём SSE ещё ~30 с жизни

    func appBackgrounded() {
        if bgTask != .invalid { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "vibby-live") { [weak self] in
            Task { @MainActor in self?.endBg() }
        }
        scheduleRefresh()
    }

    func appForegrounded() { endBg(); refreshStatus() }

    private func endBg() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }

    // MARK: фоновое обновление

    func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: Notifier.refreshId)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    /// Быстрый опрос: есть ли чаты с новым сообщением от других, о которых мы ещё не говорили.
    nonisolated static func poll() async {
        let api = await Api.shared
        guard await api.restore() else { return }
        let uid = await api.uid
        guard let uc = (try? await api.get("userChats/\(uid)")) as? J else { return }
        var seen = (UserDefaults.standard.dictionary(forKey: "notified") as? [String: Int]) ?? [:]
        let muted = Set(UserDefaults.standard.stringArray(forKey: "muted") ?? [])
        for id in uc.keys where !muted.contains(id) {
            guard let c = (try? await api.get("chats/\(id)")) as? J else { continue }
            let ts = c.i("ts")
            let prev = seen[id] ?? ts
            seen[id] = ts
            if ts > prev, c.s("lu") != uid {
                var body = "Новое сообщение"
                let last = c.s("last")
                if !E2ee.isEnvelope(last), !last.isEmpty { body = last }
                else if E2ee.isEnvelope(last), let p = await E2ee.shared.decryptPreview(chat: id, value: last) { body = await prevText(p) }
                let title = c.s("type") == "dm" ? (c.d("names").filter { $0.key != uid }.values.first as? String ?? "Vibby") : c.s("title")
                await MainActor.run { Notifier.shared.show(title: title.isEmpty ? "Vibby" : title, body: body, chat: id) }
            }
        }
        UserDefaults.standard.set(seen, forKey: "notified")
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Notifier.shared.setup()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Notifier.refreshId, using: nil) { task in
            let t = task as! BGAppRefreshTask
            let work = Task {
                await Notifier.poll()
                await MainActor.run { Notifier.shared.scheduleRefresh() }
                t.setTaskCompleted(success: true)
            }
            t.expirationHandler = { work.cancel() }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Notifier.shared.apnsToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        Notifier.shared.apnsError = ""
        Notifier.shared.saveToken()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Notifier.shared.apnsError = error.localizedDescription
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        completionHandler(.noData)
    }
}
