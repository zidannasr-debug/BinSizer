import SwiftUI
import UIKit
import ImageIO

// MARK: - Design system: one visual language for every screen
//
// Colours adapt to light and dark mode. Numbers use the rounded design, text uses the system font.
// Every card, button, chip, empty state and loading state in the app comes from here.

enum DS {
    // Brand
    static let green = Color(light: Color(red: 0.09, green: 0.30, blue: 0.20), dark: Color(red: 0.34, green: 0.72, blue: 0.50))
    static let greenSolid = Color(red: 0.09, green: 0.30, blue: 0.20)          // fills behind white text, both modes
    static let orange = Color(red: 0.93, green: 0.49, blue: 0.13)

    // Meaning
    static let success = Color(light: Color(red: 0.16, green: 0.56, blue: 0.33), dark: Color(red: 0.36, green: 0.80, blue: 0.50))
    static let warning = Color(light: Color(red: 0.85, green: 0.55, blue: 0.08), dark: Color(red: 1.00, green: 0.76, blue: 0.28))
    static let danger = Color(light: Color(red: 0.78, green: 0.27, blue: 0.18), dark: Color(red: 1.00, green: 0.45, blue: 0.38))

    // Surfaces
    static let canvas = Color(.systemGroupedBackground)
    static let surface = Color(.secondarySystemGroupedBackground)
    static let sunken = Color(.tertiarySystemFill)
    static let hairline = Color(.separator).opacity(0.35)

    // Camera screen (always on a dark picture)
    static let glassStroke = Color.white.opacity(0.14)
    static let camGood = Color(red: 0.35, green: 0.85, blue: 0.50)
    static let camWarn = Color(red: 1.0, green: 0.78, blue: 0.25)

    // Shape and space
    static let radius: CGFloat = 16
    static let radiusSmall: CGFloat = 11
    static let pad: CGFloat = 16
    static let gap: CGFloat = 14

    // Motion: springs, or nothing when the phone asks for less motion
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
    static let quick = Animation.spring(response: 0.25, dampingFraction: 0.9)
}

extension Color {
    /// A colour with a separate shade for dark mode.
    init(light: Color, dark: Color) {
        self.init(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
    }
}

// MARK: - Motion helpers

extension View {
    /// withAnimation that respects Reduce Motion.
    func motion<V: Equatable>(_ animation: Animation = DS.spring, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let animation: Animation
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduce ? nil : animation, value: value)
    }
}

/// Run a change with an animation unless Reduce Motion is on.
func animate(_ animation: Animation = DS.spring, _ change: () -> Void) {
    if UIAccessibility.isReduceMotionEnabled { change() } else { withAnimation(animation, change) }
}

// MARK: - Haptics

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func shutter() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
}

// MARK: - Surfaces

struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat = DS.radius
    func body(content: Content) -> some View {
        content
            .background(DS.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.05), radius: 10, x: 0, y: 4)
    }
}

extension View {
    /// The one card look used across the app.
    func cardStyle(radius: CGFloat = DS.radius) -> some View { modifier(CardBackground(radius: radius)) }

    /// Dark glass bar for the camera screen.
    func glass(radius: CGFloat = DS.radiusSmall) -> some View {
        self.background(.ultraThinMaterial.opacity(0.92), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.glassStroke, lineWidth: 0.5))
            .environment(\.colorScheme, .dark)
    }

    func glassCapsule() -> some View {
        self.background(.ultraThinMaterial.opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(DS.glassStroke, lineWidth: 0.5))
            .environment(\.colorScheme, .dark)
    }
}

// MARK: - Buttons

/// Press feedback for any tappable card or pill: a small spring scale.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, scale: scale)
    }
    private struct PressBody: View {
        @Environment(\.accessibilityReduceMotion) private var reduce
        let configuration: Configuration
        let scale: CGFloat
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduce ? scale : 1)
                .opacity(configuration.isPressed ? 0.88 : 1)
                .animation(reduce ? nil : DS.quick, value: configuration.isPressed)
        }
    }
}

