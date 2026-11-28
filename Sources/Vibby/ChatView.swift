import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

@MainActor
final class Recorder: ObservableObject {
    @Published var recording = false
    @Published var secs = 0
    private var rec: AVAudioRecorder?
    private var url: URL?
    private var timer: Timer?

    func start() async -> Bool {
        if recording { return true }
        guard await requestMicPermission() else { return false }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try? s.setActive(true)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("rec_\(nowMs()).m4a")
        let set: [String: Any] = [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 24000,
                                  AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000]
        guard let r = try? AVAudioRecorder(url: u, settings: set), r.record() else { return false }
        rec = r
        url = u
        secs = 0
        recording = true
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.secs += 1
                if self.secs >= 120 { self.recording = false; self.timer?.invalidate() }
            }
        }
        return true
    }

    func finish(keep: Bool) -> (Data, Int)? {
        timer?.invalidate()
        rec?.stop()
        recording = false
        defer { if let u = url { try? FileManager.default.removeItem(at: u) }; rec = nil; url = nil }
        guard keep, let u = url, let d = try? Data(contentsOf: u), secs >= 1 else { return nil }
        return (d, secs)
    }
}

/// Быстрые реакции (меню по долгому нажатию).
let kReactions = ["❤️", "👍", "😂", "🔥", "😮", "😢", "🙏"]

struct ChatView: View {
    let id: String
    @EnvironmentObject var store: Store
    @StateObject private var model: ChatModel
    @StateObject private var stickers = Stickers.shared
    @State private var text = ""
    @State private var reply: J?
    @State private var editing: String?
    @State private var showStickers = false
    @State private var showPhotos = false
    @State private var viewer: Msg?
    @State private var toast = ""
    @StateObject private var recorder = Recorder()
    @State private var importing = false
    @State private var recordingCircle = false
    @State private var lastTyping = 0
    @State private var profileUid: String?
    @State private var showInfo = false
    @State private var atBottom = true
    @State private var newBelow = 0
    @State private var scrollReq = 0
    @State private var unreadFrom = 0
    @State private var focus = false
    @Environment(\.dismiss) private var dismiss

    init(id: String) {
        self.id = id
        _model = StateObject(wrappedValue: ChatModel(id: id))
    }

