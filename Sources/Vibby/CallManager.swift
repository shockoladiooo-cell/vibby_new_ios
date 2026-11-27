import AVFoundation
import CallKit
import Foundation
import SwiftUI

enum CallPhase { case idle, dialing, incoming, connecting, active, ended }

// MARK: - История звонков (локально, как на Android/ПК)

struct CallEntry: Codable, Identifiable, Equatable {
    var id: String
    var chat: String
    var uid: String
    var name: String
    var out: Bool
    var res: String   // ended / missed / declined / cancelled / busy
    var ts: Int
    var dur: Int
}

@MainActor
final class CallLog: ObservableObject {
    static let shared = CallLog()
    @Published private(set) var items: [CallEntry] = []
    private var loadedFor = ""
    private var key: String { "calllog_\(Api.shared.uid)" }

    func reload() {
        let u = Api.shared.uid
        if loadedFor == u { return }
        loadedFor = u
        items = []
        guard !u.isEmpty, let d = UserDefaults.standard.data(forKey: key),
              let l = try? JSONDecoder().decode([CallEntry].self, from: d) else { return }
        items = l.sorted { $0.ts > $1.ts }
    }

    private func save() {
        guard !Api.shared.uid.isEmpty, let d = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }

    func add(_ e: CallEntry) {
        reload()
        items.removeAll { $0.id == e.id }
        items.insert(e, at: 0)
        items.sort { $0.ts > $1.ts }
        if items.count > 300 { items = Array(items.prefix(300)) }
        save()
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    func clear() {
        items = []
        save()
    }
}

// MARK: - Мелодии

enum Ringtones {
    static let all: [(id: String, title: String)] = [
        ("vibby", "Vibby"), ("classic", "Классика"), ("soft", "Мягкая"), ("marimba", "Маримба"),
    ]
    static var selected: String {
        let v = UserDefaults.standard.string(forKey: "call_ringtone") ?? "vibby"
        return all.contains { $0.id == v } ? v : "vibby"
    }
}

// MARK: - Менеджер звонков

/// Аудиозвонки WebRTC. Протокол совпадает с Android/ПК-версией (calls/<id>,
/// incomingCalls/<uid>/<id>, callerCandidates/calleeCandidates), поэтому
/// iPhone звонит и принимает звонки от остальных платформ.
@MainActor
final class CallManager: NSObject, ObservableObject {
    static let shared = CallManager()

    @Published var phase: CallPhase = .idle
    @Published var status = ""
    @Published var peerName = ""
    @Published var peerUid = ""
    @Published var chatId = ""
    @Published var outgoing = false
    @Published var muted = false
    @Published var speaker = false
    @Published var minimized = false
    @Published var duration = 0
    @Published var alert: String?

    var busy: Bool { phase != .idle && phase != .ended }
    var showFull: Bool { phase != .idle && !minimized }

    private var callId = ""
    private var session = 0
    private var startedAt = 0
    private var connectedAt = 0
    private var engine: RTCEngine?
    private var inWatch: Watch?
    private var callWatch: Watch?
    private var docReady = false
    private var remoteSet = false
    private var answering = false
    private var offer: (type: String, sdp: String)?
    private var seenCand = Set<String>()
    private var pendingRemote: [(String, String?, Int)] = []
    private var pendingLocal: [J] = []
    private var declined = Set<String>()
    private var ignoredChat: [String: Int] = [:]
    private var inboxBusy = false
    private var timeoutTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?
    private var ringback: AVAudioPlayer?
    private var audioActive = false

    private var provider: CXProvider
    private let controller = CXCallController()
    private var uuid: UUID?

    private static func providerConfig() -> CXProviderConfiguration {
        let c = CXProviderConfiguration()
        c.supportsVideo = false
        c.maximumCallsPerCallGroup = 1
        c.supportedHandleTypes = [.generic]
        c.includesCallsInRecents = false
        c.ringtoneSound = "\(Ringtones.selected).wav"
        return c
    }

    private override init() {
        provider = CXProvider(configuration: Self.providerConfig())
        super.init()
        provider.setDelegate(self, queue: nil)
        RTCEngine.setup()
    }

    /// Вызывается после смены мелодии в настройках.
    func applyRingtone() { provider.configuration = Self.providerConfig() }

