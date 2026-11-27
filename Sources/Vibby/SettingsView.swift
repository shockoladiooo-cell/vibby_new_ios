import SwiftUI
import PhotosUI
import UserNotifications

/// Настройки в стиле Telegram: шапка профиля и сгруппированные строки с цветными иконками.
struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    var embedded = false
    @State private var confirmOut = false

    private var uid: String { Api.shared.uid }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    group {
                        row("person.crop.circle.fill", .blue, "Мой профиль") { EditProfileView() }
                    }
                    group {
                        row("bell.badge.fill", .red, "Уведомления") { NotifySettingsView() }
                        sep
                        row("safari.fill", .orange, "Push на iPhone (веб-версия)") { PwaGuideView() }
                        sep
                        row("phone.fill", .green, "Мелодия звонка") { RingtoneView() }
                        sep
                        row("lock.fill", .gray, "Конфиденциальность") { PrivacyView() }
                        sep
                        row("paintbrush.fill", .purple, "Оформление") { AppearanceView() }
                        sep
                        row("laptopcomputer.and.iphone", .orange, "Устройства") { DevicesView() }
                    }
                    group {
                        row("key.fill", .green, "Шифрование") { EncryptionView() }
                        sep
                        row("externaldrive.fill", .teal, "Данные и память") { StorageView() }
                        sep
                        row("checkmark.seal.fill", Color.vViolet, store.me.b("verified") ? "Аккаунт верифицирован" : "Верификация") { VerifyRequestView() }
                    }
                    group {
                        Button { confirmOut = true } label: {
                            HStack { Text("Выйти из аккаунта").foregroundStyle(.red); Spacer() }
                                .padding(.horizontal, 16).padding(.vertical, 13).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Text("Vibby для iOS").font(.caption).foregroundStyle(.tertiary).padding(.bottom, 20)
                }
                .padding(.top, 8)
            }
            .background(Aurora(animated: false))
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if !embedded { Button("Готово") { dismiss() } }
                }
            }
            .confirmationDialog("Выйти из аккаунта?", isPresented: $confirmOut, titleVisibility: .visible) {
                Button("Выйти", role: .destructive) {
                    dismiss()
                    Task { await session.signOut() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var header: some View {
        VStack(spacing: 6) {
            AvatarView(id: uid, name: store.me.s("name"), size: 108)
                .shadow(color: Color.vViolet.opacity(0.25), radius: 16, x: 0, y: 6)
                .padding(.bottom, 4)
            HStack(spacing: 6) {
                Text(store.me.s("name")).font(.system(size: 26, weight: .bold))
                if store.me.b("verified") { Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).foregroundStyle(Color.vViolet) }
            }
            Text([store.me.s("login").isEmpty ? "" : "@\(store.me.s("login"))", Api.shared.mail].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 15)).foregroundStyle(.secondary)
            if !store.role.isEmpty {
                Text(store.role.uppercased()).font(.caption2.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(LinearGradient.vibe, in: Capsule()).foregroundStyle(.white)
            }
        }
    }

    private var sep: some View { Rectangle().fill(Color.vSeparator).frame(height: 0.5).padding(.leading, 60) }

    private func group<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }
            .background(Color.flatSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
    }

    private func row<D: View>(_ icon: String, _ color: Color, _ title: String, @ViewBuilder dest: @escaping () -> D) -> some View {
        NavigationLink(destination: dest()) {
            HStack(spacing: 15) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(LinearGradient(colors: [color.opacity(0.85), color], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title).font(.system(size: 17)).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(.tertiaryLabel))
            }
            .padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
        }.buttonStyle(PressRowStyle())
    }
}

// MARK: - Подэкраны (общий стиль формы)

private struct FormScreen<C: View>: View {
    let title: String
    let content: C
    init(title: String, @ViewBuilder content: () -> C) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        Form { content }
            .clearListBackground()
            .background(Aurora(animated: false))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private let rowBg = Color.flatSurface

struct EditProfileView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var bio = ""
    @State private var msg = ""
    @State private var busy = false
    private var uid: String { Api.shared.uid }

