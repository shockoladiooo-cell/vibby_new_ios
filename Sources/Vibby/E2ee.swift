import Foundation
import CryptoKit
import CommonCrypto

struct Sealed {
    let env: J
    let preview: String?
}

/// Ключ X25519 с его открытой частью и seed.
struct EKey {
    let priv: Curve25519.KeyAgreement.PrivateKey
    let pub: String
    let seed: String

    init?(seed s: String) {
        guard let d = Data(base64Encoded: s), d.count == 32,
              let k = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: d) else { return nil }
        priv = k
        pub = k.publicKey.rawRepresentation.base64EncodedString()
        seed = s
    }

    init() {
        let k = Curve25519.KeyAgreement.PrivateKey()
        priv = k
        pub = k.publicKey.rawRepresentation.base64EncodedString()
        seed = k.rawRepresentation.base64EncodedString()
    }
}

/// Сквозное шифрование (v2: ключ аккаунта + зашифрованный паролем сейф).
/// Бинарно совместимо с lib/e2ee.dart.
///
/// У аккаунта один ключ X25519 (`users/<uid>/keys/ik`). Закрытая часть лежит
/// в сейфе `vaults/<uid>` (PBKDF2-SHA256 от пароля → AES-256-GCM), поэтому
/// после входа с паролем на любом устройстве доступна вся переписка.
/// Прежние ключи устройств переносятся в сейф — старые сообщения тоже читаются.
/// Формат конверта прежний: {v:1,u,f,n,c,m,k:{uid:{did:box}}}; новые клиенты
/// подписываются `f:"ik"`, и для старых клиентов `ik` — просто ещё одно устройство.
@MainActor
final class E2ee {
    static let shared = E2ee()
    static let prefix = "vibby1:"
    static let ikId = "ik"
    static let vaultIter = 100_000
    static let changed = Notification.Name("vibby.e2ee.changed")

    private var ik: EKey?
    private var dev: EKey?
    private var old: [String: EKey] = [:]
    private var vk: Data?
    private var vSalt = ""
    private var vIter = E2ee.vaultIter
    private var pendingPass: String?

    private(set) var ready = false
    private(set) var lastError: String?
    private(set) var lastSkip: String?
    /// "none" | "synced" | "needPassword" | "wrongPassword"
    private(set) var sync = "none"
    private var booting: Task<Void, Never>?
    private var bootUid = ""

    private var peerAt: [String: Date] = [:]
    private var peerCache: [String: [String: String]] = [:]
    private var mergedCache: [String: Set<String>] = [:]

    nonisolated static func isEnvelope(_ s: String) -> Bool { s.hasPrefix("vibby1:") }

    var synced: Bool { ik != nil }
    var needsPassword: Bool { sync == "needPassword" || sync == "wrongPassword" }
    var pubB64: String { ik?.pub ?? dev?.pub ?? "" }
    var seedB64: String { ik?.seed ?? dev?.seed ?? "" }

    private func notify() { NotificationCenter.default.post(name: E2ee.changed, object: nil) }

    /// Пароль, с которым только что вошли: нужен, чтобы открыть сейф.
    func rememberPassword(_ p: String) {
        pendingPass = p
        booting = nil
    }

    func boot() async {
        let api = Api.shared
        if bootUid != api.uid || booting == nil {
            bootUid = api.uid
            booting = Task { await self.doBoot() }
        }
        await booting?.value
    }

    private func k(_ n: String) -> String { "e2ee_\(n)_\(Api.shared.uid)" }

