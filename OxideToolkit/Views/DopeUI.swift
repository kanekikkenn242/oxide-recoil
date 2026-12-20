import SwiftUI
import UIKit
import ImageIO
import Combine

// MARK: - Haptics (MTGlassSwitch / MTLiquidSegmentedControl / MTTabButton)

enum MTHaptics {
    static func select() {
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
    }

    static func tap() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

// MARK: - MTGlassView / MTCutCornerGlassView

/// Cut-corner card used by the evergarden injector rows.
struct CutCornerShape: Shape {
    var cut: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let c = min(cut, min(rect.width, rect.height) / 3)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
        p.addLine(to: CGPoint(x: rect.maxX - c, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
        p.closeSubpath()
        return p
    }
}

/// Port of MTGlassView: blur surface, tint, gloss gradient, specular edge and
/// rim. `MTTabGlassView` adds the pastel wash and accent focus; both are the
/// same stack with different parameters here.
struct MTGlassBackground: View {
    var radius: CGFloat = 18
    var cut: CGFloat = 0
    var tint: Color? = nil
    var focused: Bool = false
    var fill: Double = 0.14
    var stroke: Double = 0.20

    private var shape: AnyShape {
        cut > 0
            ? AnyShape(CutCornerShape(cut: cut))
            : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    var body: some View {
        let s = shape
        ZStack {
            s.fill(.ultraThinMaterial)
            s.fill(Color(hex: 0x0C0C10).opacity(0.35))
            if let tint {
                s.fill(tint.opacity(focused ? 0.15 : 0.06))
            }
            s.fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(fill),
                        Color.clear,
                        Color.white.opacity(fill * 0.35)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            s.fill(
                LinearGradient(
                    colors: [Color.white.opacity(focused ? 0.16 : 0.10), Color.clear],
                    startPoint: .top,
                    endPoint: .center
                )
            )
            s.stroke(Color.white.opacity(focused ? stroke + 0.26 : stroke), lineWidth: 0.7)
            if focused, let tint {
                s.stroke(tint.opacity(0.55), lineWidth: 1.1)
            }
        }
        .compositingGroup()
        .shadow(
            color: Color.black.opacity(focused ? 0.34 : 0.22),
            radius: focused ? 18 : 14,
            y: focused ? 8 : 6
        )
    }
}

private struct GlassSurface: ViewModifier {
    var radius: CGFloat
    var cut: CGFloat
    var opacity: Double
    var tint: Color?
    var focused: Bool

    func body(content: Content) -> some View {
        content.background(
            MTGlassBackground(
                radius: radius,
                cut: cut,
                tint: tint,
                focused: focused,
                fill: opacity
            )
        )
    }
}

extension View {
    func dopeGlass(
        radius: CGFloat = 18,
        cut: CGFloat = 0,
        opacity: Double = 0.14,
        tint: Color? = nil,
        focused: Bool = false
    ) -> some View {
        modifier(
            GlassSurface(
                radius: radius,
                cut: cut,
                opacity: opacity,
                tint: tint,
                focused: focused
            )
        )
    }
}

/// Port of MTGlassButton: pressed state lifts the accent and adds the
/// specular rim the injector uses on theme/banner buttons.
struct MTGlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 16
    var cut: CGFloat = 0
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                MTGlassBackground(
                    radius: radius,
                    cut: cut,
                    tint: tint ?? .white,
                    focused: configuration.isPressed,
                    fill: configuration.isPressed ? 0.22 : 0.12
                )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: configuration.isPressed)
    }
}

// MARK: - MTBannerPanelView

/// Port of MTBannerPanelView: the banner frame owns the relief gradient and the
/// specular border, the content just fills it. Shadow radius 26, gradient
/// locations, and a slightly larger corner radius matching the injector layout.
struct MTBannerPanel<Content: View>: View {
    var radius: CGFloat = 26
    @ViewBuilder var content: Content

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 72)
                .allowsHitTesting(false)
            }
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.38),
                                Color.white.opacity(0.05),
                                Color.white.opacity(0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            )
            .compositingGroup()
            .shadow(color: Color.black.opacity(0.42), radius: 26, y: 12)
    }
}

