import AVFoundation
import SwiftUI

private let callRed = Color(red: 0.90, green: 0.29, blue: 0.30)
private let callGreen = Color(red: 0.18, green: 0.74, blue: 0.42)

// MARK: - Экран звонка

struct CallScreen: View {
    @ObservedObject var call = CallManager.shared

    private var bg: [Color] {
        let h = Double(abs(call.peerName.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 360 })) / 360
        return [Color(hue: h, saturation: 0.30, brightness: 0.22),
                Color(hue: (h + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.34, brightness: 0.36)]
    }

    private var subtitle: String {
        switch call.phase {
        case .active: return durText(call.duration)
        case .incoming: return "Входящий аудиозвонок"
        default: return call.status
        }
    }

    private func durText(_ s: Int) -> String {
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    private var ringing: Bool { call.phase != .active && call.phase != .ended }

    /// Размытый аватар во весь экран + затемнение (как в Viber / WhatsApp).
    private var backdrop: some View {
        ZStack {
            LinearGradient(colors: bg, startPoint: .top, endPoint: .bottom)
            AvatarView(id: call.peerUid, name: call.peerName, size: 420)
                .scaleEffect(1.6)
                .blur(radius: 70)
                .opacity(0.85)
            LinearGradient(colors: [Color.black.opacity(0.25), Color.black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var bigAvatar: some View {
        ZStack {
            if ringing {
                PulseRings()
            }
            AvatarView(id: call.peerUid, name: call.peerName, size: 140)
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.35), radius: 24, x: 0, y: 10)
        }
        .frame(width: 230, height: 230)
    }

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 0) {
                HStack {
                    if call.phase != .incoming && call.phase != .ended {
                        Button { call.minimized = true } label: {
                            Image(systemName: "chevron.down").font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)
                        }
                    } else { Color.clear.frame(width: 44, height: 44) }
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill").font(.system(size: 11))
                        Text("Защищённый звонок").font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .opacity(0.9)
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 8)

                Spacer()
                bigAvatar
                    .padding(.bottom, 14)
                Text(call.peerName).font(.system(size: 30, weight: .bold)).lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 24)
                Text(subtitle).font(.system(size: call.phase == .active ? 19 : 16, weight: .medium).monospacedDigit())
                    .opacity(0.8).padding(.top, 8)
                    .animation(nil, value: call.duration)
                Spacer()
                Spacer()

                controls
                    .padding(.bottom, 34)
            }
            .foregroundStyle(.white)
        }
    }

    @ViewBuilder private var controls: some View {
        if call.phase == .incoming {
            HStack(spacing: 70) {
                circle("phone.down.fill", callRed, "Отклонить") { call.end() }
                circle("phone.fill", callGreen, "Ответить") { call.answer() }
            }
        } else if call.phase == .ended {
            Color.clear.frame(height: 96)
        } else {
            HStack(spacing: 26) {
                circle(call.speaker ? "speaker.wave.3.fill" : "speaker.wave.1.fill",
                       call.speaker ? .white : .white.opacity(0.18), "Динамик",
                       fg: call.speaker ? .black : .white) { call.toggleSpeaker() }
                circle(call.muted ? "mic.slash.fill" : "mic.fill",
                       call.muted ? .white : .white.opacity(0.18), call.muted ? "Включить" : "Микрофон",
                       fg: call.muted ? .black : .white) { call.toggleMute() }
                circle("phone.down.fill", callRed, "Завершить") { call.end() }
            }
        }
    }

    private func circle(_ icon: String, _ fill: Color, _ label: String, fg: Color = .white,
                        action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button {
                Haptic.light()
                action()
            } label: {
                Image(systemName: icon).font(.system(size: 26, weight: .medium))
                    .frame(width: 72, height: 72)
                    .background(fill, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                    .foregroundStyle(fg)
                    .symbolReplaceCompat()
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel(label)
            Text(label).font(.system(size: 13, weight: .medium)).opacity(0.85)
        }
    }
}

/// Свёрнутый звонок: зелёная полоса сверху, как в Telegram.
struct CallBanner: View {
    @ObservedObject var call = CallManager.shared