    private func doBoot() async {
        ready = false
        lastError = nil
        ik = nil; dev = nil; old = [:]; vk = nil; sync = "none"
        let api = Api.shared
        let uid = api.uid, did = api.did
        if uid.isEmpty || did.isEmpty { return }
        if let s = Secrets.get(k("ik")) { ik = EKey(seed: s) }
        if let s = Secrets.get(k("old")), let d = s.data(using: .utf8),
           let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: String] {
            for (key, v) in m { if let e = EKey(seed: v) { old[key] = e } }
        }
        if let s = Secrets.get(k("vk")), let d = Data(base64Encoded: s) {
            vk = d
            vSalt = Secrets.get(k("vs")) ?? ""
            vIter = Int(Secrets.get(k("vi")) ?? "") ?? E2ee.vaultIter
        }
        if let s = Secrets.get("e2ee_seed_\(uid)") { dev = EKey(seed: s) }

        var remoteIk = ""
        do {
            remoteIk = (try await api.get("users/\(uid)/keys/\(E2ee.ikId)") as? String) ?? ""
        } catch { lastError = "\(error)" }

        if let cur = ik, !remoteIk.isEmpty, remoteIk != cur.pub {
            old["ik-\(cur.pub.prefix(8))"] = cur
            ik = nil
            saveLocal()
        }

