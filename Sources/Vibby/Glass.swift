import SwiftUI
import UIKit

// MARK: - Дизайн-система Vibby
//
// Единая тема: акцент (выбирается в «Оформлении»), цвета для светлой и тёмной темы,
// радиусы, отступы, шрифты. Тёмная тема — настоящая «ночь» (почти чёрный), как в Telegram iOS.
// Стекло — только на плавающих элементах (панель ввода, кнопки поверх контента).

enum Theme {
    struct Accent { let name: String; let a: Color; let b: Color }
    private static func pair(_ n: String, _ r1: Double, _ g1: Double, _ b1: Double,
                             _ r2: Double, _ g2: Double, _ b2: Double) -> Accent {
        Accent(name: n, a: Color(red: r1, green: g1, blue: b1), b: Color(red: r2, green: g2, blue: b2))
    }
    // Первый — фирменный фиолетово-синий (Viber × Telegram). Индексы остальных сохранены.
    static let accents: [Accent] = [
        pair("Vibby", 0.47, 0.38, 0.96, 0.32, 0.47, 0.98),
        pair("Голубой", 0.16, 0.62, 0.92, 0.22, 0.72, 0.95),
        pair("Зелёный", 0.16, 0.66, 0.42, 0.22, 0.74, 0.50),
        pair("Оранжевый", 0.96, 0.46, 0.16, 0.98, 0.58, 0.20),
        pair("Розовый", 0.88, 0.30, 0.55, 0.94, 0.42, 0.62),
        pair("Графит", 0.34, 0.40, 0.48, 0.44, 0.50, 0.58),
        pair("Синий", 0.14, 0.50, 0.86, 0.20, 0.58, 0.92),
    ]
    static var idx: Int {
        let i = UserDefaults.standard.integer(forKey: "accent")
        return (0..<accents.count).contains(i) ? i : 0
    }
    static var cur: Accent { accents[idx] }

    /// Детерминированный индекс цвета пользователя/чата (как в Telegram: по id).
    static func peerIndex(_ key: String) -> Int {
        var h = 7
        for u in key.unicodeScalars { h = (h &* 31 &+ Int(u.value)) % 100_003 }
        return abs(h) % 7
    }

    /// Градиенты аватарок (сверху вниз), палитра Telegram.
    static let avatarGradients: [[Color]] = [
        [Color(vHex: 0xFF885E), Color(vHex: 0xFF516A)],
        [Color(vHex: 0xFFCD6A), Color(vHex: 0xFFA85C)],
        [Color(vHex: 0xB496FA), Color(vHex: 0x8E6CF0)],
        [Color(vHex: 0xA0DE7E), Color(vHex: 0x54CB68)],
        [Color(vHex: 0x53EDD6), Color(vHex: 0x28C9B7)],
        [Color(vHex: 0x72D5FD), Color(vHex: 0x2A9EF1)],
        [Color(vHex: 0xFFA8A8), Color(vHex: 0xFF719A)],
    ]

    /// Цвет имени отправителя в группах.
    static func nameColor(_ key: String) -> Color {
        let light: [UInt32] = [0xD14B45, 0xD57A20, 0x8B5CDB, 0x3FA524, 0x2C9DB5, 0x3483D0, 0xC7508B]
        let dark: [UInt32] = [0xFF7B73, 0xFFA65C, 0xB79BFF, 0x6BD66B, 0x4FD6E0, 0x6FB6FF, 0xFF7EB8]
        let i = peerIndex(key)
        return Color.dyn(UIColor(vHex: light[i]), UIColor(vHex: dark[i]))
    }
}

/// Радиусы, отступы, размеры.
enum DS {
    static let rSmall: CGFloat = 10
    static let rMedium: CGFloat = 14
    static let rLarge: CGFloat = 20
    static let rBubble: CGFloat = 18
    static let rBubbleTight: CGFloat = 6
    static let pad: CGFloat = 16
    static let listAvatar: CGFloat = 58
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.82)
}

extension Font {
    static let vLargeTitle = Font.system(size: 34, weight: .bold)
    static let vTitle = Font.system(size: 17, weight: .semibold)
    static let vBody = Font.system(size: 17)
    static let vPreview = Font.system(size: 15)
    static let vCaption = Font.system(size: 13)
    static let vMeta = Font.system(size: 11.5)
}