    var body: some View {
        FormScreen(title: "Мой профиль") {
            Section {
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        AvatarView(id: uid, name: name, size: 96)
                        PhotoPickerButton(limit: 1, onPicked: { datas in
                            if let d = datas.first { Task { await setPhoto(d) } }
                        }) {
                            Text("Изменить фото").font(.subheadline.weight(.medium))
                        }
                        if store.me.i("avv") > 0 {
                            Button("Удалить фото", role: .destructive) { Task { await removePhoto() } }.font(.footnote)
                        }
                    }
                    Spacer()
                }
            }.listRowBackground(Color.clear)
            Section("Имя") { TextField("Имя", text: $name) }.listRowBackground(rowBg)
            Section("О себе") { TextEditor(text: $bio).frame(minHeight: 70, maxHeight: 130) }.listRowBackground(rowBg)
            Section("Логин") { Text("@\(store.me.s("login"))").foregroundStyle(.secondary) }.listRowBackground(rowBg)
            if !msg.isEmpty { Text(msg).font(.footnote) }
            Button { Task { await save() } } label: {
                HStack { if busy { ProgressView() }; Text("Сохранить").bold() }.frame(maxWidth: .infinity)
            }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty).listRowBackground(rowBg)
        }
        .onAppear { name = store.me.s("name"); bio = store.me.s("bio") }
    }

    private func save() async {
        busy = true; defer { busy = false }
        let n = name.trimmingCharacters(in: .whitespaces), b = bio.trimmingCharacters(in: .whitespaces)
        do {
            try await Api.shared.patch("users/\(uid)", ["name": n, "bio": b])
            store.me["name"] = n; store.me["bio"] = b
            store.users[uid] = store.me
            msg = "Сохранено"
        } catch { msg = error.localizedDescription }
    }

    private func setPhoto(_ raw: Data) async {
        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { shrinkJPEG(raw, maxSide: 512, q: 0.8) }).value
        else { msg = "Не удалось открыть фото"; return }
        let v = nowMs()
        do {
            try await Api.shared.put("avatars/\(uid)", jpeg.base64EncodedString())
            try await Api.shared.patch("users/\(uid)", ["avv": v])
            store.me["avv"] = v; store.users[uid] = store.me
        } catch { msg = error.localizedDescription }
    }

    private func removePhoto() async {
        do {
            try await Api.shared.put("avatars/\(uid)", nil)
            try await Api.shared.patch("users/\(uid)", ["avv": NSNull()])
            store.me["avv"] = nil; store.users[uid] = store.me
        } catch { msg = error.localizedDescription }
    }
}

struct PrivacyView: View {
    @EnvironmentObject var store: Store
    private var uid: String { Api.shared.uid }
    private var priv: J { store.me.d("privacy") }

    private func val(_ f: String) -> Int {
        if let n = priv[f] as? NSNumber, !(priv[f] is Bool) { return n.intValue }
        if let s = priv[f] as? String { return s == "contacts" ? 1 : (s == "nobody" ? 2 : 0) }
        return 0
    }

    private func save(_ f: String, _ v: Any) {
        var p = priv
        p[f] = v
        store.me["privacy"] = p
        store.users[uid] = store.me
        Task { try? await Api.shared.patch("users/\(uid)/privacy", [f: v]) }
    }