    // MARK: - Жизненный цикл

    /// Запускает прослушивание входящих. Вызывать после входа в аккаунт.
    func boot() {
        CallLog.shared.reload()
        let uid = Api.shared.uid
        if uid.isEmpty || !RTCEngine.available { return }
        inWatch?.stop()
        inWatch = Watch("incomingCalls/\(uid)") { [weak self] snap in self?.onInbox(snap) }
    }

    /// Приложение снова на экране: переподключаем подписку (SSE мог оборваться).
    func resume() {
        if inWatch != nil { boot() }
    }

    func stop() {
        inWatch?.stop(); inWatch = nil
        callWatch?.stop(); callWatch = nil
        if busy { finish("Звонок завершён", state: "ended", send: true) }
    }

    // MARK: - Исходящий

    func start(chat id: String) {
        guard RTCEngine.available else {
            alert = "Звонки недоступны: в эту сборку не включён WebRTC."
            return
        }
        guard !Api.shared.uid.isEmpty, !busy, let chat = Store.shared.chats[id] else { return }
        guard chat.s("type") == "dm" else { alert = "Аудиозвонки доступны в личных чатах"; return }
        let to = Store.shared.peer(chat)
        guard !to.isEmpty, to != Api.shared.uid else { alert = "Не удалось определить собеседника"; return }
        let name = Store.shared.users[to]?.s("name") ?? ""
        session += 1
        let sid = session
        clearFields()
        outgoing = true
        phase = .dialing
        chatId = id
        peerUid = to
        peerName = name.isEmpty ? Store.shared.title(chat) : name
        status = "Звоним…"
        startedAt = nowMs()
        Task { await self.runOutgoing(sid: sid, chat: id, to: to) }
    }

    private func runOutgoing(sid: Int, chat id: String, to: String) async {
        guard await micGranted() else {
            finish("Нет доступа к микрофону", state: "failed", send: false)
            alert = "Разрешите микрофон: Настройки → Vibby → Микрофон."
            return
        }
        guard sid == session, phase == .dialing else { return }
        requestStartCallKit()
        do {
            let e = try await makeEngine()
            guard sid == session, phase == .dialing else { e.close(); return }
            engine = e
            let off = try await e.createOffer()
            guard sid == session, phase == .dialing else { return }
            callId = "\(id)_\(nowMs())"
            let cid = callId
            let me = Store.shared.me.s("name")
            docReady = true
            try await Api.shared.put("calls/\(cid)", [
                "callId": cid, "chatId": id, "from": Api.shared.uid, "to": to, "kind": "audio",
                "state": "ringing", "createdAt": startedAt, "updatedAt": nowMs(), "fromName": me,
                "offer": ["type": off.type, "sdp": off.sdp],
            ] as J)
            flushLocal()
            watchCall(cid)
            Task {
                try? await Api.shared.put("incomingCalls/\(to)/\(cid)", [
                    "callId": cid, "chatId": id, "from": Api.shared.uid, "fromName": me,
                    "kind": "audio", "createdAt": self.startedAt,
                ] as J)
            }
            timeout(50) { self.finish("Нет ответа", state: "missed", send: true) }
            Task {
                await Api.shared.pushMessage(chat: id, uids: [to],
                    title: me.isEmpty ? "Vibby" : me, body: "Входящий аудиозвонок", call: true, callId: cid)
            }
        } catch {
            guard sid == session else { return }
            finish("Не удалось начать звонок", state: "failed", send: false)
        }
    }

    // MARK: - Входящий

    private func ts(_ v: J) -> Int { v.i("createdAt") }