/// Main action: full width, brand green.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(DS.greenSolid.opacity(enabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed && !UIAccessibility.isReduceMotionEnabled ? 0.98 : 1)
            .animation(DS.quick, value: configuration.isPressed)
    }
}

/// Small rounded pill used for filters and toggles.
struct Pill: View {
    let title: String
    var systemImage: String? = nil
    var on: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage { Image(systemName: systemImage) }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 11).padding(.vertical, 7)
        .foregroundStyle(on ? Color.white : Color.primary)
        .background(on ? AnyShapeStyle(DS.greenSolid) : AnyShapeStyle(DS.surface), in: Capsule())
        .overlay(Capsule().strokeBorder(DS.hairline, lineWidth: on ? 0 : 0.5))
    }
}

// MARK: - States: empty, error, loading

struct StateView: View {
    let icon: String
    let title: String
    var message: String? = nil
    var tint: Color = .secondary
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @State private var shown = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 68, height: 68)
                .background(tint.opacity(0.12), in: Circle())
                .symbolEffect(.bounce, value: shown)
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent).tint(DS.greenSolid).controlSize(.regular)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 8)
        .onAppear { animate(.easeOut(duration: 0.3)) { shown = true } }
        .accessibilityElement(children: .combine)
    }
}

/// Grey placeholder blocks with a soft moving shine while data loads.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var phase: CGFloat = -1
    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduce {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.6)
                            .offset(x: phase * g.size.width * 1.6)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard !reduce else { return }
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

struct SkeletonBlock: View {
    var height: CGFloat = 14
    var width: CGFloat? = nil
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(DS.sunken)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// A card-shaped placeholder: title line, a big number row and a few bars.
struct SkeletonCard: View {
    var rows: Int = 3
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SkeletonBlock(height: 16, width: 120)
            HStack(spacing: 16) {
                SkeletonBlock(height: 34)
                SkeletonBlock(height: 34)
            }
            ForEach(0..<rows, id: \.self) { _ in SkeletonBlock(height: 12) }
        }
        .padding(DS.pad)
        .cardStyle()
        .modifier(Shimmer())
        .accessibilityLabel(tr("بيحمّل", "Loading"))
    }
}

// MARK: - Images from the PC: downsampled and kept in memory

/// Loads a photo from the PC once, shrinks it to the size it is shown at (a 12 MP photo would otherwise
/// take ~48 MB of memory), and keeps it for the next time the same screen opens.
final class ImageStore {
    static let shared = ImageStore()
    private let cache = NSCache<NSString, UIImage>()
    private init() { cache.totalCostLimit = 180 * 1024 * 1024 }

    func image(_ url: URL, maxPixel: Int) async -> UIImage? {
        let key = (url.absoluteString + "#\(maxPixel)") as NSString
        if let hit = cache.object(forKey: key) { return hit }
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { return nil }
        let img = await Task.detached(priority: .userInitiated) { ImageStore.downsample(data, maxPixel: maxPixel) }.value
        if let img {
            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
            cache.setObject(img, forKey: key, cost: cost)
        }
        return img
    }

    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else { return nil }
        let thumb = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                     kCGImageSourceCreateThumbnailWithTransform: true,
                     kCGImageSourceShouldCacheImmediately: true,
                     kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// AsyncImage replacement that uses ImageStore and fades the picture in.
struct RemoteImage<Content: View, Placeholder: View>: View {
    let url: URL?
    var maxPixel: Int = 2048
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var image: UIImage? = nil
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                content(Image(uiImage: image)).transition(.opacity)
            } else if failed {
                placeholder().overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { failed = true; return }
            let img = await ImageStore.shared.image(url, maxPixel: maxPixel)
            animate(.easeOut(duration: 0.25)) {
                image = img
                failed = img == nil
            }
        }
    }
}

// MARK: - Section title used above groups of cards

struct SectionTitle: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }
}
