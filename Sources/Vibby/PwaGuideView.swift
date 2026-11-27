import SwiftUI

/// Веб-версия Vibby (PWA) на GitHub Pages. Через неё iPhone получает
/// push-уведомления, даже когда нативное приложение закрыто.
enum PwaLink {
    static let url = "https://shockoladiooo-cell.github.io/vibby-web/"
}

/// Инструкция: как включить уведомления через веб-версию на iPhone.
struct PwaGuideView: View {
    @State private var copied = false

    private let steps: [(String, String, String)] = [
        ("safari", "Откройте ссылку в Safari", "Нажмите «Открыть в Safari» ниже. Именно Safari — в Chrome и других браузерах на iPhone установка не работает."),
        ("square.and.arrow.up", "Нажмите «Поделиться»", "Кнопка со стрелкой вверх на нижней панели Safari."),
        ("plus.square", "«На экран \"Домой\"»", "Пролистайте меню вниз и выберите «На экран \"Домой\"», затем «Добавить»."),
        ("app.badge", "Откройте Vibby с экрана «Домой»", "Запускайте именно значок на экране «Домой», а не вкладку Safari, и войдите в свой аккаунт."),
        ("bell.badge", "Разрешите уведомления", "В веб-версии: Настройки → Уведомления → «Включить». Подтвердите запрос iOS «Разрешить»."),
        ("checkmark.seal", "Готово", "Теперь уведомления о сообщениях и звонках приходят, даже если приложение закрыто. Нажатие на уведомление открывает чат."),
    ]

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 80, height: 80)
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    Text("Уведомления на iPhone")
                        .font(.title3.weight(.bold))
                    Text("Неподписанное приложение не может получать push от Apple, когда оно закрыто. Поэтому уведомления на iPhone приходят через веб-версию Vibby, установленную на экран «Домой» (iOS 16.4 и новее).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("Ссылка на веб-версию") {
                Text(PwaLink.url)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                if let u = URL(string: PwaLink.url) {
                    Link(destination: u) {
                        SwiftUI.Label("Открыть в Safari", systemImage: "safari.fill")
                    }
                }
                Button {
                    UIPasteboard.general.string = PwaLink.url
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    copied = true
                } label: {
                    SwiftUI.Label(copied ? "Скопировано" : "Скопировать ссылку",
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                if #available(iOS 16.0, *), let u = URL(string: PwaLink.url) {
                    ShareLink(item: u) {
                        SwiftUI.Label("Поделиться", systemImage: "square.and.arrow.up")
                    }
                }
            }

            Section("Как включить") {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .top, spacing: 14) {
                        ZStack {
                            Circle().fill(Color.accentColor).frame(width: 30, height: 30)
                            Text("\(i + 1)").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: s.0).foregroundStyle(Color.accentColor)
                                Text(s.1).font(.subheadline.weight(.semibold))
                            }
                            Text(s.2).font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                Text("Нативное приложение и веб-версия работают с одним аккаунтом и одной перепиской. Можно пользоваться приложением, а веб-версию держать только ради уведомлений. Если уведомления от обоих мешают — отключите их в этом приложении в Настройках iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Уведомления на iPhone")
        .navigationBarTitleDisplayMode(.inline)
    }
}