    private func onInbox(_ snap: Any?) {
        guard let data = snap as? J else { return }
        let now = nowMs()
        var entries: [(String, J)] = []
        for (k, v) in data { if let m = v as? J { entries.append((k, m)) } }
        entries.sort { ts($0.1) > ts($1.1) }
        for (k, v) in entries {
            let t = ts(v), chat = v.s("chatId")
            if t <= 0 || now - t > 90_000 || (!chat.isEmpty && (ignoredChat[chat] ?? 0) >= t) { removeInbox(k) }
        }
        if busy {
            for (k, v) in entries {
                let cid = v.s("callId")
                if cid.isEmpty || cid == callId || now - ts(v) > 60_000 || !declined.insert(cid).inserted { continue }
                Task { try? await Api.shared.patch("calls/\(cid)", ["state": "busy", "updatedAt": now]) }
                removeInbox(k)
                logIncomingMissed(cid, v)
            }
            return
        }
        if inboxBusy { return }
        inboxBusy = true
        Task { [self] in
            defer { inboxBusy = false }
            for (k, v) in entries {
                let cid = v.s("callId"), chat = v.s("chatId"), t = ts(v)
                if cid.isEmpty || chat.isEmpty || nowMs() - t > 60_000 || (ignoredChat[chat] ?? 0) >= t {
                    removeInbox(k); continue
                }
                let d = (try? await Api.shared.get("calls/\(cid)")) as? J
                if busy { break }
                guard let d, d.s("state") == "ringing", d.s("to") == Api.shared.uid, nowMs() - t < 60_000 else {
                    removeInbox(k); continue
                }
                beginIncoming(d, v)
                break
            }
        }
    }

    private func beginIncoming(_ d: J, _ v: J) {
        session += 1
        let sid = session
        clearFields()
        let o = d.d("offer")
        offer = (o.s("type").isEmpty ? "offer" : o.s("type"), o.s("sdp"))
        outgoing = false
        phase = .incoming
        callId = d.s("callId")
        chatId = d.s("chatId")
        peerUid = d.s("from")
        let n = Store.shared.users[peerUid]?.s("name") ?? ""
        peerName = n.isEmpty ? (v.s("fromName").isEmpty ? d.s("fromName") : v.s("fromName")) : n
        startedAt = ts(v) > 0 ? ts(v) : nowMs()
        status = "Входящий аудиозвонок"
        minimized = false
        watchCall(callId)
        reportIncomingCallKit()
        timeout(45) { self.finish("Пропущенный звонок", state: "missed", send: true) }
        _ = sid
    }

    /// Нажали «Ответить» (в приложении или на экране CallKit).
    func answer() {
        guard phase == .incoming else { return }
        if let u = uuid {
            controller.request(CXTransaction(action: CXAnswerCallAction(call: u))) { [weak self] err in
                if err != nil { Task { @MainActor in self?.doAccept() } }
            }
        } else {
            doAccept()
        }
    }

    private func doAccept() {
        guard phase == .incoming else { return }
        let sid = session
        phase = .connecting
        status = "Соединение…"
        minimized = false
        timeoutTask?.cancel()
        Task {
            guard await micGranted() else {
                self.finish("Нет доступа к микрофону", state: "declined", send: true)
                self.alert = "Разрешите микрофон: Настройки → Vibby → Микрофон."
                return
            }
            do {
                self.configureAudioSession()
                let e = try await self.makeEngine()
                guard sid == self.session, self.phase == .connecting else { e.close(); return }
                self.engine = e
                guard let off = self.offer, !off.sdp.isEmpty else { throw RTCErr.failed }
                try await e.setRemote(type: off.type, sdp: off.sdp)
                self.remoteSet = true
                self.flushRemote()
                let ans = try await e.createAnswer()
                try await Api.shared.patch("calls/\(self.callId)", [
                    "state": "accepted", "acceptedAt": nowMs(), "updatedAt": nowMs(),
                    "answer": ["type": ans.type, "sdp": ans.sdp],
                ] as J)
                self.docReady = true
                self.flushLocal()
                self.clearInbox()
                self.connectGuard()
            } catch {
                guard sid == self.session else { return }
                self.finish("Не удалось принять звонок", state: "failed", send: true)
            }
        }
    }

    /// «Отклонить» / «Завершить»: через CallKit, чтобы системный экран закрылся.
    func end() {
        guard busy else { return }
        if let u = uuid {
            controller.request(CXTransaction(action: CXEndCallAction(call: u))) { [weak self] err in
                if err != nil { Task { @MainActor in self?.doHangup() } }
            }
        } else {
            doHangup()
        }
    }

    private func doHangup() {
        guard busy else { return }
        switch phase {
        case .dialing:
            finish("Звонок отменён", state: "cancelled", send: true)
        case .incoming:
            ignoredChat[chatId] = startedAt
            finish("Вы отклонили звонок", state: "declined", send: true)
        default:
            finish("Звонок завершён", state: "ended", send: true)
        }
    }

