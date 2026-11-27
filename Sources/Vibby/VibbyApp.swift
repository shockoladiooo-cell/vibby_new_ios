import SwiftUI

@main
struct VibbyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = Session()
    @AppStorage("accent") private var accent = 0
    @AppStorage("scheme") private var scheme = 0
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Root()
                .id(accent)
                .environmentObject(session)
                .environmentObject(Store.shared)
                .tint(Theme.cur.a)
                .preferredColorScheme(scheme == 1 ? .light : (scheme == 2 ? .dark : nil))
                .task { await session.boot() }
                .onChange(of: phase) { p in
                    Store.shared.setForeground(p == .active)
                    if p == .background { Notifier.shared.appBackgrounded() }
                    if p == .active { Notifier.shared.appForegrounded(); CallManager.shared.resume() }
                }
        }
    }
}

private struct Root: View {
    @EnvironmentObject var session: Session

    var body: some View {
        switch session.step {
        case .done:
            MainTabs()
                .modifier(KeySyncPrompt())
        default:
            LoginView()
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject var store: Store
    @ObservedObject var svc = Service.shared
    @ObservedObject var call = CallManager.shared

    private var unread: Int {
        store.chats.keys.filter { store.isUnread($0) && !store.muted.contains($0) }.count
    }

    init() { AppChrome.configure() }

    var body: some View {
        TabView {
            ChatListView()
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right.fill") }
                .badge(unread)
            CallsView()
                .tabItem { Label("Звонки", systemImage: "phone.fill") }
            StickersView()
                .tabItem { Label("Стикеры", systemImage: "face.smiling.inverse") }
            ServiceView()
                .tabItem { Label("Сервис", systemImage: "bell.badge.fill") }
                .badge(svc.items.count)
            SettingsView(embedded: true)
                .tabItem { Label("Настройки", systemImage: "gearshape.fill") }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if call.busy && call.minimized { CallBanner() }
        }
        .fullScreenCover(isPresented: Binding(get: { call.showFull }, set: { if !$0 { call.minimized = true } })) {
            CallScreen()
        }
        .alert("Звонок", isPresented: Binding(get: { call.alert != nil }, set: { if !$0 { call.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(call.alert ?? "") }
        .task { Service.shared.start(); CallManager.shared.boot() }
        .onChange(of: store.role) { r in Service.shared.setRole(r) }
    }
}
