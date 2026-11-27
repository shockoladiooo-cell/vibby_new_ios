import SwiftUI

/// Общие медиа чата: берём последние 400 сообщений, расшифровываем и раскладываем по вкладкам.
@MainActor
final class ChatMedia: ObservableObject {
    @Published var media: [Msg] = []
    @Published var files: [Msg] = []
    @Published var voices: [Msg] = []
    @Published var links: [(Msg, URL)] = []
    @Published var loading = false
    @Published var loaded = false

    func load(_ chat: String) async {
        if loading { return }
        loading = true
        defer { loading = false; loaded = true }
        let q = ["orderBy": "\"$key\"", "limitToLast": "400"]
        guard let r = (try? await Api.shared.get("messages/\(chat)", q: q)) as? J else { return }
        let clear = Store.shared.clearAt(chat)
        let ttl = Store.shared.ttlOf(chat)
        let cutoff = ttl > 0 ? nowMs() - ttl * 1000 : 0
        var list: [Msg] = []
        await withTaskGroup(of: Msg?.self) { g in
            for (k, v) in r {
                guard let m = v as? J else { continue }
                let t = m.i("ts")
                if t > 0 && (t <= clear || (cutoff > 0 && t < cutoff)) { continue }
                g.addTask { @MainActor in
                    if let env = m["e"] as? J {
                        _ = env
                        guard let b = await E2ee.shared.decryptMessage(chat: chat, msg: m) else { return nil }
                        return Msg(id: k, raw: m, body: m.merging(b) { _, n in n }, state: .ok)
                    }
                    return Msg(id: k, raw: m, body: m, state: .ok)
                }
            }
            for await x in g { if let x { list.append(x) } }
        }
        list.sort { $0.ts > $1.ts }
        media = list.filter { $0.type == "img" || ($0.type == "video" && !$0.body.b("round")) }
        files = list.filter { $0.type == "file" }
        voices = list.filter { $0.type == "voice" }
        let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        var ls: [(Msg, URL)] = []
        for m in list where m.type == "text" {
            let t = m.body.s("d")
            for x in det?.matches(in: t, range: NSRange(t.startIndex..., in: t)) ?? [] {
                if let u = x.url { ls.append((m, u)) }
            }
        }
        links = ls
    }
}

struct MediaSection: View {
    let chatId: String
    @StateObject private var model = ChatMedia()
    @State private var tab = 0
    @State private var viewer: Msg?
    @State private var video: URL?

    private let tabs = ["Медиа", "Файлы", "Голосовые", "Ссылки"]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(0..<tabs.count, id: \.self) { i in
                    Button { withAnimation(.easeOut(duration: 0.15)) { tab = i } } label: {
                        Text(tabs[i]).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(tab == i ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            .background { if tab == i { Capsule().fill(LinearGradient.vibe) } }
                    }.buttonStyle(.plain)
                }
            }
            .padding(4).background(Color.flatSurface, in: Capsule())
            .padding(.horizontal, 16)

            Group {
                if model.loading && !model.loaded {
                    ProgressView().padding(.top, 24)
                } else {
                    switch tab {
                    case 0: grid
                    case 1: list(model.files, empty: "Файлов нет") { m in AnyView(fileRow(m)) }
                    case 2: list(model.voices, empty: "Голосовых нет") { m in AnyView(voiceRow(m)) }
                    default: linksList
                    }
                }
            }
        }
        .task { await model.load(chatId) }
        .fullScreenCover(item: $viewer) { m in PhotoViewer(msg: m, chatId: chatId) }
        .fullScreenCover(isPresented: Binding(get: { video != nil }, set: { if !$0 { video = nil } })) {
            if let v = video { VideoSheet(url: v) }
        }
    }

    private var grid: some View {
        Group {
            if model.media.isEmpty {
                emptyText("Медиа пока нет")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(model.media) { m in
                        tile(m).aspectRatio(1, contentMode: .fill).clipped().contentShape(Rectangle())
                            .onTapGesture {
                                if m.type == "video" { video = Api.shared.fileUrl(m.body.s("sfid")) } else { viewer = m }
                            }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ m: Msg) -> some View {
        GeometryReader { g in
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if m.type == "video", let u = Api.shared.fileUrl(m.body.s("sfid")) {
                        CachedImage(key: "thumb_\(m.body.s("sfid"))", px: 400) { await videoThumb(u) }
                    } else if m.body["sfid"] != nil {
                        FileImage(sfid: m.body.s("sfid"), px: 400)
                    } else if let s = m.body["d"] as? String {
                        CachedImage(key: "msg_\(m.id)_\(s.count)", px: 400) {
                            await Task.detached { Data(base64Encoded: s, options: .ignoreUnknownCharacters) }.value
                        }
                    } else { Color(.secondarySystemFill) }
                }
                .frame(width: g.size.width, height: g.size.height).clipped()
                if m.type == "video" {
                    Image(systemName: "play.fill").font(.caption).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.45), in: Circle()).padding(5)
                }
            }
        }
    }

    private func list(_ items: [Msg], empty: String, row: @escaping (Msg) -> AnyView) -> some View {
        Group {
            if items.isEmpty { emptyText(empty) } else {
                LazyVStack(spacing: 0) {
                    ForEach(items) { m in
                        row(m).padding(.horizontal, 16).padding(.vertical, 9)
                        Divider().padding(.leading, 70).opacity(0.5)
                    }
                }
            }
        }
    }

    private func fileRow(_ m: Msg) -> some View {
        let b = m.body
        return HStack(spacing: 12) {
            Image(systemName: b.s("t") == "video" ? "film" : "doc.fill").font(.title3).foregroundStyle(.white)
                .frame(width: 46, height: 46).background(LinearGradient.vibe, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(b["n"] == nil ? "Файл" : b.s("n")).font(.body.weight(.medium)).lineLimit(1)
                Text("\(humanSize(b.i("s"))) · \(listTime(m.ts))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { if let u = Api.shared.fileUrl(b.s("sfid")) { UIApplication.shared.open(u) } }
    }

    private func voiceRow(_ m: Msg) -> some View {
        HStack(spacing: 10) {
            VoiceView(msg: m, fg: .primary)
            Spacer()
            Text(listTime(m.ts)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var linksList: some View {
        Group {
            if model.links.isEmpty { emptyText("Ссылок нет") } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.links.enumerated()), id: \.offset) { _, x in
                        HStack(spacing: 12) {
                            Image(systemName: "link").foregroundStyle(.white).frame(width: 40, height: 40)
                                .background(LinearGradient.vibeCool, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.1.host ?? x.1.absoluteString).font(.body.weight(.medium)).lineLimit(1)
                                Text(x.1.absoluteString).font(.caption).foregroundStyle(Color.vViolet).lineLimit(1)
                            }
                            Spacer()
                            Text(listTime(x.0.ts)).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .contentShape(Rectangle())
                        .onTapGesture { UIApplication.shared.open(x.1) }
                        Divider().padding(.leading, 68).opacity(0.5)
                    }
                }
            }
        }
    }

    private func emptyText(_ t: String) -> some View {
        Text(t).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 30).frame(maxWidth: .infinity)
    }
}
