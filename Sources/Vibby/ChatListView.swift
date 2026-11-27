import SwiftUI

struct ChatListView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var pushedId = ""
    @State private var pushActive = false
    @State private var showNew = false
    @State private var folder = 0
    @State private var confirmDelete: String?

    private static let folders = ["Все", "Личные", "Группы", "Каналы", "Непрочитанные"]

    private func inFolder(_ id: String, _ c: J) -> Bool {
        let t = c.s("type")
        switch folder {
        case 1: return t == "dm"
        case 2: return t != "dm" && t != "channel"
        case 3: return t == "channel"
        case 4: return store.isUnread(id)
        default: return true
        }
    }

    private var ids: [String] {
        let all = store.sortedChatIds
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { id in
            guard let c = store.chats[id] else { return false }
            if !q.isEmpty { return store.title(c).lowercased().contains(q) }
            return inFolder(id, c)
        }
    }

    var body: some View {
        NavigationView {
            list
                .listStyle(.plain)
                .clearListBackground()
                .background(Color.vListBg.ignoresSafeArea())
                .searchable(text: $query, prompt: "Поиск")
                .navigationTitle("Чаты")
                .pushCompat(isActive: $pushActive) { ChatView(id: pushedId) }
                .toolbar { toolbarContent }
                .sheet(isPresented: $showNew) {
                    NewChatView { id in
                        showNew = false
                        // Даём листу закрыться, иначе push на iOS 15 может не сработать.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openChat(id) }
                    }
                }
                .confirmationDialog("Удалить чат?", isPresented: Binding(get: { confirmDelete != nil },
                                                                         set: { if !$0 { confirmDelete = nil } }),
                                    titleVisibility: .visible) {
                    Button("Удалить", role: .destructive) {
                        if let d = confirmDelete { Task { await store.leave(d) } }
                        confirmDelete = nil
                    }
                } message: {
                    Text("Чат будет убран из вашего списка.")
                }
                .refreshable { await store.reloadAll() }
        }
        .navigationViewStyle(.stack)
        .task { Stickers.shared.start() }
        .onReceive(Notifier.shared.$pendingChat) { c in
            guard let c, store.chats[c] != nil else { return }
            openChat(c)
            Notifier.shared.pendingChat = nil
        }
    }

    private func openChat(_ id: String) {
        pushedId = id
        pushActive = true
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Menu {
                Button {
                    for k in store.chats.keys { store.markRead(k) }
                    Haptic.success()
                } label: { Label("Прочитать все", systemImage: "checkmark.message") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17, weight: .regular))
            }
            .accessibilityLabel("Ещё")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button { showNew = true } label: {
                Image(systemName: "square.and.pencil").font(.system(size: 17, weight: .regular))
            }
            .accessibilityLabel("Новый чат")
        }
    }

    private var list: some View {
        List {
            if query.isEmpty && !store.chats.isEmpty {
                folderBar
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.vListBg)
            }
            if store.chats.isEmpty && !store.loaded {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .padding(.top, 40)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            if store.loaded && ids.isEmpty {
                emptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(ids, id: \.self) { id in
                if let c = store.chats[id] { chatRow(id, c) }
            }
        }
        .animation(DS.spring, value: folder)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "bubble.left.and.bubble.right.fill" : "magnifyingglass")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .background(LinearGradient.vibe, in: Circle())
            Text(query.isEmpty ? (store.chats.isEmpty ? "Чатов пока нет" : "Здесь пусто") : "Ничего не найдено")
                .font(.system(size: 20, weight: .semibold))
            if query.isEmpty && store.chats.isEmpty {
                Text("Нажмите ✎ вверху справа и начните диалог").font(.system(size: 15)).foregroundStyle(.secondary)
                Button { showNew = true } label: { Text("Новый чат") }
                    .buttonStyle(AccentButtonStyle())
                    .frame(width: 200)
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 70)
    }

    private var folderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<ChatListView.folders.count, id: \.self) { i in
                    Button {
                        Haptic.select()
                        withAnimation(DS.spring) { folder = i }
                    } label: {
                        Text(ChatListView.folders[i])
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(folder == i ? Color.white : Color.secondary)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(folder == i ? Color.vViolet : Color.vFill))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }

    private func chatRow(_ id: String, _ c: J) -> some View {
        let pinned = store.pinned.contains(id)
        let muted = store.muted.contains(id)
        let unread = store.isUnread(id)
        return Button { openChat(id) } label: { Row(id: id, chat: c) }
            .buttonStyle(PressRowStyle())
            .listRowInsets(EdgeInsets())
            .listRowBackground(pinned ? Color.vPinnedBg : Color.vListBg)
            .listRowSeparatorTint(Color.vSeparator)
            .separatorInsetCompat(82)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if unread {
                    Button { Haptic.light(); store.markRead(id) } label: {
                        Label("Прочитано", systemImage: "checkmark.message.fill")
                    }
                    .tint(Color.vViolet)
                }
                Button { Haptic.light(); store.toggle("p", id) } label: {
                    Label(pinned ? "Открепить" : "Закрепить", systemImage: pinned ? "pin.slash.fill" : "pin.fill")
                }
                .tint(Color(vHex: 0x34C759))
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { confirmDelete = id } label: { Label("Удалить", systemImage: "trash.fill") }
                    .tint(Color.vRed)
                Button { Haptic.light(); store.toggle("m", id) } label: {
                    Label(muted ? "Со звуком" : "Без звука", systemImage: muted ? "bell.fill" : "bell.slash.fill")
                }
                .tint(Color(vHex: 0xFF9500))
            }
            .contextMenu {
                if unread {
                    Button { store.markRead(id) } label: { Label("Прочитано", systemImage: "checkmark.message") }
                }
                Button { store.toggle("p", id) } label: {
                    Label(pinned ? "Открепить" : "Закрепить", systemImage: pinned ? "pin.slash" : "pin")
                }
                Button { store.toggle("m", id) } label: {
                    Label(muted ? "Включить звук" : "Без звука", systemImage: muted ? "bell" : "bell.slash")
                }
                Button(role: .destructive) { confirmDelete = id } label: { Label("Удалить", systemImage: "trash") }
            }
    }
}