        do {
            if let cur = ik {
                if remoteIk.isEmpty { try await api.put("users/\(uid)/keys/\(E2ee.ikId)", cur.pub) }
                await absorbDeviceKey()
                sync = "synced"
                ready = true
            } else {
                if let p = pendingPass {
                    let r = await doUnlock(p, verified: true)
                    if r == "ok" { pendingPass = nil; notify(); return }
                }
                if sync != "wrongPassword" { sync = "needPassword" }
                if dev == nil {
                    let n = EKey()
                    Secrets.set(n.seed, "e2ee_seed_\(uid)")
                    dev = n
                }
                try await api.put("users/\(uid)/keys/\(did)", dev!.pub)
                ready = true
            }
        } catch {
            lastError = "\(error)"
            ready = ik != nil || dev != nil
        }
        peerCache[uid] = nil
        peerAt[uid] = nil
        notify()
    }

    private func saveLocal() {
        if let ik { Secrets.set(ik.seed, k("ik")) } else { Secrets.remove(k("ik")) }
        var m: [String: String] = [:]
        for (key, v) in old { m[key] = v.seed }
        if let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) {
            Secrets.set(s, k("old"))
        }
        if let vk {
            Secrets.set(vk.base64EncodedString(), k("vk"))
            Secrets.set(vSalt, k("vs"))
            Secrets.set(String(vIter), k("vi"))
        }
    }

    /// Старый ключ этого устройства — в сейф (чтобы его сообщения читались везде).
    private func absorbDeviceKey() async {
        guard let d = dev else { return }
        let api = Api.shared
        if !old.values.contains(where: { $0.pub == d.pub }) {
            old[api.did] = d
            saveLocal()
            await uploadVault()
        }
        try? await api.put("users/\(api.uid)/merged/\(api.did)", true)
    }

    nonisolated static func pbkdf2(_ pass: String, salt: Data, iter: Int) -> Data? {
        let pw = Array(pass.utf8)
        if pw.isEmpty { return nil }
        let sl = [UInt8](salt)
        var out = [UInt8](repeating: 0, count: 32)
        let outCount = out.count
        let st: Int32 = pw.withUnsafeBufferPointer { pp in
            pp.baseAddress!.withMemoryRebound(to: CChar.self, capacity: pw.count) { cp in
                sl.withUnsafeBufferPointer { sp in
                    out.withUnsafeMutableBufferPointer { op in
                        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), cp, pw.count,
                                             sp.baseAddress, sl.count,
                                             CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                             UInt32(iter), op.baseAddress, outCount)
                    }
                }
            }
        }
        return st == 0 ? Data(out) : nil
    }

    private func deriveVaultKey(_ pass: String, salt: Data, iter: Int) async -> Data? {
        await Task.detached { E2ee.pbkdf2(pass, salt: salt, iter: iter) }.value
    }

    private func uploadVault() async {
        guard let vk, let ik else { return }
        let api = Api.shared
        var m: [String: String] = [:]
        for (key, v) in old { m[key] = v.seed }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["ik": ik.seed, "old": m] as J)
            let box = try AES.GCM.seal(body, using: SymmetricKey(data: vk), nonce: AES.GCM.Nonce(data: rand(12)),
                                       authenticating: Data("vibby-vault|\(api.uid)".utf8))
            try await api.put("vaults/\(api.uid)", [
                "v": 1, "s": vSalt, "i": vIter,
                "n": Data(box.nonce).base64EncodedString(),
                "c": box.ciphertext.base64EncodedString(),
                "m": box.tag.base64EncodedString(),
                "ts": nowMs(),
            ] as J)
        } catch {
            lastError = "\(error)"
        }
    }

    /// Проверка пароля без смены текущей сессии.
    private func checkPassword(_ pass: String) async -> Bool {
        let api = Api.shared
        let em = api.mail
        guard !em.isEmpty,
              let url = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=\(Cfg.apiKey)")
        else { return false }
        var rq = URLRequest(url: url)
        rq.httpMethod = "POST"
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rq.httpBody = try? JSONSerialization.data(withJSONObject: ["email": em, "password": pass, "returnSecureToken": false] as J)
        guard let res = try? await api.session.data(for: rq),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let j = (try? JSONSerialization.jsonObject(with: res.0)) as? J else { return false }
        return j.s("localId") == api.uid
    }

    /// Открыть сейф паролем (или создать, если сейфа ещё нет).
    /// Возвращает "ok", "wrong" или текст ошибки.
    func unlock(_ pass: String) async -> String {
        await boot()
        let r = await doUnlock(pass, verified: false)
        notify()
        return r
    }

    private func doUnlock(_ pass: String, verified: Bool) async -> String {
        let api = Api.shared
        let uid = api.uid
        do {
            let v = try await api.get("vaults/\(uid)") as? J
            if let v, !v.s("c").isEmpty {
                guard let salt = Data(base64Encoded: v.s("s")) else { return "повреждённый сейф" }
                let iter = v.i("i") > 0 ? v.i("i") : E2ee.vaultIter
                guard let key = await deriveVaultKey(pass, salt: salt, iter: iter) else { return "wrong" }
                guard let n = Data(base64Encoded: v.s("n")), let c = Data(base64Encoded: v.s("c")),
                      let m = Data(base64Encoded: v.s("m")),
                      let sb = try? AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: n), ciphertext: c, tag: m),
                      let clear = try? AES.GCM.open(sb, using: SymmetricKey(data: key),
                                                    authenticating: Data("vibby-vault|\(uid)".utf8)),
                      let j = (try? JSONSerialization.jsonObject(with: clear)) as? J,
                      let nk = EKey(seed: j.s("ik")) else {
                    sync = "wrongPassword"
                    return "wrong"
                }
                let prev = ik
                ik = nk
                if let om = j["old"] as? [String: Any] {
                    for (key, val) in om where old[key] == nil {
                        if let s = val as? String, let e = EKey(seed: s) { old[key] = e }
                    }
                }
                if let prev, prev.pub != nk.pub { old["ik-\(prev.pub.prefix(8))"] = prev }
                vk = key
                vSalt = v.s("s")
                vIter = iter
                let remote = (try? await api.get("users/\(uid)/keys/\(E2ee.ikId)")) as? String
                if remote != nk.pub { try await api.put("users/\(uid)/keys/\(E2ee.ikId)", nk.pub) }
            } else {
                if !verified, !(await checkPassword(pass)) { return "wrong" }
                guard await createVault(pass) else { return "не удалось создать ключ" }
            }
            saveLocal()
            await uploadVault()
            await absorbDeviceKey()
            sync = "synced"
            ready = true
            peerCache[uid] = nil
            peerAt[uid] = nil
            return "ok"
        } catch {
            lastError = "\(error)"
            return "\(error)"
        }
    }

    private func createVault(_ pass: String) async -> Bool {
        let prev = ik
        let n = EKey()
        let salt = rand(16)
        guard let key = await deriveVaultKey(pass, salt: salt, iter: E2ee.vaultIter) else { return false }
        if let prev { old["ik-\(prev.pub.prefix(8))"] = prev }
        ik = n
        vk = key
        vSalt = salt.base64EncodedString()
        vIter = E2ee.vaultIter
        do {
            try await Api.shared.put("users/\(Api.shared.uid)/keys/\(E2ee.ikId)", n.pub)
        } catch {
            lastError = "\(error)"
            return false
        }
        return true
    }

    /// Забыт прежний пароль: новый ключ аккаунта (старая история из сейфа пропадёт).
    func resetWithPassword(_ pass: String) async -> String {
        await boot()
        guard await checkPassword(pass) else { return "wrong" }
        guard await createVault(pass) else { return lastError ?? "ошибка" }
        saveLocal()
        await uploadVault()
        await absorbDeviceKey()
        sync = "synced"
        ready = true
        peerCache[Api.shared.uid] = nil
        notify()
        return "ok"
    }

    /// После смены пароля перешифровываем сейф новым паролем.
    func onPasswordChanged(_ pass: String) async {
        await boot()
        if ik == nil { _ = await doUnlock(pass, verified: true); notify(); return }
        let salt = rand(16)
        guard let key = await deriveVaultKey(pass, salt: salt, iter: E2ee.vaultIter) else { return }
        vk = key
        vSalt = salt.base64EncodedString()
        vIter = E2ee.vaultIter
        saveLocal()
        await uploadVault()
    }

    func fingerprint() -> String {
        guard let d = Data(base64Encoded: pubB64) else { return "" }
        return SHA256.hash(data: d).prefix(8).map { String(format: "%02X", $0) }.joined()
    }

    /// Импорт старой резервной копии ключа устройства — добавляется в сейф.
    func importSeed(_ value: String) async -> Bool {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        v = v.components(separatedBy: .whitespacesAndNewlines).joined()
        while v.count % 4 != 0 { v += "=" }
        guard let key = EKey(seed: v) else { return false }
        let api = Api.shared
        if let ik {
            if key.pub != ik.pub, !old.values.contains(where: { $0.pub == key.pub }) {
                old["imp-\(key.pub.prefix(8))"] = key
                saveLocal()
                await uploadVault()
            }
        } else {
            Secrets.set(key.seed, "e2ee_seed_\(api.uid)")
            dev = key
            try? await api.put("users/\(api.uid)/keys/\(api.did)", key.pub)
        }
        ready = true
        lastError = nil
        notify()
        return true
    }

    private func rand(_ n: Int) -> Data {
        var d = Data(count: n)
        d.withUnsafeMutableBytes { p in
            _ = SecRandomCopyBytes(kSecRandomDefault, n, p.baseAddress!)
        }
        return d
    }

    private func keysOf(_ uid: String, fresh: Bool = false) async -> [String: String] {
        let api = Api.shared
        if !fresh, let at = peerAt[uid], Date().timeIntervalSince(at) < 15 {
            return peerCache[uid] ?? [:]
        }
        var m: [String: String] = [:]
        do {
            if let r = try await api.get("users/\(uid)/keys") as? J {
                for (key, v) in r { if let s = v as? String, !s.isEmpty { m[key] = s } }
            }
            var mg = Set<String>()
            if let g = (try? await api.get("users/\(uid)/merged")) as? J { mg = Set(g.keys) }
            mergedCache[uid] = mg
            peerCache[uid] = m
            peerAt[uid] = Date()
        } catch {
            return [:]
        }
        return m
    }

    /// Ключ аккаунта участника + устройства, ещё не перешедшие на новую схему.
    private func targets(_ uid: String, _ keys: [String: String]) -> [String: String] {
        let api = Api.shared
        var out = keys
        if uid == api.uid {
            if let ik { out[E2ee.ikId] = ik.pub } else if let dev { out[api.did] = dev.pub }
        }
        if out[E2ee.ikId] != nil {
            for d in mergedCache[uid] ?? [] { out[d] = nil }
        }
        return out
    }

    private func recipients(members: [String], missing: inout Set<String>) async -> [String: [String: String]] {
        let api = Api.shared
        var all = Set(members.filter { !$0.isEmpty })
        all.insert(api.uid)
        var out: [String: [String: String]] = [:]
        for u in all {
            let t = targets(u, await keysOf(u, fresh: u == api.uid))
            if !t.isEmpty { out[u] = t } else if u != api.uid { missing.insert(u) }
        }
        return out
    }

    private func derive(_ me: EKey, _ remote: Data, salt: Data) throws -> SymmetricKey {
        let rp = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
        let shared = try me.priv.sharedSecretFromKeyAgreement(with: rp)
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                              sharedInfo: Data("vibby-key-v1".utf8), outputByteCount: 32)
    }

    private func wrap(_ me: EKey, chat: String, uid: String, did: String, pub: Data, key: Data) throws -> String {
        let salt = rand(16)
        let k = try derive(me, pub, salt: salt)
        let box = try AES.GCM.seal(key, using: k, nonce: AES.GCM.Nonce(data: rand(12)),
                                   authenticating: Data("\(chat)|\(uid)|\(did)".utf8))
        return "1.\(salt.base64EncodedString()).\(Data(box.nonce).base64EncodedString())."
            + "\(box.tag.base64EncodedString()).\(box.ciphertext.base64EncodedString())"
    }

    private func unwrap(_ me: EKey, chat: String, uid: String, did: String, pub: Data, box: String) throws -> Data {
        let p = box.components(separatedBy: ".")
        guard p.count == 5, p[0] == "1",
              let salt = Data(base64Encoded: p[1]), let nonce = Data(base64Encoded: p[2]),
              let tag = Data(base64Encoded: p[3]), let ct = Data(base64Encoded: p[4]) else {
            throw VErr(msg: "bad key box")
        }
        let k = try derive(me, pub, salt: salt)
        let sb = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: ct, tag: tag)
        return try AES.GCM.open(sb, using: k, authenticating: Data("\(chat)|\(uid)|\(did)".utf8))
    }

    /// Наши закрытые ключи в порядке вероятности для конверта [did].
    private func candidates(_ did: String) -> [EKey] {
        var out: [EKey] = []
        func add(_ k: EKey?) {
            if let k, !out.contains(where: { $0.pub == k.pub }) { out.append(k) }
        }
        if did == E2ee.ikId { add(ik) }
        add(old[did])
        if did == Api.shared.did { add(dev) }
        add(ik)
        add(dev)
        for k in old.values { add(k) }
        return out
    }

    private func rank(_ did: String) -> Int {
        if did == E2ee.ikId && ik != nil { return 0 }
        if old[did] != nil { return 1 }
        if did == Api.shared.did { return 2 }
        return 3
    }

    private func open(chat: String, env: J) async -> J? {
        await boot()
        if ik == nil && dev == nil && old.isEmpty { return nil }
        let api = Api.shared
        let sender = env.s("u"), from = env.s("f")
        if sender.isEmpty || from.isEmpty { return nil }
        guard let km = env.d("k")[api.uid] as? J, !km.isEmpty else { return nil }
        var pub64 = await keysOf(sender)[from]
        if pub64 == nil { pub64 = await keysOf(sender, fresh: true)[from] }
        if pub64 == nil, sender == api.uid, from == E2ee.ikId { pub64 = ik?.pub }
        guard let p64 = pub64, let pub = Data(base64Encoded: p64),
              let n = Data(base64Encoded: env.s("n")), let c = Data(base64Encoded: env.s("c")),
              let m = Data(base64Encoded: env.s("m")) else { return nil }
        let entries = km.keys.sorted { rank($0) < rank($1) }
        for did in entries {
            guard let box = km[did] as? String else { continue }
            for me in candidates(did) {
                guard let key = try? unwrap(me, chat: chat, uid: api.uid, did: did, pub: pub, box: box) else { continue }
                guard let sb = try? AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: n), ciphertext: c, tag: m),
                      let clear = try? AES.GCM.open(sb, using: SymmetricKey(data: key),
                                                    authenticating: Data("\(chat)|\(sender)".utf8)) else { continue }
                return (try? JSONSerialization.jsonObject(with: clear)) as? J
            }
        }
        return nil
    }

    func decryptMessage(chat: String, msg: J) async -> J? {
        guard let env = msg["e"] as? J else { return nil }
        return await open(chat: chat, env: env)
    }

    func decryptPreview(chat: String, value: String) async -> J? {
        guard E2ee.isEnvelope(value),
              let d = Data(base64Encoded: String(value.dropFirst(E2ee.prefix.count))),
              let env = (try? JSONSerialization.jsonObject(with: d)) as? J else { return nil }
        return await open(chat: chat, env: env)
    }

    /// Шифрует содержимое (и превью для списка чатов тем же ключом).
    /// nil — ключи не готовы; тогда сообщение НЕ отправляется открытым.
    func seal(chat: String, content: J, preview: J?, members: [String]) async -> Sealed? {
        lastSkip = nil
        lastError = nil
        await boot()
        guard ready, let me = ik ?? dev else {
            lastError = lastError ?? "ключ шифрования ещё не готов"
            return nil
        }
        let api = Api.shared
        let from = ik != nil ? E2ee.ikId : api.did
        var missing = Set<String>()
        let rec = await recipients(members: members, missing: &missing)
        if rec.isEmpty { lastError = "не удалось получить ключи участников"; return nil }
        if !missing.isEmpty { lastSkip = "у части участников нет ключа шифрования" }
        let key = rand(32)
        do {
            let aad = Data("\(chat)|\(api.uid)".utf8)
            let body = try JSONSerialization.data(withJSONObject: content)
            let box = try AES.GCM.seal(body, using: SymmetricKey(data: key),
                                       nonce: AES.GCM.Nonce(data: rand(12)), authenticating: aad)
            var wrapped: J = [:]
            for (u, devs) in rec {
                var dm: J = [:]
                for (d, p) in devs {
                    if let pd = Data(base64Encoded: p),
                       let w = try? wrap(me, chat: chat, uid: u, did: d, pub: pd, key: key) {
                        dm[d] = w
                    }
                }
                if !dm.isEmpty { wrapped[u] = dm }
            }
            if wrapped.isEmpty { lastError = "не удалось зашифровать"; return nil }
            let env: J = [
                "v": 1, "u": api.uid, "f": from,
                "n": Data(box.nonce).base64EncodedString(),
                "c": box.ciphertext.base64EncodedString(),
                "m": box.tag.base64EncodedString(),
                "k": wrapped,
            ]
            var pv: String?
            if let preview {
                let pd = try JSONSerialization.data(withJSONObject: preview)
                let pb = try AES.GCM.seal(pd, using: SymmetricKey(data: key),
                                          nonce: AES.GCM.Nonce(data: rand(12)), authenticating: aad)
                var pe = env
                pe["n"] = Data(pb.nonce).base64EncodedString()
                pe["c"] = pb.ciphertext.base64EncodedString()
                pe["m"] = pb.tag.base64EncodedString()
                let js = try JSONSerialization.data(withJSONObject: pe)
                pv = E2ee.prefix + js.base64EncodedString()
            }
            return Sealed(env: env, preview: pv)
        } catch {
            lastError = "\(error)"
            return nil
        }
    }
}
