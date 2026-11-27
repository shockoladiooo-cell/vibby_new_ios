import Foundation
import SwiftUI

/// Служебные уведомления: подтверждение входа с другого устройства,
/// результаты заявок на галочку и (для модераторов/админов) входящие заявки.
@MainActor
final class Service: ObservableObject {
    static let shared = Service()

    enum Kind { case approval, notice, verify }

    struct Item: Identifiable {
        let id: String
        let kind: Kind
        let title: String
        let body: String
        let ts: Int
        let raw: J
        let key: String
    }

    @Published var items: [Item] = []
    private var apr: [Item] = [], nts: [Item] = [], vrq: [Item] = []
    private var watches: [Watch] = []
    private var vr: Watch?
    private var started = ""
    private var role = ""

    func start() {
        let uid = Api.shared.uid
        if started == uid { return }
        stop()
        started = uid
        watches = [
            Watch("approvals/\(uid)") { [weak self] snap in self?.onApprovals(snap) },
            Watch("notices/\(uid)") { [weak self] snap in self?.onNotices(snap) },
        ]
        setRole(Store.shared.role)
    }

    func stop() {
        watches.forEach { $0.stop() }
        watches = []
        vr?.stop()
        vr = nil
        started = ""
        role = ""
        apr = []; nts = []; vrq = []
        items = []
    }

    func setRole(_ r: String) {
        if started.isEmpty { return }
        role = r
        vr?.stop()
        vr = nil
        vrq = []
        if !r.isEmpty {
            vr = Watch("verificationRequests") { [weak self] snap in self?.onVerify(snap) }
        }
        merge()
    }

    private func merge() {
        items = (apr + nts + vrq).sorted { $0.ts < $1.ts }
    }

    private func onApprovals(_ snap: Any?) {
        let m = (snap as? J) ?? [:]
        let me = Api.shared.did
        apr = m.compactMap { (d, v) -> Item? in
            guard let a = v as? J, d != me, a.s("status") == "wait" else { return nil }
            return Item(id: "a\(d)", kind: .approval, title: "Новое устройство просит вход",
                        body: a.s("name"), ts: a.i("ts"), raw: a, key: d)
        }
        merge()
    }

    private func onNotices(_ snap: Any?) {
        let m = (snap as? J) ?? [:]
        nts = m.compactMap { (k, v) -> Item? in
            guard let a = v as? J else { return nil }
            return Item(id: "n\(k)", kind: .notice, title: a.s("text"), body: a.s("body"), ts: a.i("ts"), raw: a, key: k)
        }
        merge()
    }

    private func onVerify(_ snap: Any?) {
        let m = (snap as? J) ?? [:]
        vrq = m.compactMap { (k, v) -> Item? in
            guard let a = v as? J else { return nil }
            let stage = a.s("stage") == "mod" ? "mod" : "adm"
            let vis = role == "own" || (role == "adm" && stage == "adm") || (role == "mod" && stage == "mod")
            if !vis { return nil }
            let ch = a.s("kind") == "channel"
            let who = a.s("name") + (a.s("login").isEmpty ? "" : " (@\(a.s("login")))")
            return Item(id: "v\(k)", kind: .verify,
                        title: ch ? "Заявка на галочку для канала «\(a.s("title"))»" : "Заявка на галочку для аккаунта",
                        body: (stage == "mod" ? "Этап: проверка модератором\n" : "") + "От: \(who)\n\n\(a.s("reason"))",
                        ts: a.i("ts"), raw: a.merging(["stage": stage]) { _, n in n }, key: k)
        }
        merge()
    }

    // MARK: - Действия

    func approve(_ it: Item, ok: Bool) async {
        let uid = Api.shared.uid
        try? await Api.shared.put("approvals/\(uid)/\(it.key)/status", ok ? "ok" : "no")
    }

    func dismiss(_ it: Item) async {
        let uid = Api.shared.uid
        nts.removeAll { $0.id == it.id }
        merge()
        _ = try? await Api.shared.del("notices/\(uid)/\(it.key)")
    }

    func forward(_ it: Item) async {
        try? await Api.shared.patch("verificationRequests/\(it.key)", ["stage": "adm"])
    }

    func decide(_ it: Item, ok: Bool) async {
        let a = it.raw
        let target = a.s("target"), to = a.s("uid")
        let ch = a.s("kind") == "channel"
        let what = ch ? "канала «\(a.s("title"))»" : "аккаунта"
        var upd: [String: Any?] = [
            "verificationRequests/\(it.key)": nil,
            "notices/\(to)/\(Api.nid())": [
                "ts": SV,
                "text": ok ? "Галочка выдана" : "Заявка отклонена",
                "body": ok ? "Верификация \(what) подтверждена."
                           : "Верификация \(what) не подтверждена. Вы можете подать заявку позже.",
            ] as J,
        ]
        if ok { upd[ch ? "chats/\(target)/verified" : "users/\(target)/verified"] = true }
        try? await Api.shared.update(upd)
    }

    /// Подача заявки: те же поля, что в pages.dart (_requestVerify).
    func submit(target: String, channelTitle: String, reason: String) async throws {
        let api = Api.shared
        let isCh = target.hasPrefix("c_")
        if (try await api.get("verificationRequests/\(target)")) is J {
            throw VErr(msg: "Заявка уже отправлена, ждите ответа")
        }
        let roles = (try? await api.get("roles")) as? J ?? [:]
        let hasMods = roles.values.contains { ($0 as? String) == "mod" }
        let me = Store.shared.me
        try await api.put("verificationRequests/\(target)", [
            "kind": isCh ? "channel" : "user",
            "uid": api.uid,
            "target": isCh ? String(target.dropFirst(2)) : api.uid,
            "title": channelTitle,
            "name": me.s("name"),
            "login": me.s("login"),
            "reason": reason,
            "stage": hasMods ? "mod" : "adm",
            "ts": SV,
        ] as J)
    }
}

let kVerifyAccount = [
    "Настоящее имя или известный псевдоним и фото профиля",
    "Заполнено поле «О себе»",
    "Аккаунт не используется для спама, рекламы и обмана",
    "Вы известный автор, блогер, проект или представитель организации",
]
let kVerifyChannel = [
    "У канала есть аватарка, описание и юзернейм",
    "В канале есть регулярные публикации",
    "Канал принадлежит вам и не копирует чужой контент",
    "Канал официальный или известный (автор, проект, организация)",
]