    private var chat: J { store.chats[id] ?? [:] }
    private var me: String { Api.shared.uid }
    private var isChannel: Bool { chat.s("type") == "channel" }
    private var canPost: Bool { !isChannel || chat.s("owner") == me }
    private var isGroup: Bool { chat.s("type") != "dm" }
    private var canCall: Bool { chat.s("type") == "dm" && chat.d("members").count > 1 }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || editing != nil }

    var body: some View {
        screen
            .onAppear {
                if store.isUnread(id) { unreadFrom = store.readMap[id] ?? 0 }
                store.openId = id
                model.start()
                stickers.start()
            }
            .onDisappear {
                store.openId = nil
                model.stop()
            }
            .pushCompat(isActive: Binding(get: { profileUid != nil }, set: { if !$0 { profileUid = nil } })) {
                Group { if let p = profileUid { UserProfileView(uid: p, fromChat: id) } }
            }
            .pushCompat(isActive: $showInfo) { GroupInfoView(id: id) }
            .onChange(of: store.chats[id] == nil) { gone in if gone && store.loaded { dismiss() } }
            .fullScreenCover(item: $viewer) { m in PhotoViewer(msg: m, chatId: id) }
            .fullScreenCover(isPresented: $recordingCircle) {
                CirclePicker(onDone: { d, secs, name in
                    recordingCircle = false
                    Task {
                        do { try await model.sendCircle(d, secs: secs, name: name) } catch { flash(error.localizedDescription) }
                    }
                }, onCancel: { recordingCircle = false }).ignoresSafeArea()
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { res in
                guard case .success(let url) = res else { return }
                Task {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    guard let d = try? Data(contentsOf: url) else { flash("Не удалось прочитать файл"); return }
                    if d.count > 50_000_000 { flash("Файл слишком большой (макс. 50 МБ)"); return }
                    do { try await model.sendFile(d, name: url.lastPathComponent) } catch { flash(error.localizedDescription) }
                }
            }
            .photosSheet(isPresented: $showPhotos, limit: 5) { datas in
                for d in datas { sendPhoto(d) }
            }
    }

    private var screen: some View {
        messages
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomArea }
            .background(ChatWallpaper())
            .environment(\.callChatId, id)
            .hideTabBarCompat()
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .vNavBar()
            .toolbar { toolbarContent }
    }

    // MARK: - Шапка

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) { backButton }
        ToolbarItem(placement: .principal) { titleView }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if canCall {
                Button { CallManager.shared.start(chat: id) } label: {
                    Image(systemName: "phone").font(.system(size: 17, weight: .medium))
                }
                .accessibilityLabel("Позвонить")
            }
            Button { openInfo() } label: {
                AvatarView(id: store.avatarId(chat), name: store.title(chat), size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Профиль")
        }
    }

    private var otherUnread: Int {
        store.chats.keys.filter { $0 != id && store.isUnread($0) && !store.muted.contains($0) }.count
    }

    private var backButton: some View {
        Button { dismiss() } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                if otherUnread > 0 {
                    Text("\(otherUnread)")
                        .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                        .background(Capsule().fill(Color.vViolet))
                }
            }
        }
        .accessibilityLabel("Назад")
    }

    private var titleView: some View {
        Button { openInfo() } label: {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    Text(store.title(chat)).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.primary).lineLimit(1)
                    if store.verifiedName(chat) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 13)).foregroundStyle(Color.vViolet)
                    }
                    if store.muted.contains(id) {
                        Image(systemName: "speaker.slash.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                statusLine
            }
            .frame(maxWidth: 230)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var statusLine: some View {
        if let t = typingText {
            HStack(spacing: 4) {
                TypingDots(color: Color.vViolet)
                Text(t).lineLimit(1)
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.vViolet)
        } else {
            let s = subtitle
            Text(s).font(.system(size: 13)).lineLimit(1)
                .foregroundStyle(s == "в сети" ? AnyShapeStyle(Color.vViolet) : AnyShapeStyle(.secondary))
        }
    }

    // MARK: - Список сообщений

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if model.hasMore && model.items.count >= 60 {
                        Button {
                            Task {
                                let anchor = model.items.first?.id
                                await model.loadOlder()
                                if let anchor { proxy.scrollTo(anchor, anchor: .top) }
                            }
                        } label: {
                            if model.loadingOlder { ProgressView() } else { ServicePill(text: "Загрузить ранее") }
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                    }
                    ForEach(rows) { r in rowView(r) }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true; newBelow = 0 }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 6)
            }
            .startAtBottom()
            .dismissKeyboardInteractively()
            .onAppear {
                // До iOS 17 нет defaultScrollAnchor — прокручиваем вниз вручную.
                DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: model.items.last?.id) { _ in
                guard let last = model.items.last else { return }
                if atBottom || last.uid == me {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                } else {
                    newBelow += 1
                }
            }
            .onChange(of: scrollReq) { _ in
                newBelow = 0
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func rowView(_ r: RowItem) -> some View {
        switch r.kind {
        case .date(let label):
            ServicePill(text: label)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
        case .unread:
            Text("Непрочитанные сообщения")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(Color.flatSurface.opacity(0.9))
                .padding(.horizontal, -8)
                .padding(.vertical, 8)
        case .locked(let n, let first):
            VStack(spacing: 4) {
                ServicePill(text: n == 1 ? "Сообщение зашифровано для другого устройства"
                                         : "\(n) сообщений зашифрованы для другого устройства",
                            icon: "lock.fill")
                if first {
                    Text("Чтобы читать старую историю, вставьте ключ: Профиль → Шифрование")
                        .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 4)
        case .msg(let m, let first, let last):
            bubble(m, first: first, last: last)
        }
    }

    private func bubble(_ m: Msg, first: Bool, last: Bool) -> some View {
        Bubble(msg: m, chat: chat, mine: m.uid == me, group: isGroup,
               first: first, last: last,
               readUpTo: model.otherSeen(chat),
               canDelete: m.uid == me || chat.s("owner") == me,
               onReply: {
                   Haptic.light()
                   withAnimation(DS.spring) { reply = ["n": senderName(m), "t": prevText(m.body)] }
                   focus = true
               },
               onEdit: {
                   withAnimation(DS.spring) { editing = m.id }
                   text = m.body.s("d")
                   focus = true
               },
               onDelete: { Task { await model.delete(m.id) } },
               onReact: { e in
                   Haptic.light()
                   model.react(m.id, e, current: m.raw.d("r").s(me).isEmpty ? nil : m.raw.d("r").s(me))
               },
               onVote: { i in Haptic.select(); model.vote(m.id, i) },
               onOpenImage: { viewer = m },
               onProfile: { profileUid = m.uid })
        .padding(.top, first ? 8 : 2)
        .id(m.id)
    }

    private struct RowItem: Identifiable {
        enum Kind { case date(String), unread, locked(Int, Bool), msg(Msg, Bool, Bool) }
        let id: String
        let kind: Kind
    }

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM"
        return f
    }()

    private func dayLabel(_ ms: Int) -> String {
        let d = Date(timeIntervalSince1970: Double(ms) / 1000)
        let c = Calendar.current
        if c.isDateInToday(d) { return "Сегодня" }
        if c.isDateInYesterday(d) { return "Вчера" }
        return ChatView.dayFmt.string(from: d)
    }

    /// Строки списка: разделители по дням, группировка сообщений одного автора,
    /// плашка «Непрочитанные», недоступные (зашифрованные для других устройств) схлопываются.
    private var rows: [RowItem] {
        let items = model.items
        var out: [RowItem] = []
        var lastDay = ""
        var lockRun = 0
        var lockFirst = true
        var lockId = ""
        var unreadPlaced = unreadFrom <= 0
        func flushLock() {
            if lockRun > 0 {
                out.append(RowItem(id: "lock_\(lockId)", kind: .locked(lockRun, lockFirst)))
                lockFirst = false
                lockRun = 0
            }
        }
        var visible: [Msg] = []
        for m in items {
            if m.state == .failed { continue }
            visible.append(m)
        }
        var idx = 0
        var prev: Msg?
        for m in items {
            let day = m.ts > 0 ? dayLabel(m.ts) : "Сегодня"
            if day != lastDay {
                flushLock()
                out.append(RowItem(id: "day_\(day)_\(m.id)", kind: .date(day)))
                lastDay = day
                prev = nil
            }
            if m.state == .failed {
                if lockRun == 0 { lockId = m.id }
                lockRun += 1
                prev = nil
                continue
            }
            flushLock()
            if !unreadPlaced && m.ts > unreadFrom && m.uid != me {
                out.append(RowItem(id: "unread_sep", kind: .unread))
                unreadPlaced = true
                prev = nil
            }
            let first: Bool = {
                guard let p = prev else { return true }
                return p.uid != m.uid || abs(m.ts - p.ts) > 300_000
            }()
            // «last» определяем по следующему видимому сообщению
            var last = true
            if idx + 1 < visible.count {
                let n = visible[idx + 1]
                let sameDay = (n.ts > 0 ? dayLabel(n.ts) : "Сегодня") == day
                last = !(sameDay && n.uid == m.uid && abs(n.ts - m.ts) <= 300_000)
            }
            idx += 1
            out.append(RowItem(id: m.id, kind: .msg(m, first, last)))
            prev = m
        }
        flushLock()
        return out
    }

    private func openInfo() {
        focus = false
        if chat.s("type") == "dm" {
            let p = store.peer(chat)
            profileUid = p.isEmpty ? me : p
        } else {
            showInfo = true
        }
    }

    private var typingText: String? {
        let t = chat.d("typing").filter { $0.key != me && (($0.value as? NSNumber)?.intValue ?? 0) > nowMs() - 6000 }
        guard let who = t.keys.first else { return nil }
        if chat.s("type") == "dm" { return "печатает" }
        let n = store.users[who]?.s("name") ?? ""
        let firstName = n.split(separator: " ").first.map { String($0) } ?? ""
        return firstName.isEmpty ? "печатает" : "\(firstName) печатает"
    }

    private var subtitle: String {
        if chat.s("type") == "dm" {
            let p = store.peer(chat)
            if p.isEmpty { return "личные заметки" }
            if store.online(p) { return "в сети" }
            if store.canSeePresence(p), let seen = store.users[p]?.i("seen"), seen > 0 { return prettySeen(seen) }
            return "не в сети"
        }
        let mem = chat.d("members").keys
        let on = mem.filter { $0 != me && store.online($0) }.count
        if isChannel { return "канал · \(mem.count) подписчиков" }
        return on > 0 ? "\(mem.count) участников, \(on) в сети" : "\(mem.count) участников"
    }

    private func senderName(_ m: Msg) -> String {
        let n = store.users[m.uid]?.s("name") ?? ""
        if !n.isEmpty { return n }
        return m.encrypted ? m.raw.s("n") : (m.type == "text" ? m.raw.s("n") : "")
    }

    // MARK: - Нижняя панель (плавающее стекло)

    private var bottomArea: some View {
        VStack(spacing: 6) {
            if !toast.isEmpty {
                Text(toast).font(.footnote).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.black.opacity(0.75), in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
            if canPost {
                composer
            } else {
                Text("Только владелец может писать в канал")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .floatingGlass(Capsule())
                    .padding(.horizontal, 10).padding(.bottom, 6)
            }
            if showStickers && canPost {
                StickerPanel(onEmoji: { e in
                    showStickers = false
                    Haptic.light()
                    run { try await model.send(["t": "sticker", "d": e]) }
                }, onSticker: { pk, it in
                    showStickers = false
                    Haptic.light()
                    run {
                        try await model.send(["t": "sticker", "sfid": it.s("id"), "pk": pk,
                                              "m": it["m"] == nil ? "image/png" : it.s("m")])
                    }
                })
                .transition(.move(edge: .bottom))
            }
        }
        .animation(DS.spring, value: toast)
        .animation(DS.spring, value: showStickers)
        .overlay(alignment: .topTrailing) {
            scrollDownButton
                .offset(y: -58)
                .padding(.trailing, 12)
                .animation(DS.spring, value: atBottom)
        }
    }

    @ViewBuilder private var scrollDownButton: some View {
        if !atBottom {
            Button { scrollReq += 1 } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.7))
                    .frame(width: 42, height: 42)
                    .floatingGlass(Circle())
                    .overlay(alignment: .top) {
                        if newBelow > 0 { UnreadBadge(count: newBelow).offset(y: -12) }
                    }
            }
            .buttonStyle(BounceStyle())
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if reply != nil || editing != nil {
                contextStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if recorder.recording {
                recordingBar
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                inputRow
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .animation(DS.spring, value: reply != nil)
        .animation(DS.spring, value: editing)
        .animation(DS.spring, value: recorder.recording)
    }

    private var contextStrip: some View {
        let isEdit = editing != nil
        let title = isEdit ? "Редактирование" : (reply?.s("n") ?? "")
        let sub = isEdit ? editingPreview : (reply?.s("t") ?? "")
        return HStack(spacing: 10) {
            Image(systemName: isEdit ? "pencil" : "arrowshape.turn.up.left.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.vViolet)
                .frame(width: 24)
            RoundedRectangle(cornerRadius: 1.5).fill(Color.vViolet).frame(width: 3, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.isEmpty ? "Ответ" : title).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.vViolet).lineLimit(1)
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(DS.spring) {
                    if isEdit { editing = nil; text = "" } else { reply = nil }
                }
            } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary).frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .floatingGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var editingPreview: String {
        guard let k = editing, let m = model.items.first(where: { $0.id == k }) else { return "" }
        return m.body.s("d")
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            attachMenu
            field
            actionButton
        }
    }

    private var attachMenu: some View {
        Menu {
            Button { showPhotos = true } label: { Label("Фото", systemImage: "photo.on.rectangle") }
            Button { importing = true } label: { Label("Файл", systemImage: "doc") }
            Button {
                if UIImagePickerController.isSourceTypeAvailable(.camera) { recordingCircle = true }
                else { flash("Камера недоступна на этом устройстве") }
            } label: { Label("Кружок", systemImage: "circle.dashed") }
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.62))
                .frame(width: 44, height: 44)
                .floatingGlass(Circle())
        }
        .accessibilityLabel("Вложение")
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 0) {
            GrowingTextField(placeholder: "Сообщение", text: $text, focused: $focus, maxLines: 6)
                .padding(.leading, 16)
                .padding(.vertical, 11)
                .onChange(of: text) { _ in
                    if nowMs() - lastTyping > 2500 { lastTyping = nowMs(); model.typing() }
                }
            Button {
                withAnimation(DS.spring) { showStickers.toggle() }
                focus = false
            } label: {
                Image(systemName: showStickers ? "keyboard" : "face.smiling")
                    .font(.system(size: 21))
                    .foregroundStyle(Color.primary.opacity(0.55))
                    .frame(width: 42, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Стикеры и эмодзи")
        }
        .frame(minHeight: 44)
        .floatingGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var actionButton: some View {
        ZStack {
            if canSend {
                Button(action: submit) {
                    Image(systemName: editing != nil ? "checkmark" : "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(LinearGradient.vibe, in: Circle())
                }
                .accessibilityLabel("Отправить")
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            } else {
                Button {
                    Task {
                        if await recorder.start() { Haptic.medium() } else { flash("Нет доступа к микрофону") }
                    }
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.62))
                        .frame(width: 44, height: 44)
                        .floatingGlass(Circle())
                }
                .accessibilityLabel("Голосовое сообщение")
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .buttonStyle(BounceStyle())
        .animation(.spring(response: 0.3, dampingFraction: 0.68), value: canSend)
    }

    private var recordingBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic.fill")
                .font(.system(size: 17))
                .foregroundStyle(Color.vRed)
                .symbolPulseCompat()
            Text(String(format: "%d:%02d", recorder.secs / 60, recorder.secs % 60))
                .font(.system(size: 17)).monospacedDigit()
            Spacer()
            Button("Отмена") { _ = recorder.finish(keep: false) }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.vViolet)
            Button {
                if let (d, n) = recorder.finish(keep: true) {
                    Haptic.light()
                    run { try await model.sendVoice(d, secs: n) }
                }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(LinearGradient.vibe, in: Circle())
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Отправить голосовое")
        }
        .padding(.leading, 16).padding(.trailing, 4)
        .frame(minHeight: 48)
        .floatingGlass(Capsule())
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        Haptic.light()
        text = ""
        if let k = editing {
            withAnimation(DS.spring) { editing = nil }
            run { try await model.edit(k, t) }
            return
        }
        let r = reply
        withAnimation(DS.spring) { reply = nil }
        run { try await model.sendText(t, reply: r) }
    }

    private func run(_ f: @escaping () async throws -> Void) {
        Task {
            do { try await f() } catch { flash(error.localizedDescription) }
        }
    }

    private func flash(_ s: String) {
        toast = s
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toast == s { toast = "" }
        }
    }

    private func sendPhoto(_ raw: Data) {
        Task {
            do {
                // Сжатие вне главного потока: длинная сторона до 1600 px, JPEG 0.82.
                let jpeg = await Task.detached(priority: .userInitiated) { shrinkJPEG(raw, maxSide: 1600, q: 0.82) }.value
                guard let jpeg else { throw VErr(msg: "Не удалось обработать фото") }
                try await model.sendImage(jpeg)
            } catch { flash(error.localizedDescription) }
        }
    }
}