// MARK: - Animated banner (the injector ships animated GIF banners)

enum GIFResource: String {
    case bkebe = "bkebe"
    case dope1black = "dope1black"
    case dope2white = "dope2white"
    case evergarden2 = "evergarden2"
    case eyesbanner = "eyesbanner"

    /// Every banner GIF that is actually bundled with the app. Keeping this
    /// list limited to real files means the picker never offers an option
    /// whose preview would render empty.
    static let allBanners: [GIFResource] = [
        .bkebe, .dope1black, .dope2white, .evergarden2, .eyesbanner
    ]

    static func fromString(_ s: String) -> GIFResource {
        let name = (s as NSString).deletingPathExtension.lowercased()
        return GIFResource(rawValue: name) ?? .bkebe
    }

    var fileName: String { "\(rawValue).gif" }

    var title: String {
        switch self {
        case .bkebe: return "Banner animado"
        case .dope1black: return "WA Business - Black"
        case .dope2white: return "WA Business - White"
        case .evergarden2: return "WA Business 8.0"
        case .eyesbanner: return "Eyes Banner"
        }
    }
}

struct AnimatedGIFView: View {
    let resource: GIFResource
    var aspect: CGFloat = 16 / 9

    @State private var images: [UIImage] = []
    @State private var duration: Double = 0
    @State private var frame = 0

    var body: some View {
        Group {
            if images.isEmpty {
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.white.opacity(0.06))
                    .overlay {
                        Image(systemName: "film.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                    }
            } else {
                Image(uiImage: images[frame % images.count])
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(aspect, contentMode: .fill)
        .clipped()
        .onAppear { load() }
        .onChange(of: resource) { value in load(value) }
        .onReceive(
            Timer.publish(
                every: images.isEmpty ? 0.1 : max(0.03, duration / Double(images.count)),
                on: .main,
                in: .common
            ).autoconnect()
        ) { _ in
            guard !images.isEmpty else { return }
            frame = (frame + 1) % images.count
        }
    }

    private func load() {
        load(resource)
    }

    private func load(_ resource: GIFResource) {
        let name = resource.rawValue
        guard let url = Bundle.main.url(
            forResource: name,
            withExtension: "gif"
        ),
        let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            // Fallback: show a static placeholder matching the injector's
            // resource dictionary titles when the GIF cannot be loaded.
            images = []
            duration = 0
            return
        }

        let count = CGImageSourceGetCount(source)
        var frames: [UIImage] = []
        var total: Double = 0
        for index in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: cg))
            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let gif = props?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? Double) ?? 0.1
            total += max(0.02, delay)
        }
        guard !frames.isEmpty else { return }
        images = frames
        duration = total
        frame = 0
    }
}

/// Lightweight first-frame preview used by the banner picker so opening the
/// sheet does not decode every frame of every GIF at once.
struct GIFThumbnailView: View {
    let resource: GIFResource
    var width: CGFloat = 92
    var height: CGFloat = 42

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.07))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "film.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
        )
        .onAppear(perform: load)
    }

    private func load() {
        guard image == nil else { return }
        let name = resource.rawValue
        DispatchQueue.global(qos: .userInitiated).async {
            let thumbnail: UIImage?
            if let url = Bundle.main.url(forResource: name, withExtension: "gif"),
               let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                thumbnail = UIImage(cgImage: cg)
            } else {
                thumbnail = nil
            }
            DispatchQueue.main.async {
                if let thumbnail { image = thumbnail }
            }
        }
    }
}

// MARK: - MTLiquidSegmentedControl

/// Port of MTLiquidSegmentedControl: per-segment enabled states, a chamfered
/// indicator masked out of the glass track, spring travel and selection
/// haptics. Dragging across the control changes the segment like the injector.
struct MTLiquidSegmented<Value: Hashable>: View {
    let values: [Value]
    let title: (Value) -> String
    @Binding var selection: Value
    var accent: Color = Theme.dopeBlue
    var enabled: (Value) -> Bool = { _ in true }