/// Строка списка чатов в стиле Telegram iOS.
private struct Row: View {
    @EnvironmentObject var store: Store
    let id: String
    let chat: J

    private var me: String { Api.shared.uid }
    private var isSaved: Bool { chat.s("type") == "dm" && chat.d("members").count < 2 }
    private var unread: Bool { store.isUnread(id) }
    private var muted: Bool { store.muted.contains(id) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 3) {
                topLine
                bottomLine
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .frame(height: 78)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var avatar: some View {
        if isSaved {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: DS.listAvatar, height: DS.listAvatar)
                .background(LinearGradient(colors: [Color(vHex: 0x72D5FD), Color(vHex: 0x2A9EF1)],
                                           startPoint: .top, endPoint: .bottom), in: Circle())
        } else {
            AvatarView(id: store.avatarId(chat), name: store.title(chat), size: DS.listAvatar)
                .overlay(alignment: .bottomTrailing) {
                    if chat.s("type") == "dm", store.online(store.peer(chat)) {
                        Circle().fill(Color.vOnline).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Color.vListBg, lineWidth: 2.5))
                            .offset(x: -1, y: -1)
                    }
                }
        }
    }

    private var topLine: some View {
        HStack(spacing: 4) {
            if chat.s("type") == "channel" {
                Image(systemName: "megaphone.fill").font(.system(size: 12)).foregroundStyle(Color.secondary)
            } else if chat.s("type") != "dm" {
                Image(systemName: "person.2.fill").font(.system(size: 12)).foregroundStyle(Color.secondary)
            }
            Text(store.title(chat))
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            if store.verifiedName(chat) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 13)).foregroundStyle(Color.vViolet)
            }
            if muted {
                Image(systemName: "speaker.slash.fill").font(.system(size: 11)).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 6)
            if chat.s("lu") == me && chat.i("ts") > 0 && !isSaved {
                Ticks(read: store.readByOthers(chat), color: Color.vViolet, size: 12)
            }
            Text(listTime(chat.i("ts")))
                .font(.system(size: 14))
                .foregroundStyle(unread && !muted ? Color.vViolet : Color.secondary)
        }
    }

    /// Префикс превью: «Вы:» для своих, «Имя:» для отправителя в группе.
    private var prefix: String {
        let lu = chat.s("lu")
        if lu.isEmpty || isSaved || chat.s("type") == "channel" { return "" }
        if lu == me { return "Вы: " }
        if chat.s("type") == "dm" { return "" }
        let n = store.users[lu]?.s("name") ?? ""
        let first = n.split(separator: " ").first.map { String($0) } ?? ""
        return first.isEmpty ? "" : "\(first): "
    }

    private var bottomLine: some View {
        HStack(alignment: .top, spacing: 6) {
            (Text(prefix).foregroundColor(Color.primary) + Text(store.previewText(id)).foregroundColor(Color.secondary))
                .font(.system(size: 15))
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
            VStack(spacing: 0) {
                if unread {
                    UnreadBadge(muted: muted)
                } else if store.pinned.contains(id) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 13))
                        .rotationEffect(.degrees(45))
                        .foregroundStyle(Color.vMutedBadge)
                        .frame(width: 22, height: 22)
                }
            }
            .padding(.top, 8)
        }
    }
}