extension UIColor {
    convenience init(vHex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((vHex >> 16) & 0xFF) / 255,
                  green: CGFloat((vHex >> 8) & 0xFF) / 255,
                  blue: CGFloat(vHex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(vHex: UInt32) { self.init(uiColor: UIColor(vHex: vHex)) }

    static func dyn(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(uiColor: UIColor { t in t.userInterfaceStyle == .dark ? dark : light })
    }

    static var vViolet: Color { Theme.cur.a }
    static var vPink: Color { Theme.cur.b }
    static var vCyan: Color { Theme.cur.a }

    /// Фон «сгруппированных» экранов (настройки, профиль): #F2F2F7 / чёрный.
    static var vBg: Color { dyn(UIColor(vHex: 0xF2F2F7), UIColor(vHex: 0x000000)) }
    /// Фон списков (чаты, звонки): белый / чёрный.
    static var vListBg: Color { dyn(.white, UIColor(vHex: 0x000000)) }
    /// Фон закреплённых строк списка чатов.
    static var vPinnedBg: Color { dyn(UIColor(vHex: 0xF7F7F9), UIColor(vHex: 0x121214)) }
    /// Карточки и группы.
    static var flatSurface: Color { dyn(.white, UIColor(vHex: 0x1C1C1E)) }
    static var vSurface: Color { flatSurface }
    /// Поля ввода, чипы, вторичные подложки.
    static var vFill: Color { dyn(UIColor(vHex: 0x767680, alpha: 0.12), UIColor(vHex: 0x767680, alpha: 0.24)) }
    /// Входящий пузырь.
    static var vBubbleIn: Color { dyn(.white, UIColor(vHex: 0x232326)) }
    static var vSeparator: Color { dyn(UIColor(vHex: 0x3C3C43, alpha: 0.18), UIColor(vHex: 0x545458, alpha: 0.55)) }
    static var vPressed: Color { dyn(UIColor(vHex: 0x000000, alpha: 0.06), UIColor(vHex: 0xFFFFFF, alpha: 0.08)) }
    static var vMutedBadge: Color { dyn(UIColor(vHex: 0xB4B4BA), UIColor(vHex: 0x5C5C62)) }
    static let vOnline = Color(vHex: 0x34C759)
    static let vRed = Color(vHex: 0xFF3B30)
}

extension LinearGradient {
    static var vibe: LinearGradient {
        LinearGradient(colors: [Theme.cur.a, Theme.cur.b], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static var vibeCool: LinearGradient {
        LinearGradient(colors: [Theme.cur.b, Theme.cur.a], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Спокойный фон экранов (имя сохранено для совместимости): без свечений и «авроры».
struct Aurora: View {
    var animated = true
    var body: some View {
        Color.vBg
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

// MARK: - Обои чата (узор рисуется кодом, как в Telegram / WhatsApp)

struct ChatWallpaper: View {
    @Environment(\.colorScheme) private var cs

    var body: some View {
        let dark = cs == .dark
        ZStack {
            if dark {
                LinearGradient(colors: [Color(vHex: 0x0B0B10), Color(vHex: 0x050507)],
                               startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [Theme.cur.a.opacity(0.16), Theme.cur.b.opacity(0.05), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [Color(vHex: 0xE4E9F2), Color(vHex: 0xEEF0F5)],
                               startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [Theme.cur.a.opacity(0.20), Theme.cur.b.opacity(0.10), Theme.cur.a.opacity(0.06)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            DoodlePattern(color: dark ? Color.white.opacity(0.05) : Theme.cur.a.opacity(0.11))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct DoodlePattern: View {
    let color: Color
    private static let symbols = [
        "heart", "star", "message", "camera", "music.note", "paperplane", "face.smiling",
        "cloud", "moon", "sparkles", "bell", "gift", "leaf", "pawprint", "cup.and.saucer",
        "bicycle", "airplane", "headphones", "gamecontroller", "umbrella", "sun.max", "balloon",
    ]

    var body: some View {
        Canvas(rendersAsynchronously: true) { ctx, size in
            var imgs: [GraphicsContext.ResolvedImage] = []
            for n in DoodlePattern.symbols {
                var r = ctx.resolve(Image(systemName: n))
                r.shading = .color(color)
                imgs.append(r)
            }
            if imgs.isEmpty { return }
            let step: CGFloat = 62
            let cols = Int(size.width / step) + 2
            let rows = Int(size.height / step) + 2
            for row in 0..<rows {
                for col in 0..<cols {
                    let seed = UInt(bitPattern: (row &* 73_856_093) ^ (col &* 19_349_663) ^ 0x5bd1e995)
                    let h = Int(seed % 1_000_003)
                    let img = imgs[h % imgs.count]
                    let jx = CGFloat((h / 3) % 17) - 8
                    let jy = CGFloat((h / 7) % 17) - 8
                    let x = CGFloat(col) * step + (row % 2 == 0 ? 0 : step / 2) + jx
                    let y = CGFloat(row) * step + jy
                    let side: CGFloat = 19 + CGFloat((h / 11) % 8)
                    let isz = img.size
                    let k = side / max(isz.width, isz.height, 1)
                    let w = isz.width * k, hh = isz.height * k
                    var c = ctx
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .degrees(Double((h / 13) % 50) - 25))
                    c.draw(img, in: CGRect(x: -w / 2, y: -hh / 2, width: w, height: hh))
                }
            }
        }
    }
}

// MARK: - Поля, кнопки, подложки

/// Поле ввода: иконка + текст на мягкой подложке.
struct VField: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    var secure = false
    var keyboard: UIKeyboardType = .default
    var caps = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary).frame(width: 22)
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
                    .textInputAutocapitalization(caps ? .words : .never)
                    .disableAutocorrection(!caps)
                    .keyboardType(keyboard)
            }
        }
        .font(.system(size: 17))
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(Color.vFill, in: RoundedRectangle(cornerRadius: DS.rMedium, style: .continuous))
    }
}

/// Главная кнопка: акцентный градиент, 50 pt.
struct AccentButtonStyle: ButtonStyle {
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(LinearGradient.vibe, in: RoundedRectangle(cornerRadius: DS.rMedium, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.82 : 1) : 0.5)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Подсветка строки списка при нажатии (без перекраски текста в акцент).
struct PressRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.vPressed : Color.clear)
    }
}

/// Нажатие с лёгким «пружинящим» уменьшением — для круглых кнопок.
struct BounceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

extension View {
    /// Карточка (непрозрачная подложка).
    func glass(_ radius: CGFloat = 22, tint: Color? = nil) -> some View {
        self.background(tint?.opacity(0.14) ?? Color.flatSurface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Плавающая капсула (стекло).
    func glassCapsule(tint: Color? = nil) -> some View {
        self.floatingGlass(Capsule())
    }

    func card(_ radius: CGFloat = 20) -> some View {
        self.background(Color.flatSurface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Стекло для плавающих элементов: Liquid Glass на iOS 26, матовое стекло на iOS 17–25.
    @ViewBuilder func floatingGlass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.10), radius: 12, x: 0, y: 4)
        }
    }

    /// Непрозрачная полупрозрачная навигационная панель на iOS 17–25 (на iOS 26 — системное стекло).
    @ViewBuilder func vNavBar() -> some View {
        if #available(iOS 26, *) {
            self
        } else if #available(iOS 16, *) {
            self.toolbarBackground(.visible, for: .navigationBar)
        } else {
            self
        }
    }
}

struct GlassIcon: View {
    let name: String
    var size: CGFloat = 20
    var body: some View {
        Image(systemName: name).font(.system(size: size, weight: .semibold))
            .frame(width: 42, height: 42).floatingGlass(Circle())
    }
}

/// Значок непрочитанного: акцентная «таблетка» (серая — если чат без звука).
struct UnreadBadge: View {
    var count: Int = 0
    var muted = false
    var body: some View {
        Group {
            if count > 0 {
                Text(count > 999 ? "999+" : "\(count)")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6.5)
                    .frame(minWidth: 22, minHeight: 22)
            } else {
                Color.clear.frame(width: 20, height: 20)
            }
        }
        .background(Capsule().fill(muted ? AnyShapeStyle(Color.vMutedBadge) : AnyShapeStyle(Color.vViolet)))
    }
}

/// Тактильный отклик.
@MainActor
enum Haptic {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// Внешний вид системных панелей до iOS 26 (на iOS 26 — Liquid Glass по умолчанию).
@MainActor
enum AppChrome {
    static func configure() {
        if #unavailable(iOS 16) {
            // iOS 15: нет scrollContentBackground / scrollDismissesKeyboard — делаем то же через UIKit.
            UITableView.appearance().backgroundColor = .clear
            UIScrollView.appearance().keyboardDismissMode = .interactive
        }
        if #available(iOS 26, *) { return }
        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

// Свой «назад» в панели отключает свайп-назад; возвращаем его.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

// MARK: - Пузырь с «хвостиком»

/// Форма пузыря как в Telegram: большие скругления, «прижатые» углы внутри группы
/// и хвостик у последнего сообщения группы (рисуется за пределами rect со стороны отправителя).
struct BubbleShape: Shape {
    var out: Bool
    var first: Bool
    var last: Bool
    var tail: Bool

    func path(in rect: CGRect) -> Path {
        let R = min(DS.rBubble, rect.height / 2, rect.width / 2)
        let s = min(DS.rBubbleTight, R)
        let tl = R
        let tr = first ? R : s
        let br = last ? R : s
        let bl = R
        let minX = rect.minX, minY = rect.minY, maxX = rect.maxX, maxY = rect.maxY
        var p = Path()
        p.move(to: CGPoint(x: minX + tl, y: minY))
        p.addLine(to: CGPoint(x: maxX - tr, y: minY))
        p.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + tr), radius: tr)
        if tail {
            p.addLine(to: CGPoint(x: maxX, y: maxY - 14))
            p.addCurve(to: CGPoint(x: maxX + 6, y: maxY),
                       control1: CGPoint(x: maxX, y: maxY - 5),
                       control2: CGPoint(x: maxX + 2.5, y: maxY - 1.2))
            p.addCurve(to: CGPoint(x: maxX - 12, y: maxY - 0.6),
                       control1: CGPoint(x: maxX + 1, y: maxY + 0.4),
                       control2: CGPoint(x: maxX - 6, y: maxY + 0.2))
            p.addLine(to: CGPoint(x: minX + bl, y: maxY))
        } else {
            p.addLine(to: CGPoint(x: maxX, y: maxY - br))
            p.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - br, y: maxY), radius: br)
            p.addLine(to: CGPoint(x: minX + bl, y: maxY))
        }
        p.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - bl), radius: bl)
        p.addLine(to: CGPoint(x: minX, y: minY + tl))
        p.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + tl, y: minY), radius: tl)
        p.closeSubpath()
        if out { return p }
        let t = CGAffineTransform(translationX: minX + maxX, y: 0).scaledBy(x: -1, y: 1)
        return p.applying(t)
    }
}