    var body: some View {
        GeometryReader { geo in
            let count = max(1, values.count)
            let width = geo.size.width / CGFloat(count)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: 0x0C0C10).opacity(0.32))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.12), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)

                ZStack {
                    CutCornerShape(cut: 9).fill(.ultraThinMaterial)
                    CutCornerShape(cut: 9).fill(accent.opacity(0.20))
                    CutCornerShape(cut: 9).fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.18), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    CutCornerShape(cut: 9).stroke(Color.white.opacity(0.22), lineWidth: 0.7)
                }
                .frame(width: max(0, width - 6), height: 32)
                .offset(x: CGFloat(selectedIndex) * width + 3)
                .animation(
                    .interactiveSpring(response: 0.34, dampingFraction: 0.82, blendDuration: 0.2),
                    value: selection
                )
                .shadow(color: accent.opacity(0.25), radius: 8, y: 2)

                HStack(spacing: 0) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        Button {
                            choose(value)
                        } label: {
                            Text(title(value))
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.2)
                                .foregroundStyle(value == selection ? Color.primary : Color.secondary)
                                .opacity(enabled(value) ? 1 : 0.35)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 38)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { gesture in
                        let index = Int((gesture.location.x / width).rounded(.down))
                        guard values.indices.contains(index) else { return }
                        let candidate = values[index]
                        guard enabled(candidate), candidate != selection else { return }
                        MTHaptics.select()
                        selection = candidate
                    }
            )
        }
        .frame(height: 38)
    }

    private var selectedIndex: Int {
        values.firstIndex(of: selection) ?? 0
    }

    private func choose(_ value: Value) {
        guard enabled(value) else {
            MTHaptics.warning()
            return
        }
        guard value != selection else { return }
        MTHaptics.select()
        withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.82)) {
            selection = value
        }
    }
}

// MARK: - MTGlassSwitch

/// Port of MTGlassSwitch: glossed track, specular knob, selection haptics and
/// the injector's `_knobAnimating` guard so rapid taps cannot stack springs.
/// Accessibility labels match the injector: "Ativar função" / "Ligado" / "Desligado".
struct GlassSwitch: View {
    @Binding var isOn: Bool
    var tint: Color = Theme.dopeBlue

    @Environment(\.isEnabled) private var isEnabled
    @State private var animating = false

    var body: some View {
        Button {
            guard isEnabled, !animating else { return }
            animating = true
            MTHaptics.select()
            withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                isOn.toggle()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
                animating = false
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? tint : Color.white.opacity(0.10))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.clear,
                                Color.white.opacity(0.05)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                Capsule()
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
                knob
            }
            .frame(width: 46, height: 28)
            .opacity(isEnabled ? 1 : 0.42)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Ativar função" : "Desligado")
    }

    private var knob: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color.white, Color.white.opacity(0.74)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 0.5))
            .overlay(alignment: .topLeading) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 6, height: 6)
                    .blur(radius: 0.6)
                    .offset(x: 4, y: 3)
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .shadow(color: Color.black.opacity(0.28), radius: 2, y: 1)
    }
}

// MARK: - MTTabGlassView / MTTabButton

enum DopeTab: Int, CaseIterable, Hashable {
    case functions, matches, info

    var systemImage: String {
        switch self {
        case .functions: return "square.grid.2x2.fill"
        case .matches: return "gamecontroller.fill"
        case .info: return "person.crop.circle.fill"
        }
    }

    var label: String {
        switch self {
        case .functions: return "functions"
        case .matches: return "matches"
        case .info: return "info"
        }
    }
}

/// Port of MTTabGlassView + MTTabButton: blur material, blue glass wash,
/// specular edge, rim and accent focus. The category bar stays docked at the
/// bottom at all times so Funções, Partidas and Info are always reachable
/// without a floating reveal control.
struct DopeTabBar: View {
    @Binding var selection: DopeTab

    @Environment(\.t) private var t
    @AppStorage("dope.accentHex") private var accentHex: Int = 0x6C9BFF
    @State private var dragging = false

    private let barHeight: CGFloat = 56
    private let containerHeight: CGFloat = 64