    var body: some View {
        Button { call.minimized = false } label: {
            HStack(spacing: 8) {
                Image(systemName: "phone.fill")
                Text(call.peerName).fontWeight(.semibold).lineLimit(1)
                Spacer()
                Text(call.phase == .active ? timeText : call.status).monospacedDigit()
            }
            .font(.system(size: 15))
            .padding(.horizontal, 16).padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(callGreen)
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private var timeText: String { String(format: "%02d:%02d", call.duration / 60, call.duration % 60) }
}

// MARK: - Вкладка «Звонки»

struct CallsView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var log = CallLog.shared
    @State private var confirmClear = false

    private var groups: [(String, [CallEntry])] {
        var out: [(String, [CallEntry])] = []
        for e in log.items {
            let t = dayTitle(e.ts)
            if out.last?.0 == t { out[out.count - 1].1.append(e) } else { out.append((t, [e])) }
        }
        return out
    }

    private func dayTitle(_ ms: Int) -> String {
        let d = Date(timeIntervalSince1970: Double(ms) / 1000)
        let c = Calendar.current
        if c.isDateInToday(d) { return "Сегодня" }
        if c.isDateInYesterday(d) { return "Вчера" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy"
        return f.string(from: d)
    }

    var body: some View {
        NavigationView {
            Group {
                if log.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "phone").font(.system(size: 52)).foregroundStyle(.secondary)
                        Text("Звонков пока нет").font(.headline)
                        Text("Откройте личный чат и нажмите на трубку — звонок появится здесь.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(groups, id: \.0) { g in
                            Section(g.0) {
                                ForEach(g.1) { e in row(e) }
                                    .onDelete { idx in for i in idx { log.remove(g.1[i].id) } }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .clearListBackground()
                }
            }
            .background(Aurora())
            .navigationTitle("Звонки")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !log.items.isEmpty { Button("Очистить") { confirmClear = true } }
                }
            }
            .confirmationDialog("Удалить всю историю звонков?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) { log.clear() }
            }
            .onAppear { log.reload() }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ e: CallEntry) -> some View {
        let missed = !e.out && (e.res == "missed" || e.res == "cancelled")
        let failedOut = e.out && e.res != "ended"
        let name = (store.users[e.uid]?.s("name")).flatMap { $0.isEmpty ? nil : $0 } ?? (e.name.isEmpty ? "Vibby" : e.name)
        let icon = e.out ? "arrow.up.right" : (missed ? "arrow.down.left" : "arrow.down.left")
        return Button {
            if !e.chat.isEmpty { CallManager.shared.start(chat: e.chat) }
        } label: {
            HStack(spacing: 12) {
                AvatarView(id: e.uid, name: name, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(missed ? callRed : .primary).lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: icon).font(.system(size: 11, weight: .bold))
                            .foregroundStyle(missed || failedOut ? callRed : callGreen)
                        Text(callTitle(e.res, out: e.out, dur: e.dur)).font(.system(size: 14))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Text(hm(e.ts)).font(.system(size: 14)).foregroundStyle(.secondary)
                Image(systemName: "phone").foregroundStyle(Color.accentColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Расходящиеся кольца вокруг аватара во время вызова.
private struct PulseRings: View {
    @State private var on = false
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: 1.5)
                    .frame(width: 140, height: 140)
                    .scaleEffect(on ? 1.6 : 1)
                    .opacity(on ? 0 : 0.8)
                    .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(i) * 0.8), value: on)
            }
        }
        .onAppear { on = true }
    }
}

// MARK: - Сообщение о звонке в чате

private struct CallChatIdKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var callChatId: String {
        get { self[CallChatIdKey.self] }
        set { self[CallChatIdKey.self] = newValue }
    }
}

struct CallBubbleView: View {
    let body_: J
    let out: Bool
    @Environment(\.callChatId) private var chat

    init(body: J, out: Bool) { body_ = body; self.out = out }

    var body: some View {
        let res = body_.s("res").isEmpty ? "ended" : body_.s("res")
        let mine = body_.s("cf") == Api.shared.uid
        let bad = res != "ended" && !mine
        let fg: Color = out ? .white : .primary
        let accent: Color = bad ? callRed : fg
        Button {
            if !chat.isEmpty { CallManager.shared.start(chat: chat) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: res == "ended" ? "phone.fill" : "phone.down.fill")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 40)
                    .background(accent.opacity(0.18), in: Circle())
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(callTitle(res, out: mine, dur: body_.i("dur")))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(bad ? callRed : fg)
                    HStack(spacing: 3) {
                        Image(systemName: mine ? "arrow.up.right" : "arrow.down.left").font(.system(size: 10, weight: .bold))
                        Text(mine ? "Исходящий" : "Входящий").font(.system(size: 13))
                    }
                    .foregroundStyle(bad ? callRed : fg.opacity(0.7))
                }
            }
            .frame(minWidth: 180, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Мелодия звонка

struct RingtoneView: View {
    @State private var sel = Ringtones.selected
    @State private var player: AVAudioPlayer?

    var body: some View {
        List {
            Section(footer: Text("Эта мелодия звучит на системном экране входящего звонка iOS. Звук тихого режима и «Не беспокоить» работают как обычно.")) {
                ForEach(Ringtones.all, id: \.id) { t in
                    Button {
                        sel = t.id
                        UserDefaults.standard.set(t.id, forKey: "call_ringtone")
                        CallManager.shared.applyRingtone()
                        play(t.id)
                    } label: {
                        HStack {
                            Text(t.title).foregroundStyle(.primary)
                            Spacer()
                            if sel == t.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Мелодия звонка")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { player?.stop() }
    }

    private func play(_ id: String) {
        player?.stop()
        guard let url = Bundle.main.url(forResource: id, withExtension: "wav") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}