func shrinkJPEG(_ data: Data, maxSide: CGFloat, q: CGFloat) -> Data? {
    guard let img = ImageLoader.downsample(data, Int(maxSide)) else { return nil }
    return img.jpegData(compressionQuality: q)
}

/// Служебная плашка поверх обоев (дата, «загрузить ранее», зашифрованные).
struct ServicePill: View {
    let text: String
    var icon: String? = nil
    @Environment(\.colorScheme) private var cs

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
            Text(text).lineLimit(2).multilineTextAlignment(.center)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(cs == .dark ? 0.45 : 0.22)))
    }
}

// MARK: - Пузырь сообщения

struct Bubble: View {
    @EnvironmentObject var store: Store
    let msg: Msg
    let chat: J
    let mine: Bool
    let group: Bool
    let first: Bool
    let last: Bool
    let readUpTo: Int
    let canDelete: Bool
    let onReply: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onReact: (String) -> Void
    let onVote: (Int) -> Void
    let onOpenImage: () -> Void
    let onProfile: () -> Void

    private var isChannel: Bool { chat.s("type") == "channel" }
    private var out: Bool { mine && !isChannel }
    private var b: J { msg.body }
    private var isSticker: Bool { msg.type == "sticker" }
    private var isRound: Bool { msg.type == "video" && b.b("round") && msg.state == .ok }
    private var showName: Bool { group && !mine && !isChannel && first }
    private var edited: Bool { b.b("ed") || msg.raw.b("ed") }
    private var isRead: Bool { msg.ts > 0 && msg.ts <= readUpTo }
    private var timeText: String { hm(msg.ts > 0 ? msg.ts : nowMs()) }
    @State private var showVideo = false

