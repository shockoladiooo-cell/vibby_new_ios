import SwiftUI

/// Состояние E2EE для интерфейса (обновляется по уведомлению из E2ee).
@MainActor
final class KeySyncState: ObservableObject {
    static let shared = KeySyncState()
    @Published var synced = false
    @Published var needsPassword = false
    @Published var wrongPassword = false
    @Published var fingerprint = ""
    private var obs: NSObjectProtocol?

    private init() {
        obs = NotificationCenter.default.addObserver(forName: E2ee.changed, object: nil, queue: .main) { _ in
            Task { @MainActor in KeySyncState.shared.refresh() }
        }
    }

    func refresh() {
        let e = E2ee.shared
        synced = e.synced
        needsPassword = e.needsPassword
        wrongPassword = e.sync == "wrongPassword"
        fingerprint = e.fingerprint()
    }
}

/// Один раз за запуск предлагает ввести пароль для синхронизации ключа.
struct KeySyncPrompt: ViewModifier {
    @ObservedObject private var st = KeySyncState.shared
    @State private var show = false
    @State private var asked = false

    func body(content: Content) -> some View {
        content
            .task {
                await E2ee.shared.boot()
                st.refresh()
                if st.needsPassword && !asked {
                    asked = true
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    show = true
                }
            }
            .sheet(isPresented: $show) {
                KeySyncSheet().sheetDetentsCompat()
            }
    }
}

/// Лист ввода пароля для получения ключа аккаунта.
struct KeySyncSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var st = KeySyncState.shared
    @State private var pass = ""
    @State private var busy = false
    @State private var err = ""
    @State private var confirmReset = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 84, height: 84)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.top, 28)

                Text("Синхронизация сообщений")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                Text(st.wrongPassword
                     ? "Пароль аккаунта менялся. Введите прежний пароль, чтобы открыть ключи шифрования."
                     : "Введите пароль от аккаунта один раз — и вся переписка станет доступна на всех ваших устройствах. Пароль не покидает устройство: им шифруется ключ.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)

                HStack(spacing: 10) {
                    Image(systemName: "key.fill").foregroundStyle(.secondary)
                    SecureField(st.wrongPassword ? "Прежний пароль" : "Пароль", text: $pass)
                        .focused($focused)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit { Task { await go() } }
                }
                .padding(.horizontal, 16)
                .frame(height: 52)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground)))

                if !err.isEmpty {
                    Text(err).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }

                Button {
                    Task { await go() }
                } label: {
                    ZStack {
                        if busy { ProgressView().tint(.white) } else { Text("Продолжить").font(.headline) }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor))
                }
                .disabled(busy || pass.isEmpty)

                if st.wrongPassword {
                    Button("Не помню — создать новые ключи") { confirmReset = true }
                        .font(.subheadline)
                        .disabled(busy)
                }
                Button("Позже") { dismiss() }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .onAppear { focused = true }
        .alert("Создать новые ключи?", isPresented: $confirmReset) {
            Button("Создать", role: .destructive) { Task { await reset() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Введите в поле ТЕКУЩИЙ пароль. Старые сообщения, которые не открывались на этом устройстве, станут недоступны.")
        }
    }

    private func go() async {
        guard !pass.isEmpty, !busy else { return }
        busy = true
        err = ""
        let r = await E2ee.shared.unlock(pass)
        busy = false
        st.refresh()
        if r == "ok" {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } else if r == "wrong" {
            err = st.wrongPassword
                ? "Ключи зашифрованы другим паролем. Введите прежний пароль или создайте новые ключи."
                : "Неверный пароль"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        } else {
            err = r
        }
    }

    private func reset() async {
        guard !pass.isEmpty else { err = "Введите текущий пароль аккаунта"; return }
        busy = true
        let r = await E2ee.shared.resetWithPassword(pass)
        busy = false
        st.refresh()
        if r == "ok" { dismiss() } else { err = r == "wrong" ? "Неверный текущий пароль" : r }
    }
}

/// Экран «Шифрование» в настройках.
struct EncryptionView: View {
    @ObservedObject private var st = KeySyncState.shared
    @State private var showSync = false
    @State private var seedInput = ""
    @State private var msg = ""

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(st.synced ? Color.green.opacity(0.18) : Color.orange.opacity(0.18))
                            .frame(width: 76, height: 76)
                        Image(systemName: st.synced ? "lock.shield.fill" : "lock.open.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(st.synced ? Color.green : Color.orange)
                    }
                    Text(st.synced ? "Включено на всех устройствах" : "Требуется пароль")
                        .font(.headline)
                    Text("Сообщения шифруются на устройстве ключом вашего аккаунта. Сервер видит только шифротекст. Ключ хранится в зашифрованном паролем сейфе, поэтому переписка доступна на любом устройстве после входа.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                if !st.synced {
                    Button {
                        showSync = true
                    } label: {
                        SwiftUI.Label("Ввести пароль и синхронизировать", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            if !st.fingerprint.isEmpty {
                Section("Отпечаток ключа аккаунта") {
                    Text(st.fingerprint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
            }
            Section {
                TextField("Резервная копия старого ключа", text: $seedInput)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                Button("Добавить старый ключ") {
                    Task {
                        let ok = await E2ee.shared.importSeed(seedInput)
                        msg = ok ? "Ключ добавлен" : "Неверный ключ"
                        if ok { seedInput = "" }
                        st.refresh()
                    }
                }.disabled(seedInput.isEmpty)
            } header: { Text("Старые сообщения") } footer: {
                Text("Нужно только если раньше вы сохраняли резервную копию ключа устройства, которого больше нет. Ключи обновлённых устройств переносятся автоматически.")
            }
            if !msg.isEmpty { Text(msg).font(.footnote) }
        }
        .navigationTitle("Шифрование")
        .navigationBarTitleDisplayMode(.inline)
        .task { await E2ee.shared.boot(); st.refresh() }
        .sheet(isPresented: $showSync) {
            KeySyncSheet().sheetDetentsCompat()
        }
    }
}
