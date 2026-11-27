import SwiftUI
import PhotosUI

func prettySeen(_ t: Int) -> String {
    if t <= 0 { return "был(а) недавно" }
    let m = (nowMs() - t) / 60000
    if m < 1 { return "был(а) только что" }
    if m < 60 { return "был(а) \(m) мин назад" }
    if Calendar.current.isDateInToday(Date(timeIntervalSince1970: Double(t) / 1000)) { return "был(а) в \(hm(t))" }
    if m < 1440 { return "был(а) \(m / 60) ч назад" }
    if m < 2880 { return "был(а) вчера в \(hm(t))" }
    let f = DateFormatter()
    f.dateFormat = "dd.MM"
    return "был(а) \(f.string(from: Date(timeIntervalSince1970: Double(t) / 1000))) в \(hm(t))"
}

let kTtlOptions: [(Int, String)] = [
    (0, "Выключено"), (86400, "1 день"), (604800, "7 дней"),
    (1209600, "14 дней"), (2592000, "1 месяц"), (5184000, "2 месяца"),
]

func ttlLabel(_ v: Int) -> String { kTtlOptions.first { $0.0 == v }?.1 ?? "\(v) с" }

// MARK: - Общие элементы «как в Telegram»

struct ActionTile: View {
    let icon: String
    let title: String
    var tint: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) { tileLabel }.buttonStyle(.plain)
    }
    var tileLabel: some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint ?? Color.vViolet)
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(tint ?? Color.vViolet).lineLimit(1)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(Color.flatSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct TGCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.flatSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
    }
}

struct TGField: View {
    let label: String
    let value: String
    var tint: Color? = nil
    var divider = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 17)).foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            if divider { Divider().padding(.leading, 16).opacity(0.6) }
        }
    }
}

struct TGParamRow: View {
    let icon: String
    let title: String
    var value: String = ""
    var destructive = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).frame(width: 24)
                .foregroundStyle(destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 17)).foregroundStyle(destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                if !value.isEmpty { Text(value).font(.system(size: 13)).foregroundStyle(.secondary) }
            }
            Spacer()
            if !destructive { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
    }
}

struct TTLMenu<Label: View>: View {
    let chatId: String
    @EnvironmentObject var store: Store
    let label: Label
    init(chatId: String, @ViewBuilder label: () -> Label) {
        self.chatId = chatId
        self.label = label()
    }
    var body: some View {
        Menu {
            ForEach(kTtlOptions, id: \.0) { o in
                Button {
                    Task { await store.setTtl(chatId, o.0) }
                } label: {
                    if store.ttlOf(chatId) == o.0 { SwiftUI.Label(o.1, systemImage: "checkmark") } else { Text(o.1) }
                }
            }
        } label: { label }
    }
}

// MARK: - Профиль человека

struct UserProfileView: View {
    let uid: String
    var fromChat: String? = nil
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var openId: String?
    @State private var msg = ""
    @State private var confirmRemove = false
    @State private var confirmClear = false
    @State private var confirmLeave = false

    private var u: J { store.users[uid] ?? [:] }
    private var name: String {
        let n = u.s("name")
        if !n.isEmpty { return n }
        return store.contacts[uid]?.s("name") ?? "Пользователь"
    }
    private var isMe: Bool { uid == Api.shared.uid }
    private var staff: Bool { store.role == "adm" || store.role == "own" }
    private var dmId: String { isMe ? "\(uid)_\(uid)" : store.chatId(Api.shared.uid, uid) }
    private var hasChat: Bool { store.chats[dmId] != nil }