    private var accent: Color {
        // Keep the focused tab readable when the user picks the "Preto"
        // theme; a near-black accent would vanish on the dark tab bar.
        let hex = UInt32(accentHex)
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        let luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luma < 0.22 ? Theme.dopeBlue : Color(hex: hex)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let column = width / CGFloat(DopeTab.allCases.count)

            ZStack(alignment: .bottom) {
                tabBarPanel(column: column)
                    .frame(height: barHeight)
                    .frame(height: containerHeight, alignment: .bottom)
            }
            .frame(width: width, height: containerHeight, alignment: .bottom)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { gesture in
                        if abs(gesture.translation.height) > abs(gesture.translation.width) * 1.2 {
                            return
                        }
                        dragging = true
                        let x = min(max(gesture.location.x, 0), max(width - 1, 0))
                        let index = min(
                            max(Int(x / max(column, 1)), 0),
                            DopeTab.allCases.count - 1
                        )
                        let candidate = DopeTab.allCases[index]
                        guard candidate != selection else { return }
                        MTHaptics.select()
                        withAnimation(.interactiveSpring(response: 0.30, dampingFraction: 0.84)) {
                            selection = candidate
                        }
                    }
                    .onEnded { _ in
                        dragging = false
                    }
            )
        }
        .frame(height: containerHeight)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    private func tabBarPanel(column: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(hex: 0x15243F).opacity(0.56))
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0x7EA4DE).opacity(0.34),
                            Color(hex: 0x42628F).opacity(0.18),
                            Color(hex: 0x8FA9D2).opacity(0.20)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.40),
                            Color(hex: 0x9DB9E8).opacity(0.16),
                            Color.white.opacity(0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )

            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(accent.opacity(dragging ? 0.40 : 0.30))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.20), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
                )
                .frame(width: max(0, column - 8), height: 46)
                .offset(x: CGFloat(selection.rawValue) * column + 4)
                .animation(
                    .interactiveSpring(response: 0.32, dampingFraction: 0.84, blendDuration: 0.2),
                    value: selection
                )
                .shadow(color: accent.opacity(0.28), radius: 10, y: 3)

            HStack(spacing: 0) {
                ForEach(DopeTab.allCases, id: \.rawValue) { tab in
                    Button {
                        select(tab)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 16, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                            Text(t("dope.tab.\(tab.label)"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(
                            tab == selection
                                ? Color.white
                                : Color(hex: 0xC6D2E8).opacity(0.72)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: barHeight)
        .shadow(color: Color.black.opacity(0.34), radius: 14, y: 5)
    }

    private func select(_ tab: DopeTab) {
        guard tab != selection else { return }
        MTHaptics.select()
        withAnimation(.interactiveSpring(response: 0.32, dampingFraction: 0.84)) {
            selection = tab
        }
    }
}

// MARK: - MTAvatarView

/// Port of MTAvatarView: medallion gradient, outer and inner rims, head and
/// shoulders silhouettes. The specular arc rotates slowly instead of being
/// static, which is the only motion the header leaves room for.
struct MTAvatarMedallion: View {
    var size: CGFloat = 56
    var accent: Color = Theme.dopeBlue

    @State private var spin = false

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    AngularGradient(
                        colors: [
                            accent,
                            accent.opacity(0.45),
                            Color.white.opacity(0.20),
                            accent.opacity(0.90),
                            accent
                        ],
                        center: .center
                    )
                )
            Circle()
                .fill(Color.black.opacity(0.10))
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.85), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .padding(3)
                .rotationEffect(.degrees(spin ? 360 : -90))
                .animation(.linear(duration: 7).repeatForever(autoreverses: false), value: spin)
            head
            shoulders
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.38), lineWidth: 1.2))
        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1).padding(3))
        .shadow(color: accent.opacity(0.35), radius: 12, y: 5)
        .onAppear { spin = true }
    }

    private var head: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [figure, figure.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: size * 0.19, height: size * 0.19)
            .offset(y: -size * 0.055)
    }

    private var shoulders: some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: [figure, figure.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: size * 0.40, height: size * 0.27)
            .offset(y: size * 0.22)
    }

    /// White silhouette normally; dark when the accent itself is near-white
    /// (the "Branco" theme) so the medallion never washes out.
    private var figure: Color {
        let ui = UIColor(accent)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        guard ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return .white
        }
        let luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luma > 0.78 ? Color(hex: 0x15151C) : .white
    }
}

// MARK: - MTSuccessBadgeView