    func toggleMute() {
        let m = !muted
        if let u = uuid {
            controller.request(CXTransaction(action: CXSetMutedCallAction(call: u, muted: m))) { [weak self] err in
                if err != nil { Task { @MainActor in self?.setMuted(m) } }
            }
        } else {
            setMuted(m)
        }
    }

    fileprivate func setMuted(_ m: Bool) {
        muted = m
        engine?.setMuted(m)
    }

    func toggleSpeaker() {
        speaker.toggle()
        applySpeaker()
    }

    private func applySpeaker() {
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .speaker : .none)
    }

    // MARK: - Сигналинг

    private func watchCall(_ cid: String) {
        callWatch?.stop()
        callWatch = Watch("calls/\(cid)") { [weak self] snap in self?.onCallDoc(snap) }
    }

    private func onCallDoc(_ snap: Any?) {
        guard let d = snap as? J, phase != .idle, phase != .ended else { return }
        let st = d.s("state")
        if ["ended", "declined", "missed", "cancelled", "failed", "busy"].contains(st) {
            let why: String
            switch st {
            case "declined": why = outgoing ? "Звонок отклонён" : "Вы отклонили звонок"
            case "missed": why = outgoing ? "Нет ответа" : "Пропущенный звонок"
            case "busy": why = "Абонент занят"
            case "cancelled": why = outgoing ? "Звонок отменён" : "Пропущенный звонок"
            case "failed": why = "Не удалось соединиться"
            default: why = outgoing ? "Звонок завершён" : "Собеседник завершил звонок"
            }
            finish(why, state: st, send: false)
            return
        }
        addRemoteCandidates(outgoing ? d.d("calleeCandidates") : d.d("callerCandidates"))
        if outgoing, st == "accepted" {
            if phase == .dialing { phase = .connecting; status = "Соединение…"; stopRingback() }
            if !remoteSet, !answering {
                let a = d.d("answer")
                let sdp = a.s("sdp")
                if !sdp.isEmpty {
                    answering = true
                    let type = a.s("type").isEmpty ? "answer" : a.s("type")
                    Task {
                        defer { self.answering = false }
                        do {
                            try await self.engine?.setRemote(type: type, sdp: sdp)
                            self.remoteSet = true
                            self.flushRemote()
                            self.connectGuard()
                        } catch {
                            if self.phase == .connecting { self.finish("Не удалось соединиться", state: "failed", send: true) }
                        }
                    }
                }
            }
        }
    }

    private func addRemoteCandidates(_ raw: J) {
        for (_, v) in raw {
            guard let m = v as? J else { continue }
            let c = m.s("c")
            if c.isEmpty { continue }
            let mid: String? = m["m"] is NSNull ? nil : m.s("m")
            let idx = m.i("i")
            if !seenCand.insert("\(c)|\(mid ?? "")|\(idx)").inserted { continue }
            if remoteSet, let e = engine { e.addRemoteCandidate(c, mid: mid, index: idx) }
            else { pendingRemote.append((c, mid, idx)) }
        }
    }

    private func flushRemote() {
        guard let e = engine else { return }
        for (c, m, i) in pendingRemote { e.addRemoteCandidate(c, mid: m, index: i) }
        pendingRemote = []
    }

    private func flushLocal() {
        let l = pendingLocal
        pendingLocal = []
        for c in l { writeCandidate(c) }
    }

    private func writeCandidate(_ c: J) {
        guard !callId.isEmpty else { return }
        let side = outgoing ? "callerCandidates" : "calleeCandidates"
        let cid = callId
        Task { try? await Api.shared.put("calls/\(cid)/\(side)/\(Api.nid())", c) }
    }