/// Новый личный чат по логину (или «Избранное»).
struct NewChatView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let open: (String) -> Void
    @State private var login = ""
    @State private var err = ""
    @State private var busy = false

    var body: some View {
        NavigationView {
            Form {
                Section("Личный чат по логину") {
                    TextField("логин", text: $login)
                        .textInputAutocapitalization(.never).disableAutocorrection(true)
                    Button { Task { await go() } } label: {
                        HStack { if busy { ProgressView() }; Text("Открыть чат") }
                    }.disabled(login.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    if !err.isEmpty { Text(err).foregroundStyle(.red).font(.footnote) }
                }
                Section {
                    Button("Избранное") { Task { await saved() } }
                    NavigationLink("Создать группу или канал", destination: NewGroupView(open: open))
                }
            }
            .navigationTitle("Новый чат")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
    }

    func go() async {
        busy = true
        err = ""
        defer { busy = false }
        let h = login.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "@", with: "")
        guard let uid = (try? await Api.shared.get("logins/\(h)")) as? String, !uid.isEmpty else {
            err = "Пользователь не найден"
            return
        }
        if uid == Api.shared.uid { await saved(); return }
        store.ensureUser(uid)
        do { open(try await store.openDm(uid)) } catch { err = error.localizedDescription }
    }

    func saved() async {
        do { open(try await store.openSaved()) } catch { err = error.localizedDescription }
    }
}


/// Создание группы/канала — тот же набор путей, что в pages.dart (createGroup).
struct NewGroupView: View {
    @EnvironmentObject var store: Store
    let open: (String) -> Void
    @State private var kind = "group"
    @State private var title = ""
    @State private var username = ""
    @State private var desc = ""
    @State private var sel: Set<String> = []
    @State private var err = ""
    @State private var busy = false

    var body: some View {
        Form {
            Picker("Тип", selection: $kind) {
                Text("Группа").tag("group")
                Text("Канал").tag("channel")
            }.pickerStyle(.segmented)
            Section {
                TextField("Название", text: $title)
                TextField("Публичное имя (необязательно)", text: $username)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                TextField("Описание", text: $desc)
            }
            Section("Участники из контактов") {
                if store.contacts.isEmpty { Text("Контактов пока нет").foregroundStyle(.secondary) }
                ForEach(store.contacts.keys.sorted(), id: \.self) { id in
                    Button {
                        if sel.contains(id) { sel.remove(id) } else { sel.insert(id) }
                    } label: {
                        HStack {
                            Text(store.users[id]?.s("name").isEmpty == false ? store.users[id]!.s("name") : id)
                            Spacer()
                            if sel.contains(id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }.foregroundStyle(.primary)
                    .onAppear { store.ensureUser(id) }
                }
            }
            if !err.isEmpty { Text(err).foregroundStyle(.red).font(.footnote) }
            Button { Task { await create() } } label: {
                HStack { if busy { ProgressView() }; Text("Создать").bold() }
            }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        }
        .navigationTitle("Новая группа")
    }

    func create() async {
        busy = true
        defer { busy = false }
        let api = Api.shared
        let id = Api.nid()
        let t = title.trimmingCharacters(in: .whitespaces)
        let un = username.trimmingCharacters(in: .whitespaces).lowercased()
        let members = sel.union([api.uid])
        var m: J = [:]
        for u in members { m[u] = true }
        let data: J = ["type": kind, "title": t, "owner": api.uid, "members": m, "ts": nowMs(),
                       "last": "", "username": un, "description": desc]
        var upd: [String: Any?] = ["chats/\(id)": data]
        if !un.isEmpty { upd["publicChats/\(id)"] = ["title": t, "type": kind, "username": un, "description": desc] as J }
        for u in members { upd["userChats/\(u)/\(id)"] = true }
        do {
            try await api.update(upd)
            store.addLocalChat(id, data)
            open(id)
        } catch { err = "Не удалось создать: \(error.localizedDescription)" }
    }
}