    private func pick(_ title: String, _ f: String, _ desc: String) -> some View {
        Picker(selection: Binding(get: { val(f) }, set: { save(f, $0) })) {
            Text("Все").tag(0); Text("Контакты").tag(1); Text("Никто").tag(2)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title); Text(desc).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        FormScreen(title: "Конфиденциальность") {
            Section("Кто может видеть мой профиль") {
                pick("Аватарка", "avatar", "Кто видит ваше фото профиля")
                pick("О себе", "bio", "Кто видит текст «О себе»")
            }.listRowBackground(rowBg)
            Section {
                pick("Добавлять меня в группы", "groups", "Кто может добавлять вас в группы и каналы")
            }.listRowBackground(rowBg)
            Section {
                Toggle(isOn: Binding(get: { (priv["lastSeen"] as? Bool) ?? true }, set: { save("lastSeen", $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Показывать время последнего захода")
                        Text("Если выключить, контакты увидят только «не в сети»").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.listRowBackground(rowBg)
        }
    }
}

struct AppearanceView: View {
    @AppStorage("accent") private var accent = 0
    @AppStorage("scheme") private var scheme = 0
    var body: some View {
        FormScreen(title: "Оформление") {
            Section("Тема") {
                Picker("Тема", selection: $scheme) {
                    Text("Авто").tag(0); Text("Светлая").tag(1); Text("Тёмная").tag(2)
                }.pickerStyle(.segmented)
            }.listRowBackground(rowBg)
            Section("Акцентный цвет") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
                    ForEach(0..<Theme.accents.count, id: \.self) { i in
                        VStack(spacing: 6) {
                            Circle().fill(LinearGradient(colors: [Theme.accents[i].a, Theme.accents[i].b], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 46, height: 46)
                                .overlay(Circle().strokeBorder(.white, lineWidth: accent == i ? 3 : 0))
                                .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                            Text(Theme.accents[i].name).font(.caption)
                        }.onTapGesture { accent = i }
                    }
                }.padding(.vertical, 6)
            }.listRowBackground(rowBg)
        }
    }
}

struct DevicesView: View {
    @State private var items: [(String, J)] = []
    @State private var loading = true
    private var uid: String { Api.shared.uid }

    var body: some View {
        FormScreen(title: "Устройства") {
            Section {
                if loading { ProgressView() }
                ForEach(items, id: \.0) { (did, d) in
                    HStack(spacing: 12) {
                        Image(systemName: d.s("name").lowercased().contains("ios") ? "iphone" : (d.s("name").lowercased().contains("windows") || d.s("name").lowercased().contains("pc") ? "desktopcomputer" : "smartphone"))
                            .font(.title3).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.s("name").isEmpty ? "Устройство" : d.s("name")).font(.body.weight(.medium))
                            Text(did == Api.shared.did ? "это устройство" : prettySeen(d.i("last"))).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if did != Api.shared.did {
                            Button(role: .destructive) { Task { await remove(did) } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.red)
                        }
                    }
                }
            } footer: { Text("Нажмите ✕, чтобы завершить сеанс на другом устройстве.") }
            .listRowBackground(rowBg)
        }
        .task { await load() }
    }

    private func load() async {
        defer { loading = false }
        guard let r = (try? await Api.shared.get("devices/\(uid)")) as? J else { return }
        items = r.compactMap { (k, v) in (v as? J).map { (k, $0) } }.sorted { $0.1.i("last") > $1.1.i("last") }
    }

    private func remove(_ did: String) async {
        _ = try? await Api.shared.del("devices/\(uid)/\(did)")
        items.removeAll { $0.0 == did }
    }
}

// EncryptionView — в KeySyncView.swift

struct StorageView: View {
    @EnvironmentObject var store: Store
    @State private var manual = UserDefaults.standard.string(forKey: "files_manual") ?? ""
    @State private var info = ""
    @State private var cleared = false
    var body: some View {
        FormScreen(title: "Данные и память") {
            Section("Файловый сервер") {
                TextField("Адрес вручную (необязательно)", text: $manual)
                    .textInputAutocapitalization(.never).disableAutocorrection(true).keyboardType(.URL)
                Button("Применить и проверить") { Task { await check() } }
                if !info.isEmpty { Text(info).font(.footnote).foregroundStyle(.secondary) }
                InfoRow("Сейчас", value: Api.shared.fileBase.isEmpty ? "не задан" : Api.shared.fileBase)
            }.listRowBackground(rowBg)
            Section("Кэш") {
                Button(cleared ? "Кэш очищен ✓" : "Очистить кэш картинок") {
                    let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("vibby-img")
                    try? FileManager.default.removeItem(at: d)
                    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                    ImageLoader.shared.mem.removeAllObjects()
                    cleared = true
                }
            }.listRowBackground(rowBg)
        }
    }

    private func check() async {
        let d = UserDefaults.standard
        let n = Api.normBase(manual)
        if n.isEmpty { d.removeObject(forKey: "files_manual") } else { d.set(n, forKey: "files_manual") }
        let base = await Api.shared.loadFiles(force: true)
        guard !base.isEmpty, let url = URL(string: base + "/health") else { info = "Адрес не найден (config/files в Firebase пуст)"; return }
        var rq = URLRequest(url: url)
        rq.timeoutInterval = 12
        if let (_, r) = try? await URLSession.shared.data(for: rq), (r as? HTTPURLResponse)?.statusCode == 200 { info = "Сервер доступен ✓" }
        else { info = "Сервер не отвечает" }
        store.filesTick += 1
    }
}

struct NotifySettingsView: View {
    @ObservedObject var n = Notifier.shared
    @State private var result = ""
    @State private var busy = false

    private var statusText: String {
        switch n.status {
        case .authorized: return "разрешены"
        case .denied: return "запрещены (включите в Настройках iPhone)"
        case .provisional, .ephemeral: return "временные"
        default: return "ещё не запрашивались"
        }
    }

    var body: some View {
        FormScreen(title: "Уведомления") {
            Section {
                NavigationLink(destination: PwaGuideView()) {
                    SwiftUI.Label("Как включить уведомления на iPhone", systemImage: "bell.badge.fill")
                }
            } footer: {
                Text("Push при закрытом приложении приходит через веб-версию: \(PwaLink.url)")
            }.listRowBackground(rowBg)
            Section {
                InfoRow("Разрешение", value: statusText)
                if n.status != .authorized {
                    Button("Разрешить уведомления") { Task { await n.request() } }
                }
                Button("Показать тестовое уведомление") { n.testLocal() }
            }.listRowBackground(rowBg)
            Section {
                InfoRow("APNs-токен", value: n.apnsToken.isEmpty ? "нет" : String(n.apnsToken.prefix(12)) + "…")
                if !n.apnsError.isEmpty { Text(n.apnsError).font(.footnote).foregroundStyle(.red) }
                Button {
                    Task { await selfTest() }
                } label: { HStack { if busy { ProgressView() }; Text("Проверить push через сервер") } }.disabled(busy)
                if !result.isEmpty { Text(result).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("Push") } footer: {
                Text("Настоящий push (когда приложение закрыто) работает, только если приложение подписано платным аккаунтом Apple Developer с правом Push Notifications, а на сервере настроен ключ APNs. Без этого уведомления приходят, пока приложение открыто или недавно свёрнуто, а также изредка при фоновом обновлении.")
            }.listRowBackground(rowBg)
        }
    }

    private func selfTest() async {
        busy = true; defer { busy = false }
        let api = Api.shared
        let base = await api.loadFiles()
        guard !base.isEmpty, let url = URL(string: base + "/push"), let t = try? await api.tok() else { result = "Файловый сервер недоступен"; return }
        // Нужен любой свой чат: сервер проверяет участие.
        guard let chat = Store.shared.chats.keys.first else { result = "Нет чатов для проверки"; return }
        var rq = URLRequest(url: url)
        rq.httpMethod = "POST"
        rq.timeoutInterval = 15
        rq.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rq.httpBody = try? JSONSerialization.data(withJSONObject: ["chat": chat, "uids": [api.uid], "title": "Vibby", "body": "Проверка push", "force": true] as J)
        guard let (d, r) = try? await URLSession.shared.data(for: rq) else { result = "Сервер не отвечает"; return }
        let j = ((try? JSONSerialization.jsonObject(with: d)) as? J) ?? [:]
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 { result = "Ошибка \(code): \(j.s("error"))"; return }
        var out = "устройств: \(j.i("devices")), отправлено: \(j.i("sent")), ошибок: \(j.i("failed"))"
        if let errs = j["errors"] as? [String], !errs.isEmpty { out += "\n" + errs.joined(separator: "\n") }
        result = out
    }
}