    private var status: String {
        if isMe { return "это вы" }
        if store.online(uid) { return "в сети" }
        if store.canSeePresence(uid), u.i("seen") > 0 { return prettySeen(u.i("seen")) }
        return "не в сети"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    AvatarView(id: uid, name: name, size: 112).padding(.top, 8)
                    HStack(spacing: 6) {
                        Text(name).font(.system(size: 26, weight: .bold))
                        if u.b("verified") { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.vViolet) }
                    }
                    Text(status).font(.system(size: 15))
                        .foregroundStyle(store.online(uid) ? AnyShapeStyle(Color.vViolet) : AnyShapeStyle(.secondary))
                }
                if !isMe { tiles }
                info
                if hasChat { params }
                if !msg.isEmpty { Text(msg).font(.footnote).foregroundStyle(.secondary) }
                if hasChat { MediaSection(chatId: dmId) }
                if hasChat && !isMe {
                    TGCard {
                        Button { confirmLeave = true } label: { TGParamRow(icon: "rectangle.portrait.and.arrow.right", title: "Убрать из списка", destructive: true) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .background(Aurora(animated: false))
        .navigationTitle("Профиль")
        .navigationBarTitleDisplayMode(.inline)
        .pushCompat(isActive: Binding(get: { openId != nil }, set: { if !$0 { openId = nil } })) { ChatView(id: openId ?? "") }
        .task {
            while !Task.isCancelled {
                if let r = (try? await Api.shared.get("users/\(uid)")) as? J { store.users[uid] = r }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
        .confirmationDialog("Убрать \(name) из контактов?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Убрать", role: .destructive) { store.removeContact(uid) }
        }
        .confirmationDialog("Очистить чат", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Только у себя") { store.clearLocal(dmId); msg = "Чат очищен у вас" }
            Button("У всех участников", role: .destructive) { Task { await store.clearAll(dmId); msg = "Чат очищен у всех" } }
        }
        .confirmationDialog("Убрать чат из списка?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Убрать", role: .destructive) { Task { await store.leave(dmId); dismiss() } }
        }
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            if fromChat != dmId {
                ActionTile(icon: "bubble.left.fill", title: "чат") { Task { openId = try? await store.openDm(uid) } }
            }
            if hasChat {
                ActionTile(icon: store.muted.contains(dmId) ? "bell.slash.fill" : "bell.fill",
                           title: store.muted.contains(dmId) ? "без звука" : "звук") { store.toggle("m", dmId) }
            }
            if store.incomingRequest(uid) {
                ActionTile(icon: "person.fill.badge.plus", title: "принять") { store.acceptContact(uid); msg = "Вы теперь в контактах" }
            } else if !store.isContact(uid) {
                ActionTile(icon: "person.badge.plus", title: "в контакты") { store.addContact(uid); msg = "Заявка отправлена" }
            } else {
                ActionTile(icon: "person.fill.checkmark", title: "контакт") { confirmRemove = true }
            }
            Menu {
                if !u.s("login").isEmpty {
                    Button { UIPasteboard.general.string = "@\(u.s("login"))" } label: { Label("Скопировать @логин", systemImage: "doc.on.doc") }
                }
                if store.incomingRequest(uid) {
                    Button(role: .destructive) { store.declineContact(uid) } label: { Label("Отклонить заявку", systemImage: "xmark") }
                }
                if staff {
                    Button {
                        Task {
                            try? await Api.shared.put("users/\(uid)/verified", u.b("verified") ? nil : true)
                            if let r = (try? await Api.shared.get("users/\(uid)")) as? J { store.users[uid] = r }
                        }
                    } label: { Label(u.b("verified") ? "Снять галочку" : "Выдать галочку", systemImage: "checkmark.seal") }
                }
            } label: {
                ActionTile(icon: "ellipsis", title: "ещё") {}.tileLabel
            }
        }
        .padding(.horizontal, 16)
    }

    private var info: some View {
        let showBio = !u.s("bio").isEmpty && store.canSee(uid, "bio")
        let hasLogin = !u.s("login").isEmpty
        return Group {
            if hasLogin || showBio {
                TGCard {
                    if hasLogin { TGField(label: "имя пользователя", value: "@\(u.s("login"))", tint: Color.vViolet, divider: showBio) }
                    if showBio { TGField(label: "о себе", value: u.s("bio"), divider: false) }
                }
            }
        }
    }

    private var params: some View {
        TGCard {
            TTLMenu(chatId: dmId) {
                TGParamRow(icon: "timer", title: "Автоудаление сообщений", value: ttlLabel(store.ttlOf(dmId)))
            }
            Divider().padding(.leading, 52).opacity(0.6)
            Button { confirmClear = true } label: {
                TGParamRow(icon: "paintbrush", title: "Очистить чат", value: "У себя или у всех участников")
            }.buttonStyle(.plain)
        }
    }
}

// MARK: - Группа / канал

struct GroupInfoView: View {
    let id: String
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var confirmLeave = false
    @State private var showEdit = false
    @State private var showAdd = false
    @State private var msg = ""