    private var hasReactions: Bool { !msg.raw.d("r").isEmpty }

    /// Фото без подписи и ответа — рисуется «во весь пузырь».
    private var mediaOnly: Bool {
        msg.state == .ok && msg.type == "img" && b.s("cap").isEmpty && b["rp"] == nil && !showName
    }

    /// 1–3 эмодзи без текста — крупно и без пузыря, как в Telegram.
    private var bigEmoji: Bool {
        guard msg.state == .ok, msg.type == "text", b["rp"] == nil else { return false }
        let s = b.s("d").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.count > 3 { return false }
        return s.allSatisfy { ch in
            guard let f = ch.unicodeScalars.first else { return false }
            return f.properties.isEmojiPresentation || (ch.unicodeScalars.count > 1 && f.properties.isEmoji)
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if out { Spacer(minLength: 56) }
            if group && !mine && !isChannel {
                avatarColumn
            }
            bubbleWithMenu
                .overlay(alignment: out ? .bottomTrailing : .bottomLeading) {
                    reactions.offset(y: 17).padding(.horizontal, 8)
                }
                .padding(.bottom, hasReactions ? 20 : 0)
                .padding(out ? .trailing : .leading, 6)
            if !out { Spacer(minLength: 56) }
        }
    }

    private var avatarColumn: some View {
        Group {
            if last {
                AvatarView(id: msg.uid, name: name, size: 32).onTapGesture(perform: onProfile)
            } else {
                Color.clear.frame(width: 32, height: 32)
            }
        }
        .padding(.trailing, 2)
        .onAppear { store.ensureUser(msg.uid) }
    }