struct MTGlyphShape: Shape {
    let ok: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if ok {
            p.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.52))
            p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.80))
            p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.90, y: rect.minY + rect.height * 0.22))
        } else {
            p.move(to: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.18))
            p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.82, y: rect.minY + rect.height * 0.82))
            p.move(to: CGPoint(x: rect.minX + rect.width * 0.82, y: rect.minY + rect.height * 0.18))
            p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.82))
        }
        return p
    }
}

/// Port of MTSuccessBadgeView: disc pop, ring trim and a stroke-drawn mark.
struct MTSuccessBadge: View {
    var symbol: String = "checkmark"
    var size: CGFloat = 58
    var tint: Color? = nil

    @State private var disc: CGFloat = 0
    @State private var ring: CGFloat = 0
    @State private var mark: CGFloat = 0

    private var ok: Bool { symbol != "xmark" }
    private var color: Color { tint ?? (ok ? Theme.green : Theme.red) }

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.14))
                .frame(width: size, height: size)
            Circle()
                .stroke(color.opacity(0.30), lineWidth: 1)
                .frame(width: size * 0.86, height: size * 0.86)
            Circle()
                .trim(from: 0, to: ring)
                .stroke(
                    color,
                    style: StrokeStyle(lineWidth: max(1.6, size * 0.035), lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: size * 0.92, height: size * 0.92)
            MTGlyphShape(ok: ok)
                .trim(from: 0, to: mark)
                .stroke(
                    color,
                    style: StrokeStyle(
                        lineWidth: max(2.4, size * 0.075),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                .frame(width: size * 0.34, height: size * 0.34)
        }
        .scaleEffect(0.78 + 0.22 * disc)
        .onAppear {
            withAnimation(.spring(response: 0.40, dampingFraction: 0.66)) {
                disc = 1
            }
            withAnimation(.easeOut(duration: 0.55).delay(0.08)) {
                ring = 1
            }
            withAnimation(.easeOut(duration: 0.40).delay(0.16)) {
                mark = 1
            }
        }
    }
}

// MARK: - MTProcessBadgeView

/// Port of MTProcessBadgeView: shell ring, slash and a pair of orbit layers.
/// Orbit layers rotate in opposite directions; a slashPulse opacity animates
/// in and out; the inner ring has a narrow stroke and subtle specular highlight.
struct MTProcessBadge: View {
    var size: CGFloat = 28
    var tint: Color = Theme.dopeBlue

    @State private var orbit = false
    @State private var slashPulse = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.22), lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: 0.22)
                .stroke(
                    tint,
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
                .rotationEffect(.degrees(orbit ? 360 : 0))
                .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: orbit)
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: size * 0.55, height: 1.4)
                .rotationEffect(.degrees(-45))
            Circle()
                .fill(tint)
                .frame(width: size * 0.14, height: size * 0.14)
                .offset(x: size * 0.42)
                .rotationEffect(.degrees(orbit ? 360 : 0))
                .animation(.linear(duration: 1.45).repeatForever(autoreverses: false), value: orbit)
            Capsule()
                .fill(tint.opacity(slashPulse ? 0.0 : 0.35))
                .frame(width: size * 0.40, height: 1.0)
                .offset(x: size * 0.30)
                .rotationEffect(.degrees(-45))
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: slashPulse)
        }
        .frame(width: size, height: size)
        .onAppear {
            orbit = true
            slashPulse = true
        }
    }
}

// MARK: - JGProgressHUD / ASProgressHUD

enum MTHUDKind {
    case indeterminate
    case ring(Double)
    case pie(Double)
    case bar(Double)
    case success
    case error
}

struct MTIndeterminateRing: View {
    var size: CGFloat = 40
    var tint: Color = Theme.dopeBlue

    @State private var spin = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.16), lineWidth: 3)
            Circle()
                .trim(from: 0.05, to: 0.55)
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.15), tint],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 1.05).repeatForever(autoreverses: false), value: spin)
        }
        .frame(width: size, height: size)
        .onAppear { spin = true }
    }
}