    private var c: J { store.chats[id] ?? [:] }
    private var isChannel: Bool { c.s("type") == "channel" }
    private var owner: Bool { c.s("owner") == Api.shared.uid }
    private var members: [String] {
        c.d("members").keys.sorted { (store.users[$0]?.s("name") ?? $0).lowercased() < (store.users[$1]?.s("name") ?? $1).lowercased() }
    }
    private var online: Int { members.filter { $0 != Api.shared.uid && store.online($0) }.count }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    AvatarView(id: id, name: c.s("title"), size: 112).padding(.top, 8)
                    HStack(spacing: 6) {
                        Text(c.s("title")).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
                        if c.b("verified") { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.vViolet) }
                    }
                    Text("\(members.count) \(isChannel ? "подписчиков" : "участников")" + (online > 0 ? ", \(online) в сети" : ""))
                        .font(.system(size: 15)).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    ActionTile(icon: store.muted.contains(id) ? "bell.slash.fill" : "bell.fill",
                               title: store.muted.contains(id) ? "без звука" : "звук") { store.toggle("m", id) }
                    if owner {
                        ActionTile(icon: "pencil", title: "изменить") { showEdit = true }
                        ActionTile(icon: "person.badge.plus", title: "добавить") { showAdd = true }
                    }
                    ActionTile(icon: "rectangle.portrait.and.arrow.right", title: "покинуть", tint: .red) { confirmLeave = true }
                }.padding(.horizontal, 16)

                if !c.s("username").isEmpty || !c.s("description").isEmpty {
                    TGCard {
                        if !c.s("username").isEmpty {
                            TGField(label: "имя пользователя", value: "@\(c.s("username"))", tint: Color.vViolet, divider: !c.s("description").isEmpty)
                        }
                        if !c.s("description").isEmpty { TGField(label: "описание", value: c.s("description"), divider: false) }
                    }
                }
                TGCard {
                    if owner {
                        TTLMenu(chatId: id) { TGParamRow(icon: "timer", title: "Автоудаление сообщений", value: ttlLabel(store.ttlOf(id))) }
                        Divider().padding(.leading, 52).opacity(0.6)
                    }
                    Button { confirmClear = true } label: {
                        TGParamRow(icon: "paintbrush", title: "Очистить чат", value: "У себя или у всех участников")
                    }.buttonStyle(.plain)
                }
                if !msg.isEmpty { Text(msg).font(.footnote).foregroundStyle(.secondary) }

                MediaSection(chatId: id)

                TGCard {
                    Text(isChannel ? "ПОДПИСЧИКИ" : "УЧАСТНИКИ").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                    ForEach(members, id: \.self) { m in
                        NavigationLink(destination: UserProfileView(uid: m)) { memberRow(m) }.buttonStyle(.plain)
                            .onAppear { store.ensureUser(m) }
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .background(Aurora(animated: false))
        .navigationTitle(isChannel ? "Канал" : "Группа")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showEdit) { EditGroupView(id: id) }
        .sheet(isPresented: $showAdd) { AddMembersView(id: id) }
        .confirmationDialog("Очистить чат", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Только у себя") { store.clearLocal(id); msg = "Чат очищен у вас" }
            if !isChannel || owner {
                Button("У всех участников", role: .destructive) { Task { await store.clearAll(id); msg = "Чат очищен у всех" } }
            }
        }
        .confirmationDialog("Покинуть и убрать из списка?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Покинуть", role: .destructive) { Task { await store.leave(id); dismiss() } }
        }
    }

    private func memberRow(_ m: String) -> some View {
        HStack(spacing: 12) {
            AvatarView(id: m, name: store.users[m]?.s("name") ?? "?", size: 42)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(m == Api.shared.uid ? "Вы" : (store.users[m]?.s("name").isEmpty == false ? store.users[m]!.s("name") : "Пользователь"))
                        .font(.system(size: 17, weight: .medium))
                    if store.users[m]?.b("verified") == true { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(Color.vViolet) }
                }
                Text(c.s("owner") == m ? "владелец" : (store.online(m) ? "в сети" : (store.canSeePresence(m) && (store.users[m]?.i("seen") ?? 0) > 0 ? prettySeen(store.users[m]!.i("seen")) : "не в сети")))
                    .font(.system(size: 13))
                    .foregroundStyle(c.s("owner") == m || store.online(m) ? AnyShapeStyle(Color.vViolet) : AnyShapeStyle(.secondary))
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 7).contentShape(Rectangle())
    }
}