    private var bubbleWithMenu: some View {
        bubble
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: DS.rBubble, style: .continuous))
            .contextMenu { menu }
    }

    private var bubbleShape: BubbleShape {
        BubbleShape(out: out, first: first, last: last, tail: last)
    }

    @ViewBuilder private var bubbleBackground: some View {
        if out {
            bubbleShape.fill(LinearGradient(colors: [Theme.cur.a, Theme.cur.b], startPoint: .top, endPoint: .bottom))
        } else {
            bubbleShape.fill(Color.vBubbleIn)
                .shadow(color: Color.black.opacity(0.07), radius: 0.8, x: 0, y: 0.8)
        }
    }

    @ViewBuilder private var bubble: some View {
        if isRound {
            VStack(alignment: out ? .trailing : .leading, spacing: 4) {
                RoundVideoView(sfid: b.s("sfid"), dur: b.i("dur"))
                mediaMeta
            }
        } else if isSticker || bigEmoji {
            VStack(alignment: .trailing, spacing: 2) {
                if bigEmoji {
                    Text(b.s("d")).font(.system(size: 54))
                } else if b["sfid"] != nil {
                    FileImage(sfid: b.s("sfid"), px: 360, fit: true).frame(width: 160, height: 160)
                } else {
                    Text(b.s("d")).font(.system(size: 76))
                }
                mediaMeta
            }
        } else if mediaOnly {
            imageView
                .frame(width: 252, height: 236)
                .clipShape(RoundedRectangle(cornerRadius: DS.rBubble - 3, style: .continuous))
                .overlay(alignment: .bottomTrailing) { mediaMeta.padding(7) }
                .padding(3)
                .background(bubbleBackground)
        } else {
            standardBubble
        }
    }

    private var standardBubble: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showName {
                Text(name).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.nameColor(msg.uid))
                    .lineLimit(1)
                    .onTapGesture(perform: onProfile)
            }
            if let rp = b["rp"] as? J { replyBlock(rp) }
            contentWithMeta
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(out ? Color.white : Color.primary)
        .background(bubbleBackground)
    }

    private func replyBlock(_ rp: J) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(out ? Color.white : Color.vViolet).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(rp.s("n").isEmpty ? "Сообщение" : rp.s("n"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(out ? Color.white : Color.vViolet)
                    .lineLimit(1)
                Text(rp.s("t")).font(.system(size: 14)).lineLimit(1)
                    .foregroundStyle(out ? Color.white.opacity(0.85) : Color.primary.opacity(0.75))
            }
            .frame(minWidth: 110, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 5)
        }
        .background(out ? Color.white.opacity(0.16) : Color.vViolet.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: Время и галочки

    private var metaColor: Color {
        out ? Color.white.opacity(0.78) : Color.secondary
    }

    /// Время (+ «изм.», + галочки) внутри пузыря.
    private var meta: some View {
        HStack(spacing: 3) {
            if edited { Text("изм.") }
            Text(timeText)
            if out { Ticks(read: isRead, color: Color.white.opacity(isRead ? 1 : 0.8), size: 11) }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(metaColor)
        .fixedSize()
    }

    /// Время на медиа/стикерах: белая подпись на тёмной «таблетке».
    private var mediaMeta: some View {
        HStack(spacing: 3) {
            if edited { Text("изм.") }
            Text(timeText)
            if out { Ticks(read: isRead, color: .white, size: 10.5) }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Color.black.opacity(0.42), in: Capsule())
        .fixedSize()
    }

    /// Невидимый «хвост» той же ширины, что и время: текст обтекает его, а время
    /// встаёт в правый нижний угол последней строки — как в Telegram.
    private var metaPlaceholder: String {
        var s = " \u{2007}"
        if edited { s += "изм.\u{00A0}" }
        s += "00:00"
        if out { s += "\u{2007}\u{2007}\u{2007}" }
        return s
    }

    private func inlineText(_ s: String) -> some View {
        (Text(s) + Text(metaPlaceholder).font(.system(size: 11.5)).foregroundColor(.clear))
            .font(.system(size: 17))
            .textSelection(.enabled)
            .overlay(alignment: .bottomTrailing) { meta.offset(y: 1) }
    }

    @ViewBuilder private var contentWithMeta: some View {
        if msg.state == .ok && msg.type == "text" {
            inlineText(b.s("d"))
        } else if msg.state == .ok && msg.type == "img" {
            VStack(alignment: .leading, spacing: 6) {
                imageView
                    .frame(width: 240, height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if b.s("cap").isEmpty {
                    HStack { Spacer(minLength: 0); meta }.frame(width: 240)
                } else {
                    inlineText(b.s("cap"))
                }
            }
        } else {
            VStack(alignment: .trailing, spacing: 3) {
                content
                meta
            }
        }
    }

    private var name: String {
        let n = store.users[msg.uid]?.s("name") ?? ""
        if !n.isEmpty { return n }
        return msg.raw.s("n")
    }

    @ViewBuilder private var content: some View {
        switch msg.state {
        case .pending:
            ProgressView().controlSize(.small).tint(out ? Color.white : Color.secondary).frame(width: 40, height: 20)
        case .failed:
            Text("🔒 Сообщение недоступно на этом устройстве").font(.footnote).opacity(0.8)
        case .ok:
            switch msg.type {
            case "img":
                imageView
                    .frame(width: 240, height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            case "voice": VoiceView(msg: msg, fg: out ? .white : .primary, out: out)
            case "video", "file": attachment
            case "poll": poll
            case "call": CallBubbleView(body: b, out: out)
            default:
                Text(b.s("d")).font(.system(size: 17)).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var imageView: some View {
        Group {
            if b["sfid"] != nil {
                FileImage(sfid: b.s("sfid"), px: 720)
            } else if let s = b["d"] as? String {
                let key = "msg_\(msg.id)_\(s.count)"
                CachedImage(key: key, px: 720) {
                    await Task.detached { Data(base64Encoded: s, options: .ignoreUnknownCharacters) }.value
                }
            } else {
                Color(.secondarySystemFill)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenImage)
    }

    @ViewBuilder private var attachment: some View {
        let video = msg.type == "video"
        let fname = b["n"] == nil ? (video ? "Видео" : "Файл") : b.s("n")
        HStack(spacing: 10) {
            Image(systemName: video ? (b.b("round") ? "circle.dashed" : "play.fill") : "doc.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(out ? Theme.cur.a : Color.white)
                .frame(width: 44, height: 44)
                .background(out ? Color.white : Color.vViolet, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(fname).font(.system(size: 16, weight: .medium)).lineLimit(2)
                if b.i("s") > 0 { Text(humanSize(b.i("s"))).font(.system(size: 13)).opacity(0.7) }
            }
        }
        .frame(minWidth: 190, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            if video { showVideo = true }
            else if let u = Api.shared.fileUrl(b.s("sfid")) { UIApplication.shared.open(u) }
        }
        .fullScreenCover(isPresented: $showVideo) {
            if let u = Api.shared.fileUrl(b.s("sfid")) { VideoSheet(url: u) }
        }
    }

    @ViewBuilder private var poll: some View {
        let opts = (b["o"] as? [Any]) ?? []
        let votes = msg.raw.d("v")
        let base = b.d("pvc")
        let total = max(1, b.i("pt") + votes.count)
        let barColor: Color = out ? .white : .vViolet
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill").font(.system(size: 13))
                Text(b.s("p")).font(.system(size: 16, weight: .semibold))
            }
            ForEach(Array(opts.enumerated()), id: \.offset) { i, o in
                let cnt = base.i("\(i)") + votes.values.filter { ($0 as? NSNumber)?.intValue == i }.count
                let pct = cnt * 100 / total
                Button { onVote(i) } label: {
                    HStack {
                        Text("\(o)").font(.system(size: 15))
                        Spacer()
                        Text("\(pct)%").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(alignment: .leading) {
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(barColor.opacity(0.22))
                                .frame(width: g.size.width * CGFloat(pct) / 100)
                        }
                    }
                    .background(barColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minWidth: 220)
    }

    @ViewBuilder private var reactions: some View {
        let rs = msg.raw.d("r")
        if !rs.isEmpty {
            let mineR = rs.s(Api.shared.uid)
            let counts = Dictionary(grouping: rs.values.compactMap { $0 as? String }, by: { $0 }).mapValues { $0.count }
            HStack(spacing: 4) {
                ForEach(counts.keys.sorted(), id: \.self) { e in
                    reactionPill(e, count: counts[e] ?? 0, selected: e == mineR)
                }
            }
        }
    }

    private func reactionPill(_ e: String, count: Int, selected: Bool) -> some View {
        Button { onReact(e) } label: {
            HStack(spacing: 3) {
                Text(e).font(.system(size: 14))
                if count > 1 {
                    Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(selected ? Color.white : Color.vViolet)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(selected ? Color.vViolet : Color.flatSurface))
            .overlay(Capsule().strokeBorder(Color.vViolet.opacity(selected ? 0 : 0.25), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.08), radius: 2, x: 0, y: 1)
        }
        .buttonStyle(BounceStyle())
    }

    @ViewBuilder private var menu: some View {
        let cur = msg.raw.d("r").s(Api.shared.uid)
        if #available(iOS 17.0, *) {
            Picker("Реакция", selection: Binding(get: { cur }, set: { e in onReact(e) })) {
                ForEach(kReactions, id: \.self) { e in Text(e).tag(e) }
            }
            .pickerStyle(.palette)
        } else {
            // До iOS 17 нет палитры в меню — реакции обычными пунктами.
            ForEach(kReactions, id: \.self) { e in
                Button { onReact(e) } label: { Text(cur == e ? "\(e)  ✓" : e) }
            }
        }
        Button { onReply() } label: { Label("Ответить", systemImage: "arrowshape.turn.up.left") }
        if msg.type == "text" {
            Button { UIPasteboard.general.string = b.s("d") } label: { Label("Копировать", systemImage: "doc.on.doc") }
        }
        if mine && msg.type == "text" {
            Button { onEdit() } label: { Label("Изменить", systemImage: "pencil") }
        }
        if !cur.isEmpty {
            Button { onReact(cur) } label: { Label("Убрать реакцию", systemImage: "heart.slash") }
        }
        if canDelete {
            Button(role: .destructive) { onDelete() } label: { Label("Удалить", systemImage: "trash") }
        }
    }
}

// MARK: - Голосовое

@MainActor
final class VoicePlayer: ObservableObject {
    @Published var playing = false
    private var player: AVPlayer?
    private var obs: NSObjectProtocol?

    func toggle(_ msg: Msg) {
        if playing { player?.pause(); playing = false; return }
        if player == nil {
            let b = msg.body
            var url: URL?
            if b["sfid"] != nil { url = Api.shared.fileUrl(b.s("sfid")) }
            else if let s = b["d"] as? String, let d = Data(base64Encoded: s) {
                let ext = b.s("x").isEmpty ? "m4a" : b.s("x")
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("v_\(msg.id).\(ext)")
                try? d.write(to: f)
                url = f
            }
            guard let url else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(url: url)
            obs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.playing = false
                    self?.player?.seek(to: .zero)
                }
            }
            player = p
        }
        player?.play()
        playing = true
    }
}

struct VoiceView: View {
    let msg: Msg
    let fg: Color
    var out: Bool = false
    @StateObject private var vp = VoicePlayer()

    private var dur: String {
        let s = msg.body.i("s")
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { vp.toggle(msg) } label: {
                Image(systemName: vp.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(out ? Theme.cur.a : Color.white)
                    .frame(width: 44, height: 44)
                    .background(out ? Color.white : Color.vViolet, in: Circle())
                    .symbolReplaceCompat()
            }
            .buttonStyle(BounceStyle())
            VStack(alignment: .leading, spacing: 4) {
                Waveform(seed: msg.id, active: vp.playing, color: fg)
                    .frame(width: 150, height: 24, alignment: .leading)
                Text(dur).font(.system(size: 12)).monospacedDigit().foregroundStyle(fg.opacity(0.7))
            }
        }
    }
}

/// Псевдо-осциллограмма: детерминированные столбики по id сообщения.
struct Waveform: View {
    let seed: String
    var active = false
    let color: Color

    var body: some View {
        let bars = Waveform.levels(seed)
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<bars.count, id: \.self) { i in
                Capsule()
                    .fill(color.opacity(active ? 0.95 : 0.5))
                    .frame(width: 3, height: max(3, CGFloat(bars[i]) * 24))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: active)
    }

    static func levels(_ s: String) -> [Double] {
        var h: UInt64 = 1_469_598_103_934_665_603
        for u in s.unicodeScalars { h = (h ^ UInt64(u.value)) &* 1_099_511_628_211 }
        var out: [Double] = []
        for i in 0..<30 {
            h = h &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let r = Double((h >> 33) % 1000) / 1000
            let env = 0.35 + 0.65 * sin(Double(i) / 29 * Double.pi)
            out.append(0.18 + 0.82 * r * env)
        }
        return out
    }
}

// MARK: - Просмотр фото

struct PhotoViewer: View, Identifiable {
    let msg: Msg
    let chatId: String
    var id: String { msg.id }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Group {
                if msg.body["sfid"] != nil {
                    FileImage(sfid: msg.body.s("sfid"), px: 2400, fit: true)
                } else if let s = msg.body["d"] as? String {
                    CachedImage(key: "msg_\(msg.id)_\(s.count)", px: 2400, fit: true) {
                        Data(base64Encoded: s, options: .ignoreUnknownCharacters)
                    }
                }
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.18), in: Circle())
            }
            .padding(16)
        }
    }
}