    private func makeEngine() async throws -> RTCEngine {
        var servers = [IceServer(urls: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"])]
        if let t = (try? await Api.shared.get("config/turn")) as? J {
            let urls: [String]
            if let a = t["urls"] as? [String] { urls = a } else if let s = t["urls"] as? String { urls = [s] } else { urls = [] }
            if !urls.isEmpty {
                servers.append(IceServer(urls: urls, user: t["username"] as? String, credential: t["credential"] as? String))
            }
        }
        let e = try RTCEngine(servers: servers)
        e.onCandidate = { [weak self] c, m, i in
            Task { @MainActor in
                guard let self else { return }
                var j: J = ["c": c, "i": i]
                j["m"] = m ?? NSNull()
                if self.docReady && !self.callId.isEmpty { self.writeCandidate(j) } else { self.pendingLocal.append(j) }
            }
        }
        e.onConnected = { [weak self] in Task { @MainActor in self?.connected() } }
        e.onFailed = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .connecting || self.phase == .active else { return }
                self.finish("Соединение прервано", state: "failed", send: true)
            }
        }
        e.onDisconnected = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .active else { return }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if self.phase == .active, self.engine === e {
                    self.finish("Соединение прервано", state: "failed", send: true)
                }
            }
        }
        e.setMuted(muted)
        return e
    }

    private func connected() {
        guard phase == .connecting || phase == .dialing else { return }
        timeoutTask?.cancel()
        if connectedAt <= 0 { connectedAt = nowMs() }
        phase = .active
        status = "Аудиозвонок"
        stopRingback()
        if let u = uuid { provider.reportOutgoingCall(with: u, connectedAt: nil) }
        applySpeaker()
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.connectedAt > 0 { self.duration = max(0, (nowMs() - self.connectedAt) / 1000) }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func connectGuard() {
        timeoutTask?.cancel()
        let sid = session
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard let self, !Task.isCancelled, sid == self.session, self.phase == .connecting else { return }
            self.finish("Не удалось соединиться", state: "failed", send: true)
        }
    }

    private func timeout(_ sec: Int, _ f: @escaping @MainActor () -> Void) {
        timeoutTask?.cancel()
        let sid = session
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(sec) * 1_000_000_000)
            guard let self, !Task.isCancelled, sid == self.session,
                  self.phase == .dialing || self.phase == .incoming else { return }
            f()
        }
    }

    // MARK: - Завершение

    private func finish(_ reason: String, state: String, send: Bool) {
        guard busy else { return }
        let cid = callId, chat = chatId, uid = peerUid, name = peerName, out = outgoing
        let wasConnected = connectedAt > 0
        let talked = wasConnected ? max(0, (nowMs() - connectedAt) / 1000) : 0
        let started = startedAt
        let sid = session
        timeoutTask?.cancel(); tickTask?.cancel()
        phase = .ended
        status = reason
        minimized = false
        stopRingback()
        if send && !cid.isEmpty {
            let me = Api.shared.uid
            Task {
                try? await Api.shared.patch("calls/\(cid)", [
                    "state": state, "endedAt": nowMs(), "updatedAt": nowMs(), "endedBy": me,
                ] as J)
            }
            if out { Task { _ = try? await Api.shared.del("incomingCalls/\(uid)/\(cid)") } }
        }
        clearInbox()
        callWatch?.stop(); callWatch = nil
        engine?.close(); engine = nil
        if let u = uuid {
            uuid = nil
            let r: CXCallEndedReason = (wasConnected || state == "declined" || state == "cancelled") ? .remoteEnded
                : (state == "failed" ? .failed : .unanswered)
            provider.reportCall(with: u, endedAt: nil, reason: r)
        }
        record(cid: cid, chat: chat, uid: uid, name: name, out: out, state: state,
               connected: wasConnected, dur: talked, started: started)
        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard let self, !Task.isCancelled, sid == self.session, self.phase == .ended else { return }
            self.phase = .idle
            self.clearFields()
        }
    }

    /// История + сообщение «Аудиозвонок, N мин» в чате (пишет только звонящий).
    private func record(cid: String, chat: String, uid: String, name: String, out: Bool,
                        state: String, connected: Bool, dur: Int, started: Int) {
        if cid.isEmpty || uid.isEmpty { return }
        var res = connected ? "ended" : state
        if !out && res == "cancelled" { res = "missed" }
        if res == "ended" && !connected { return }
        if res == "failed" { return }
        CallLog.shared.add(CallEntry(id: cid, chat: chat, uid: uid, name: name, out: out, res: res,
                                     ts: started > 0 ? started : nowMs(), dur: dur))
        guard out, !chat.isEmpty else { return }
        let content: J = ["t": "call", "res": res, "dur": dur, "cf": Api.shared.uid,
                          "d": callTitle(res, out: true, dur: dur)]
        Task { try? await ChatModel(id: chat).send(content, key: "call_\(cid)", notify: false) }
    }

    private func logIncomingMissed(_ cid: String, _ v: J) {
        let uid = v.s("from")
        let n = Store.shared.users[uid]?.s("name") ?? v.s("fromName")
        CallLog.shared.add(CallEntry(id: cid, chat: v.s("chatId"), uid: uid, name: n, out: false,
                                     res: "missed", ts: ts(v) > 0 ? ts(v) : nowMs(), dur: 0))
    }

    private func removeInbox(_ k: String) {
        let uid = Api.shared.uid
        if uid.isEmpty { return }
        Task { _ = try? await Api.shared.del("incomingCalls/\(uid)/\(k)") }
    }

    private func clearInbox() {
        if !callId.isEmpty && !outgoing { removeInbox(callId) }
    }

    private func clearFields() {
        callId = ""; peerUid = ""; peerName = ""; chatId = ""; outgoing = false
        muted = false; speaker = false; duration = 0; connectedAt = 0; startedAt = 0
        docReady = false; remoteSet = false; answering = false; offer = nil
        seenCand = []; pendingRemote = []; pendingLocal = []
        uuid = nil; status = ""; minimized = false
        engine?.close(); engine = nil
        callWatch?.stop(); callWatch = nil
    }

    // MARK: - Звук / микрофон

    private func micGranted() async -> Bool {
        await requestMicPermission()
    }

    private func configureAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
    }

    private func startRingback() {
        guard outgoing, phase == .dialing, ringback == nil,
              let url = Bundle.main.url(forResource: "ringback", withExtension: "wav") else { return }
        ringback = try? AVAudioPlayer(contentsOf: url)
        ringback?.numberOfLoops = -1
        ringback?.volume = 0.6
        ringback?.play()
    }

    private func stopRingback() {
        ringback?.stop()
        ringback = nil
    }

    // MARK: - CallKit

    private func requestStartCallKit() {
        let u = UUID()
        uuid = u
        let a = CXStartCallAction(call: u, handle: CXHandle(type: .generic, value: peerUid))
        a.contactIdentifier = peerName
        a.isVideo = false
        controller.request(CXTransaction(action: a)) { [weak self] err in
            guard err != nil else { return }
            Task { @MainActor in
                // CallKit недоступен — работаем без системного экрана.
                guard let self else { return }
                self.uuid = nil
                self.configureAudioSession()
                try? AVAudioSession.sharedInstance().setActive(true)
                RTCEngine.audioDidActivate(AVAudioSession.sharedInstance())
                self.startRingback()
            }
        }
    }

    private func reportIncomingCallKit() {
        let u = UUID()
        uuid = u
        let upd = CXCallUpdate()
        upd.remoteHandle = CXHandle(type: .generic, value: peerUid)
        upd.localizedCallerName = peerName
        upd.hasVideo = false
        upd.supportsHolding = false
        upd.supportsGrouping = false
        upd.supportsUngrouping = false
        upd.supportsDTMF = false
        provider.reportNewIncomingCall(with: u, update: upd) { [weak self] err in
            if err != nil { Task { @MainActor in self?.uuid = nil } }
        }
    }
}

extension CallManager: CXProviderDelegate {
    nonisolated func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor in
            self.uuid = nil
            if self.busy { self.finish("Звонок завершён", state: "ended", send: true) }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        Task { @MainActor in
            self.configureAudioSession()
            provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: nil)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        Task { @MainActor in
            self.doAccept()
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Task { @MainActor in
            // Системный экран уже закрыт — повторно CallKit не уведомляем.
            self.uuid = nil
            self.doHangup()
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Task { @MainActor in
            self.setMuted(action.isMuted)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        RTCEngine.audioDidActivate(audioSession)
        Task { @MainActor in
            self.audioActive = true
            self.startRingback()
            self.applySpeaker()
        }
    }

    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        RTCEngine.audioDidDeactivate(audioSession)
        Task { @MainActor in
            self.audioActive = false
            self.stopRingback()
        }
    }
}