/// Название, описание, юзернейм и фото группы/канала.
struct EditGroupView: View {
    let id: String
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var username = ""
    @State private var desc = ""
    @State private var err = ""
    @State private var busy = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack {
                        Spacer()
                        PhotoPickerButton(limit: 1, onPicked: { datas in
                            if let d = datas.first { Task { await setPhoto(d) } }
                        }) {
                            VStack(spacing: 6) {
                                AvatarView(id: id, name: title, size: 90)
                                Text("Изменить фото").font(.footnote)
                            }
                        }
                        Spacer()
                    }
                }
                Section {
                    TextField("Название", text: $title)
                    TextField("Юзернейм", text: $username).textInputAutocapitalization(.never).disableAutocorrection(true)
                    TextEditor(text: $desc).frame(minHeight: 70, maxHeight: 130)
                }
                if !err.isEmpty { Text(err).foregroundStyle(.red).font(.footnote) }
            }
            .navigationTitle("Изменить")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { Task { await save() } }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
            }
            .onAppear {
                let c = store.chats[id] ?? [:]
                title = c.s("title"); username = c.s("username"); desc = c.s("description")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func setPhoto(_ raw: Data) async {
        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { shrinkJPEG(raw, maxSide: 512, q: 0.8) }).value else { err = "Не удалось открыть фото"; return }
        let v = nowMs()
        do {
            try await Api.shared.put("avatars/\(id)", jpeg.base64EncodedString())
            try await Api.shared.patch("chats/\(id)", ["avv": v])
            store.chats[id]?["avv"] = v
            if let img = UIImage(data: jpeg) { _ = img }
        } catch { err = error.localizedDescription }
    }

    private func save() async {
        busy = true; defer { busy = false }
        let t = title.trimmingCharacters(in: .whitespaces)
        let un = username.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            var upd: [String: Any?] = ["chats/\(id)/title": t, "chats/\(id)/username": un, "chats/\(id)/description": desc]
            let type = store.chats[id]?.s("type") ?? "group"
            upd["publicChats/\(id)"] = un.isEmpty ? nil : (["title": t, "type": type, "username": un, "description": desc] as J)
            try await Api.shared.update(upd)
            store.chats[id]?["title"] = t
            store.chats[id]?["username"] = un
            store.chats[id]?["description"] = desc
            dismiss()
        } catch { err = error.localizedDescription }
    }
}

struct AddMembersView: View {
    let id: String
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var sel: Set<String> = []
    @State private var err = ""

    private var candidates: [String] {
        let cur = Set((store.chats[id] ?? [:]).d("members").keys)
        return store.contacts.keys.filter { !cur.contains($0) }.sorted()
    }

    var body: some View {
        NavigationView {
            List {
                if candidates.isEmpty { Text("Нет контактов, которых можно добавить").foregroundStyle(.secondary) }
                ForEach(candidates, id: \.self) { u in
                    Button {
                        if sel.contains(u) { sel.remove(u) } else { sel.insert(u) }
                    } label: {
                        HStack {
                            AvatarView(id: u, name: store.users[u]?.s("name") ?? "?", size: 36)
                            Text(store.users[u]?.s("name").isEmpty == false ? store.users[u]!.s("name") : (store.contacts[u]?.s("name") ?? u))
                            Spacer()
                            if sel.contains(u) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }.foregroundStyle(.primary).onAppear { store.ensureUser(u) }
                }
                if !err.isEmpty { Text(err).foregroundStyle(.red).font(.footnote) }
            }
            .navigationTitle("Добавить")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") { Task { await add() } }.disabled(sel.isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func add() async {
        var upd: [String: Any?] = [:]
        for u in sel { upd["chats/\(id)/members/\(u)"] = true; upd["userChats/\(u)/\(id)"] = true }
        do {
            try await Api.shared.update(upd)
            for u in sel { var m = store.chats[id]?.d("members") ?? [:]; m[u] = true; store.chats[id]?["members"] = m }
            dismiss()
        } catch { err = "Не удалось добавить: \(error.localizedDescription)" }
    }
}