// MARK: - Галочки как в Telegram/Android: ✓ отправлено, ✓✓ прочитано

struct TickShape: Shape {
    var double: Bool
    func path(in r: CGRect) -> Path {
        let h = r.height
        var p = Path()
        func check(_ dx: CGFloat) {
            p.move(to: CGPoint(x: r.minX + dx + h * 0.08, y: r.minY + h * 0.56))
            p.addLine(to: CGPoint(x: r.minX + dx + h * 0.36, y: r.minY + h * 0.84))
            p.addLine(to: CGPoint(x: r.minX + dx + h * 0.96, y: r.minY + h * 0.20))
        }
        check(0)
        if double { check(h * 0.40) }
        return p
    }
}

struct Ticks: View {
    let read: Bool
    var color: Color = .white
    var size: CGFloat = 11
    var body: some View {
        TickShape(double: read)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.2, size * 0.15), lineCap: .round, lineJoin: .round))
            .frame(width: read ? size * 1.42 : size * 1.02, height: size)
    }
}

/// Анимированные точки «печатает…».
struct TypingDots: View {
    var color: Color = .vViolet
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.3)) { tl in
            let phase = Int(tl.date.timeIntervalSinceReferenceDate / 0.3) % 3
            HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(color)
                        .frame(width: 4, height: 4)
                        .opacity(i == phase ? 1 : 0.35)
                        .scaleEffect(i == phase ? 1.15 : 0.9)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: phase)
        }
    }
}