struct MTRingProgress: View {
    var progress: Double
    var size: CGFloat = 44
    var tint: Color = Theme.dopeBlue
    var showsLabel: Bool = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: 3.4)
            Circle()
                .trim(from: 0, to: CGFloat(max(0.02, min(1, progress))))
                .stroke(
                    LinearGradient(
                        colors: [tint.opacity(0.6), tint],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: 3.4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.28), value: progress)
            if showsLabel {
                Text("\(Int(min(1, max(0, progress)) * 100))%")
                    .font(.system(size: size * 0.22, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
    }
}

struct MTPieShape: Shape {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: center)
        p.addArc(
            center: center,
            radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * max(0, min(1, progress))),
            clockwise: false
        )
        p.closeSubpath()
        return p
    }
}

struct MTPieProgress: View {
    var progress: Double
    var size: CGFloat = 44
    var tint: Color = Theme.dopeBlue

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
            MTPieShape(progress: progress)
                .fill(tint.opacity(0.55))
                .animation(.easeInOut(duration: 0.28), value: progress)
            Circle()
                .fill(tint)
                .frame(width: size * 0.12, height: size * 0.12)
        }
        .frame(width: size, height: size)
    }
}

struct MTBarProgress: View {
    var progress: Double
    var tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.7), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, geo.size.width * CGFloat(min(1, max(0, progress)))))
                    .animation(.easeInOut(duration: 0.3), value: progress)
            }
        }
        .frame(height: height)
    }
}

struct MTIndeterminateBar: View {
    var tint: Color = Theme.dopeBlue

    @State private var phase: CGFloat = -0.4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.clear, tint, Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: geo.size.width * 0.35)
                    .offset(x: geo.size.width * phase)
            }
            .clipShape(Capsule())
            .onAppear {
                withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                    phase = 1.0
                }
            }
        }
        .frame(height: 4)
    }
}

/// Port of JGProgressHUD: blurred card, shadow, square/thick variants and the
/// fade-zoom entrance. Ring and pie indicators come from the injector's
/// JGProgressHUDRing/PieIndicatorView, the bar from ASBarProgressView.
struct MTHUDView: View {
    let title: String
    var detail: String? = nil
    var kind: MTHUDKind = .indeterminate
    var square: Bool = false
    var thick: Bool = true
    var tint: Color = Theme.dopeBlue

    var body: some View {
        VStack(spacing: 12) {
            indicator
            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(thick ? 20 : 15)
        .frame(minWidth: square ? 112 : 150)
        .frame(minHeight: square ? 112 : 0)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(hex: 0x0C0C10).opacity(0.40))
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.14), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.42), radius: 26, y: 12)
        .padding(.horizontal, 40)
    }

    @ViewBuilder
    private var indicator: some View {
        switch kind {
        case .indeterminate:
            MTIndeterminateRing(size: 40, tint: tint)
        case .ring(let value):
            MTRingProgress(progress: value, size: 44, tint: tint, showsLabel: true)
        case .pie(let value):
            MTPieProgress(progress: value, size: 44, tint: tint)
        case .bar(let value):
            MTBarProgress(progress: value, tint: tint)
                .frame(width: 150)
        case .success:
            MTSuccessBadge(symbol: "checkmark", size: 44, tint: tint)
        case .error:
            MTSuccessBadge(symbol: "xmark", size: 44, tint: tint)
        }
    }
}

// MARK: - ASNotificationIndicator

struct MTToast: Identifiable {
    enum Style {
        case success
        case info
        case error

        var tint: Color {
            switch self {
            case .success: return Theme.green
            case .info: return Theme.dopeBlue
            case .error: return Theme.red
            }
        }

        var symbol: String {
            switch self {
            case .success: return "checkmark"
            case .info: return "sparkles"
            case .error: return "exclamationmark"
            }
        }
    }

    let id = UUID()
    var title: String
    var message: String? = nil
    var style: Style = .info
    var icon: String? = nil
    var duration: Double = 2.6
    var action: (() -> Void)? = nil

    static func success(_ title: String, _ message: String? = nil) -> MTToast {
        MTToast(title: title, message: message, style: .success)
    }

    static func info(_ title: String, _ message: String? = nil) -> MTToast {
        MTToast(title: title, message: message, style: .info)
    }

    static func error(_ title: String, _ message: String? = nil) -> MTToast {
        MTToast(title: title, message: message, style: .error)
    }
}

