import SwiftUI

struct ServiceView: View {
    @ObservedObject var svc = Service.shared
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationView {
            ZStack {
                Aurora()
                if svc.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bell.badge").font(.system(size: 44)).foregroundStyle(LinearGradient.vibe)
                        Text("Пока ничего нового").font(.headline)
                        Text("Здесь появятся запросы входа и ответы по заявкам").font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(svc.items.reversed()) { it in ItemCard(item: it) }
                        }.padding(16)
                    }
                }
            }
            .navigationTitle("Сервис")
        }
        .navigationViewStyle(.stack)
    }
}

private struct ItemCard: View {
    let item: Service.Item
    @ObservedObject var svc = Service.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(LinearGradient.vibe)
                Text(item.title).font(.headline)
                Spacer()
                Text(listTime(item.ts)).font(.caption).foregroundStyle(.secondary)
            }
            if !item.body.isEmpty { Text(item.body).font(.subheadline).foregroundStyle(.secondary) }
            HStack {
                switch item.kind {
                case .approval:
                    pill("Разрешить", .vViolet) { await svc.approve(item, ok: true) }
                    pill("Отклонить", .gray) { await svc.approve(item, ok: false) }
                case .notice:
                    pill("Понятно", .vViolet) { await svc.dismiss(item) }
                case .verify:
                    if item.raw.s("stage") == "mod" {
                        pill("Передать админам", .vViolet) { await svc.forward(item) }
                        pill("Отклонить", .gray) { await svc.decide(item, ok: false) }
                    } else {
                        pill("Выдать галочку", .vViolet) { await svc.decide(item, ok: true) }
                        pill("Отклонить", .gray) { await svc.decide(item, ok: false) }
                    }
                }
            }
        }
        .padding(14)
        .glass(22)
    }

    private var icon: String {
        switch item.kind {
        case .approval: return "iphone.and.arrow.forward"
        case .notice: return "checkmark.seal"
        case .verify: return "person.badge.shield.checkmark"
        }
    }

    private func pill(_ t: String, _ c: Color, _ a: @escaping () async -> Void) -> some View {
        Button { Task { await a() } } label: {
            Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(c.opacity(0.85), in: Capsule()).foregroundStyle(.white)
        }.buttonStyle(.plain)
    }
}

/// Заявка на галочку (аккаунт или свой канал).
struct VerifyRequestView: View {
    @EnvironmentObject var store: Store
    @State private var target = ""
    @State private var reason = ""
    @State private var msg = ""
    @State private var busy = false

    private var mine: [(String, String)] {
        store.chats.compactMap { (k, c) in
            c.s("type") == "channel" && c.s("owner") == Api.shared.uid && !c.b("verified") ? (k, store.title(c)) : nil
        }.sorted { $0.1 < $1.1 }
    }
    private var accountDone: Bool { store.me.b("verified") }
    private var isCh: Bool { target.hasPrefix("c_") }

    var body: some View {
        Form {
            if accountDone && mine.isEmpty {
                Section { Label("У аккаунта уже есть галочка", systemImage: "checkmark.seal.fill").foregroundStyle(.tint) }
            } else {
                Section("Что верифицировать") {
                    Picker("Объект", selection: $target) {
                        if !accountDone { Text("Мой аккаунт").tag("u_\(Api.shared.uid)") }
                        ForEach(mine, id: \.0) { Text("Канал «\($0.1)»").tag("c_\($0.0)") }
                    }
                }
                Section("Требования") {
                    ForEach(isCh ? kVerifyChannel : kVerifyAccount, id: \.self) { r in
                        Label(r, systemImage: "checkmark.circle").font(.subheadline)
                    }
                    Text("Заявку сначала проверяет модератор, затем решают админы.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Почему нужна галочка") {
                    ZStack(alignment: .topLeading) {
                        if reason.isEmpty {
                            Text("Расскажите несколько слов").foregroundColor(Color(.placeholderText))
                                .padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                        }
                        TextEditor(text: $reason).frame(minHeight: 84, maxHeight: 140)
                    }
                }
                Button {
                    Task { await send() }
                } label: { HStack { if busy { ProgressView() }; Text("Соответствую, отправить").bold() } }
                    .disabled(busy || reason.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !msg.isEmpty { Text(msg).font(.footnote) }
        }
        .navigationTitle("Верификация")
        .onAppear { if target.isEmpty { target = accountDone ? (mine.first.map { "c_\($0.0)" } ?? "") : "u_\(Api.shared.uid)" } }
    }

    func send() async {
        busy = true
        defer { busy = false }
        let name = isCh ? (store.chats[String(target.dropFirst(2))].map { store.title($0) } ?? "") : ""
        do {
            try await Service.shared.submit(target: target, channelTitle: name,
                                            reason: reason.trimmingCharacters(in: .whitespaces))
            msg = "Заявка отправлена администратору"
            reason = ""
        } catch { msg = error.localizedDescription }
    }
}
