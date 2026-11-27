import SwiftUI

struct LoginView: View {
    @EnvironmentObject var s: Session

    var body: some View {
        ZStack {
            Aurora()
            ScrollView {
                VStack(spacing: 14) {
                    logo
                        .padding(.top, 64)
                    Text("Vibby").font(.system(size: 34, weight: .bold, design: .rounded))
                        .padding(.top, 6)
                    Text("Быстрый и защищённый мессенджер")
                        .font(.system(size: 16)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 14)
                    VStack(spacing: 14) {
                        content
                        if !s.err.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                Text(s.err).multilineTextAlignment(.leading)
                            }
                            .font(.footnote).foregroundStyle(Color.vRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(20)
                    .background(Color.flatSurface, in: RoundedRectangle(cornerRadius: DS.rLarge, style: .continuous))
                    .shadow(color: Color.black.opacity(0.05), radius: 18, x: 0, y: 8)
                    .animation(DS.spring, value: s.register)
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill").font(.system(size: 11))
                        Text("Сообщения защищены сквозным шифрованием").font(.system(size: 13))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
            .dismissKeyboardInteractively()
        }
    }

    private var logo: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient.vibe)
                .frame(width: 96, height: 96)
                .shadow(color: Color.vViolet.opacity(0.35), radius: 20, x: 0, y: 10)
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder var content: some View {
        switch s.step {
        case .boot:
            ProgressView().padding(.top, 24)
        case .form:
            form
        case .verify:
            info("Подтвердите почту", "Мы отправили письмо со ссылкой на \(s.email). Откройте её — приложение продолжит само.")
            Button(s.cooldown > 0 ? "Отправить ещё раз (\(s.cooldown))" : "Отправить ещё раз") {
                Task { await s.resend() }
            }.disabled(s.cooldown > 0)
            Button("Назад") { Task { await s.back() } }
        case .approve:
            info("Подтвердите вход", "Откройте Vibby на другом устройстве и нажмите «Разрешить» в служебных уведомлениях.")
            ProgressView()
            Button("Нет доступа к устройству — подтвердить по почте") { Task { await s.viaMail() } }
                .font(.footnote.weight(.medium)).multilineTextAlignment(.center)
            Button("Отмена") { Task { await s.back() } }
        case .handle:
            info("Профиль", "Выберите логин и имя.")
            field("Логин (a-z, 0-9, _)", text: $s.handle, auto: false)
            field("Имя", text: $s.name, auto: true)
            primary("Продолжить") { await s.finish() }
        case .legacy:
            info("Нужна почта", "Этот аккаунт создан по логину. Привяжите настоящую почту в версии Vibby для Android или Windows, затем войдите здесь.")
            Button("Назад") { Task { await s.back() } }
        case .reset:
            info("Проверьте почту", "Мы отправили ссылку для сброса пароля. Задайте новый пароль по ссылке и введите его ниже.")
            VField(icon: "lock", placeholder: "Новый пароль", text: $s.newPass, secure: true)
            primary("Войти") { await s.relogin() }
        case .done:
            EmptyView()
        }
    }

    var form: some View {
        VStack(spacing: 12) {
            Picker("", selection: $s.register) {
                Text("Вход").tag(false)
                Text("Регистрация").tag(true)
            }.pickerStyle(.segmented)
            field("Почта", text: $s.email, auto: false, kb: .emailAddress)
            if s.register {
                field("Логин (a-z, 0-9, _)", text: $s.handle, auto: false)
                field("Имя", text: $s.name, auto: true)
            }
            VField(icon: "lock", placeholder: "Пароль", text: $s.pass, secure: true)
            primary(s.register ? "Создать аккаунт" : "Войти") { await s.submit() }
        }
    }

    func field(_ ph: String, text: Binding<String>, auto: Bool, kb: UIKeyboardType = .default) -> some View {
        let icon = kb == .emailAddress ? "envelope" : (auto ? "person" : "at")
        return VField(icon: icon, placeholder: ph, text: text, keyboard: kb, caps: auto)
    }

    func info(_ t: String, _ b: String) -> some View {
        VStack(spacing: 8) {
            Text(t).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.center)
            Text(b).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    func primary(_ t: String, _ a: @escaping () async -> Void) -> some View {
        Button {
            Task { await a() }
        } label: {
            HStack(spacing: 8) {
                if s.busy { ProgressView().tint(.white) }
                Text(t)
            }
        }
        .buttonStyle(AccentButtonStyle(enabled: !s.busy))
        .disabled(s.busy)
        .padding(.top, 4)
    }
}