/// Port of ASNotificationIndicator: one on-screen notification, auto-dismiss
/// timer, tap handler and swipe-up dismissal.
final class MTToastCenter: ObservableObject {
    @Published private(set) var toast: MTToast?

    private var dismissTask: Task<Void, Never>?

    func show(_ toast: MTToast) {
        dismissTask?.cancel()
        self.toast = toast

        switch toast.style {
        case .success: MTHaptics.success()
        case .error: MTHaptics.error()
        case .info: MTHaptics.tap()
        }

        let duration = max(0.8, toast.duration)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.dismiss()
            }
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) {
            toast = nil
        }
    }
}

struct MTToastBanner: View {
    let toast: MTToast

    private var tint: Color { toast.style.tint }
    private var icon: String { toast.icon ?? toast.style.symbol }

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(tint.opacity(0.18))
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
                if let message = toast.message {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(hex: 0x0C0C10).opacity(0.42))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.15), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
        }
        .overlay(alignment: .leading) {
            Capsule()
                .fill(tint)
                .frame(width: 3, height: 26)
                .padding(.leading, 6)
        }
        .padding(.horizontal, 16)
        .shadow(color: Color.black.opacity(0.38), radius: 18, y: 8)
    }
}

struct MTToastHost: ViewModifier {
    @ObservedObject var center: MTToastCenter

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            ZStack {
                if let toast = center.toast {
                    MTToastBanner(toast: toast)
                        .padding(.top, 6)
                        .transition(
                            .asymmetric(
                                insertion: .offset(y: -70).combined(with: .opacity),
                                removal: .offset(y: -50).combined(with: .opacity)
                            )
                        )
                        .onTapGesture {
                            toast.action?()
                            center.dismiss()
                        }
                        .gesture(
                            DragGesture(minimumDistance: 10)
                                .onEnded { value in
                                    if value.translation.height < -12 {
                                        center.dismiss()
                                    }
                                }
                        )
                        .zIndex(10)
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.8), value: center.toast?.id)
            .allowsHitTesting(center.toast != nil)
        }
    }
}

// MARK: - FCAlertView / ASStatusUDIDAlertView

/// Port of FCAlertView: bounce-in glass alert with a vector badge and up to
/// two glass buttons. Used for patch results.
struct MTGlassAlert: View {
    let symbol: String
    var title: String
    var message: String?
    var tint: Color = Theme.green
    var okTitle: String = "OK"
    var cancelTitle: String? = nil
    var onOK: () -> Void
    var onCancel: (() -> Void)? = nil

    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()

            VStack(spacing: 14) {
                MTSuccessBadge(symbol: symbol, size: 62, tint: tint)

                Text(title)
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                if let message {
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    if let cancelTitle {
                        Button {
                            MTHaptics.tap()
                            onCancel?()
                        } label: {
                            Text(cancelTitle)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                        }
                        .buttonStyle(MTGlassButtonStyle(radius: 14))
                    }

                    Button {
                        MTHaptics.tap()
                        onOK()
                    } label: {
                        Text(okTitle)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(tint)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
            .padding(22)
            .frame(maxWidth: 320)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(hex: 0x0C0C10).opacity(0.45))
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
            }
            .scaleEffect(appeared ? 1 : 0.88)
            .opacity(appeared ? 1 : 0)
            .padding(.horizontal, 30)
            .shadow(color: Color.black.opacity(0.44), radius: 30, y: 14)
        }
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                appeared = true
            }
            if symbol == "checkmark" {
                MTHaptics.success()
            } else {
                MTHaptics.error()
            }
        }
    }
}

// MARK: - Login shake (ASStatusView error transition)

struct MTShakeEffect: GeometryEffect {
    var amount: CGFloat = 9
    var shakesPerUnit: CGFloat = 4
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            CGAffineTransform(
                translationX: amount * sin(animatableData * .pi * shakesPerUnit),
                y: 0
            )
        )
    }
}

// MARK: - Small status indicator (dope's floating status badge)

struct DopeStatusHUD: View {
    let text: String
    var color: Color = .green

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .dopeGlass(radius: 14, cut: 10)
    }
}
