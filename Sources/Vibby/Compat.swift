import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Мелкие модификаторы, которых нет на iOS 15

extension View {
    /// iOS 16+: свайп по списку закрывает клавиатуру. На iOS 15 то же делает UIScrollView.appearance (см. VibbyApp).
    @ViewBuilder
    func dismissKeyboardInteractively() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
    }

    /// iOS 17+: лента сразу открывается внизу. На более старых версиях прокрутка делается вручную.
    @ViewBuilder
    func startAtBottom() -> some View {
        if #available(iOS 17.0, *) {
            self.defaultScrollAnchor(.bottom)
        } else {
            self
        }
    }

    /// iOS 16+: убирает серый фон у Form/List. На iOS 15 это делает UITableView.appearance (см. VibbyApp).
    @ViewBuilder
    func clearFormBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}


extension View {
    /// iOS 16+: убрать фон у List/Form; на iOS 15 прозрачность задаёт UITableView.appearance (AppChrome).
    @ViewBuilder
    func clearListBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }

    /// iOS 16+: скрыть таб-бар на экране. На iOS 15 таб-бар остаётся виден.
    @ViewBuilder
    func hideTabBarCompat() -> some View {
        if #available(iOS 16.0, *) {
            self.toolbar(.hidden, for: .tabBar)
        } else {
            self
        }
    }

    /// iOS 16+: нижний лист половинной высоты; на iOS 15 — обычный лист.
    @ViewBuilder
    func sheetDetentsCompat() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        } else {
            self
        }
    }

    /// iOS 16+: разделитель строки списка начинается с отступа под аватар.
    @ViewBuilder
    func separatorInsetCompat(_ x: CGFloat) -> some View {
        if #available(iOS 16.0, *) {
            self.alignmentGuide(.listRowSeparatorLeading) { _ in x }
        } else {
            self
        }
    }

    /// iOS 17+: пульсация символа.
    @ViewBuilder
    func symbolPulseCompat() -> some View {
        if #available(iOS 17.0, *) {
            self.symbolEffect(.pulse)
        } else {
            self
        }
    }

    /// iOS 17+: плавная смена символа; ниже — без анимации.
    @ViewBuilder
    func symbolReplaceCompat() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }

    /// Замена navigationDestination(isPresented:) для NavigationView.
    func pushCompat<D: View>(isActive: Binding<Bool>, @ViewBuilder _ destination: @escaping () -> D) -> some View {
        self.background(
            NavigationLink(destination: destination(), isActive: isActive) { EmptyView() }
                .hidden()
        )
    }

    /// Выбор фото листом (замена .photosPicker из iOS 16).
    func photosSheet(isPresented: Binding<Bool>, limit: Int, onPicked: @escaping ([Data]) -> Void) -> some View {
        self.sheet(isPresented: isPresented) {
            PHPickerSheet(limit: limit) { datas in
                isPresented.wrappedValue = false
                if !datas.isEmpty { onPicked(datas) }
            }
            .ignoresSafeArea()
        }
    }
}

/// Замена LabeledContent (iOS 16+).
struct InfoRow: View {
    let title: String
    let value: String
    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }
    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Разрешение на микрофон

func requestMicPermission() async -> Bool {
    if #available(iOS 17.0, *) {
        return await AVAudioApplication.requestRecordPermission()
    }
    return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
        AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
    }
}

// MARK: - Выбор фото (замена PhotosPicker из iOS 16)

struct PHPickerSheet: UIViewControllerRepresentable {
    let limit: Int
    let done: ([Data]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var c = PHPickerConfiguration()
        c.filter = .images
        c.selectionLimit = limit
        let p = PHPickerViewController(configuration: c)
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(done) }

    final class Coord: NSObject, PHPickerViewControllerDelegate {
        let done: ([Data]) -> Void
        init(_ done: @escaping ([Data]) -> Void) { self.done = done }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let providers = results.map { $0.itemProvider }
                .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
            let done = self.done
            if providers.isEmpty {
                done([])
                return
            }
            Task {
                var out: [Data] = []
                for p in providers {
                    if let d = await Coord.load(p) { out.append(d) }
                }
                await MainActor.run { done(out) }
            }
        }

        private static func load(_ p: NSItemProvider) async -> Data? {
            await withCheckedContinuation { (c: CheckedContinuation<Data?, Never>) in
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in
                    c.resume(returning: d)
                }
            }
        }
    }
}

/// Кнопка, открывающая системный выбор фото. Отдаёт исходные данные выбранных картинок.
struct PhotoPickerButton<Label: View>: View {
    let limit: Int
    let onPicked: ([Data]) -> Void
    let label: () -> Label
    @State private var show = false

    init(limit: Int, onPicked: @escaping ([Data]) -> Void, @ViewBuilder label: @escaping () -> Label) {
        self.limit = limit
        self.onPicked = onPicked
        self.label = label
    }

    var body: some View {
        Button { show = true } label: { label() }
            .sheet(isPresented: $show) {
                PHPickerSheet(limit: limit) { datas in
                    show = false
                    if !datas.isEmpty { onPicked(datas) }
                }
                .ignoresSafeArea()
            }
    }
}

// MARK: - Многострочное поле ввода (замена TextField(axis: .vertical) из iOS 16)

private final class AutoTextView: UITextView {
    var onWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        if abs(bounds.width - lastWidth) > 0.5 {
            lastWidth = bounds.width
            onWidthChange?()
        }
    }
}

struct GrowingTextField: View {
    let placeholder: String
    @Binding var text: String
    @Binding var focused: Bool
    var maxLines = 5
    @State private var height: CGFloat = 22

    private var font: UIFont { .preferredFont(forTextStyle: .body) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .foregroundColor(Color(.placeholderText))
                    .allowsHitTesting(false)
            }
            GrowingTextView(text: $text, focused: $focused, height: $height,
                            maxHeight: font.lineHeight * CGFloat(maxLines) + 2)
                .frame(height: height)
        }
    }
}

private struct GrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var height: CGFloat
    let maxHeight: CGFloat

    func makeUIView(context: Context) -> UITextView {
        let tv = AutoTextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.font = .preferredFont(forTextStyle: .body)
        tv.adjustsFontForContentSizeCategory = true
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.isScrollEnabled = false
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.onWidthChange = { [weak tv, weak coordinator = context.coordinator] in
            guard let tv else { return }
            coordinator?.recalc(tv)
        }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        if tv.text != text {
            tv.text = text
            context.coordinator.recalc(tv)
        }
        if focused, !tv.isFirstResponder {
            DispatchQueue.main.async { tv.becomeFirstResponder() }
        } else if !focused, tv.isFirstResponder {
            DispatchQueue.main.async { tv.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingTextView
        init(_ p: GrowingTextView) { parent = p }

        func recalc(_ tv: UITextView) {
            let w = tv.bounds.width
            guard w > 0 else { return }
            let content = tv.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
            let h = min(max(content, tv.font?.lineHeight ?? 20), parent.maxHeight)
            tv.isScrollEnabled = content > parent.maxHeight
            if abs(parent.height - h) > 0.5 {
                DispatchQueue.main.async { self.parent.height = h }
            }
        }

        func textViewDidChange(_ tv: UITextView) {
            parent.text = tv.text
            recalc(tv)
        }

        func textViewDidBeginEditing(_ tv: UITextView) {
            DispatchQueue.main.async { self.parent.focused = true }
        }

        func textViewDidEndEditing(_ tv: UITextView) {
            DispatchQueue.main.async { self.parent.focused = false }
        }
    }
}
