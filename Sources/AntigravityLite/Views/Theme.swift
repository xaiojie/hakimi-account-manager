import AppKit
import SwiftUI

/// Original "Obsidian Studio" design system for Antigravity Lite:
/// Warm Carbon graphite surfaces + Solar Tangerine signature accent + Crisp Mint telemetry.
/// Zero live backdrop blurs and zero GeometryReaders -> locked 60/120fps window dragging.
enum StudioTheme {
    // Surfaces (Neutral Warm Carbon — zero navy/blue tint)
    static let canvas = Color(red: 0.051, green: 0.051, blue: 0.059)          // #0D0D0F
    static let surface = Color(red: 0.086, green: 0.086, blue: 0.098)         // #161619
    static let surfaceElevated = Color(red: 0.114, green: 0.114, blue: 0.129) // #1D1D21
    static let surfaceWell = Color(red: 0.071, green: 0.071, blue: 0.082)     // #121215
    static let surfaceHover = Color(red: 0.145, green: 0.145, blue: 0.165)    // #25252A

    // Hairline Borders
    static let hairline = Color.white.opacity(0.11)
    static let hairlineStrong = Color.white.opacity(0.20)

    // Signature Accents (Solar Tangerine + Crisp Mint)
    static let solar = Color(red: 1.000, green: 0.435, blue: 0.188)           // #FF6F30
    static let amber = Color(red: 0.980, green: 0.659, blue: 0.145)           // #FAA825
    static let mint = Color(red: 0.176, green: 0.831, blue: 0.655)            // #2DD4A7
    static let coral = Color(red: 0.961, green: 0.314, blue: 0.357)           // #F5505B
    static let iris = Color(red: 0.620, green: 0.490, blue: 0.980)            // #9E7DFA
    static let sky = Color(red: 0.282, green: 0.725, blue: 0.961)             // #48B9F5

    static let solarGradient = LinearGradient(
        colors: [solar, amber],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // Typography (High-legibility luminance even at 25% card opacity over bright wallpapers)
    static let inkPrimary = Color(red: 0.985, green: 0.985, blue: 0.992)      // #FBFBFD
    static let inkSecondary = Color(red: 0.845, green: 0.855, blue: 0.885)    // #D7DAE2
    static let inkMuted = Color(red: 0.720, green: 0.735, blue: 0.775)        // #B8BCC6

    /// Adaptive card fill: uses deep obsidian ink at low opacity so bright wallpapers never wash out text,
    /// smoothly blending to warm carbon graphite at higher opacities (zero blur, zero GPU overhead).
    static func cardSurface(opacity: Double) -> Color {
        let clamped = max(0.25, min(1.0, opacity))
        let t = max(0.0, min(1.0, (clamped - 0.25) / 0.75))
        let r = 0.028 + (0.086 - 0.028) * t
        let g = 0.028 + (0.086 - 0.028) * t
        let b = 0.038 + (0.098 - 0.038) * t
        // Floor effective alpha slightly higher on ultra-translucent settings so white/silver small text stays sharp
        let effectiveAlpha = max(0.38, clamped)
        return Color(red: r, green: g, blue: b).opacity(effectiveAlpha)
    }

    static func cardElevated(opacity: Double) -> Color {
        let clamped = max(0.25, min(1.0, opacity))
        let t = max(0.0, min(1.0, (clamped - 0.25) / 0.75))
        let r = 0.045 + (0.114 - 0.045) * t
        let g = 0.045 + (0.114 - 0.045) * t
        let b = 0.060 + (0.129 - 0.060) * t
        let effectiveAlpha = max(0.46, min(1.0, clamped + 0.08))
        return Color(red: r, green: g, blue: b).opacity(effectiveAlpha)
    }

    /// Loads the built-in default wallpaper bundled in either the macOS `.app` or SwiftPM module resources.
    static func loadDefaultWallpaper() -> NSImage? {
        if let url = Bundle.main.url(forResource: "default-wallpaper", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.module.url(forResource: "default-wallpaper", withExtension: "jpg", subdirectory: "Resources"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }

    static func quotaColor(for percentage: Int) -> Color {
        if percentage >= 60 { return mint }
        if percentage >= 25 { return amber }
        return coral
    }

    static func avatarColor(for email: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.96, green: 0.45, blue: 0.24), // tangerine
            Color(red: 0.18, green: 0.80, blue: 0.64), // mint
            Color(red: 0.94, green: 0.66, blue: 0.18), // gold
            Color(red: 0.68, green: 0.50, blue: 0.98), // iris
            Color(red: 0.94, green: 0.38, blue: 0.56), // rose
            Color(red: 0.34, green: 0.76, blue: 0.94)  // sky
        ]
        var hash = 5381
        for byte in email.lowercased().utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        return palette[abs(hash) % palette.count]
    }

    static func monogram(for email: String, notes: String?) -> String {
        if let note = notes?.trimmingCharacters(in: .whitespacesAndNewlines), let first = note.first {
            return String(first).uppercased()
        }
        if let first = email.trimmingCharacters(in: .whitespacesAndNewlines).first {
            return String(first).uppercased()
        }
        return "A"
    }

    static func tierColors(for tier: String) -> (bg: Color, fg: Color) {
        switch tier.uppercased() {
        case "ULTRA": return (iris.opacity(0.20), iris)
        case "PRO": return (solar.opacity(0.18), amber)
        default: return (Color.white.opacity(0.08), inkSecondary)
        }
    }
}

/// Pure GPU circular telemetry ring (zero GeometryReader, silky smooth during drag/resize).
struct QuotaRingView: View {
    let percentage: Int
    let size: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        let fraction = max(0.0, min(1.0, Double(percentage) / 100.0))
        let color = StudioTheme.quotaColor(for: percentage)
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.09), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(percentage)")
                .font(.system(size: size * 0.28, weight: .bold, design: .monospaced))
                .foregroundStyle(percentage >= 60 ? StudioTheme.inkPrimary : color)
        }
        .frame(width: size, height: size)
    }
}

/// Zero-GeometryReader GPU horizontal meter bar.
struct FastMeterBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        let clamped = max(0, min(1, fraction))
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.08))
            Capsule()
                .fill(color)
                .scaleEffect(x: clamped, y: 1, anchor: .leading)
        }
        .frame(height: height)
        .clipped()
    }
}

struct StudioIconButton: View {
    let systemName: String
    let tooltip: String
    var tint: Color = StudioTheme.inkSecondary
    var hoverTint: Color = StudioTheme.inkPrimary
    var isProminent: Bool = false
    var isLoading: Bool = false
    var size: CGFloat = 30
    var action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(isProminent ? .black.opacity(0.88) : (hovered ? hoverTint : tint))
                }
            }
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isProminent
                            ? AnyShapeStyle(StudioTheme.solarGradient)
                            : AnyShapeStyle(hovered ? StudioTheme.surfaceHover : StudioTheme.surfaceElevated)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isProminent ? Color.clear : StudioTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tooltip)
    }
}

/// Configures the macOS window once for native dark carbon background and smooth background dragging.
struct WindowPerformanceConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.backgroundColor = NSColor(red: 0.051, green: 0.051, blue: 0.059, alpha: 1.0)
            window.appearance = NSAppearance(named: .darkAqua)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Unified Modal & Control Primitives (Zero System-Blue Clashes)

struct StudioSheetHeader: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var badgeText: String? = nil
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(StudioTheme.solarGradient)
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.black.opacity(0.9))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if let badgeText {
                Text(badgeText)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(StudioTheme.solar.opacity(0.18), in: Capsule())
                    .foregroundStyle(StudioTheme.amber)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(StudioTheme.inkMuted)
                    .frame(width: 26, height: 26)
                    .background(StudioTheme.surfaceElevated, in: Circle())
                    .overlay(Circle().stroke(StudioTheme.hairline))
            }
            .buttonStyle(.plain)
        }
    }
}

struct StudioPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var isLoading: Bool = false
    var isDisabled: Bool = false
    var compact: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .bold))
            }
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 5.5 : 7.5)
            .background(
                isDisabled ? AnyShapeStyle(StudioTheme.surfaceHover) : AnyShapeStyle(StudioTheme.solarGradient),
                in: RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
            )
            .foregroundStyle(isDisabled ? StudioTheme.inkMuted : .black.opacity(0.9))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
    }
}

struct StudioSecondaryButton: View {
    let title: String
    var systemImage: String? = nil
    var isDisabled: Bool = false
    var compact: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
            }
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 5.5 : 7.5)
            .background(
                hovered ? StudioTheme.surfaceHover : StudioTheme.surfaceElevated,
                in: RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
                    .stroke(StudioTheme.hairlineStrong, lineWidth: 1)
            )
            .foregroundStyle(isDisabled ? StudioTheme.inkMuted : StudioTheme.inkPrimary)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovered = $0 }
    }
}

struct StudioTextInput: View {
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false
    var monospaced: Bool = false

    var body: some View {
        Group {
            if isSecure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textFieldStyle(.plain)
        .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 12.5))
        .foregroundStyle(StudioTheme.inkPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudioTheme.hairlineStrong, lineWidth: 1))
    }
}

struct StudioSegmentBar<T: Hashable>: View {
    let items: [(value: T, label: String, icon: String?)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                let active = selection == item.value
                Button {
                    selection = item.value
                } label: {
                    HStack(spacing: 5) {
                        if let icon = item.icon {
                            Image(systemName: icon)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(item.label)
                            .font(.system(size: 12, weight: active ? .bold : .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        active ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(Color.clear),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .foregroundStyle(active ? .black.opacity(0.9) : StudioTheme.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(StudioTheme.hairline))
    }
}

/// Renders a cached real Google account profile photo clipped cleanly to either a circle or rounded squircle,
/// gracefully falling back to a color-coded monogram when the avatar hasn't loaded yet.
struct AccountAvatarView: View {
    let email: String
    let notes: String?
    let image: NSImage?
    var size: CGFloat = 34
    var cornerRadius: CGFloat? = nil // nil = circle
    var ringColor: Color? = nil
    var ringWidth: CGFloat = 1.8

    var body: some View {
        let accent = StudioTheme.avatarColor(for: email)
        let border = ringColor ?? accent.opacity(image == nil ? 0.38 : 0.45)

        ZStack {
            if let image {
                if let radius = cornerRadius {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .stroke(border, lineWidth: ringWidth)
                        )
                } else {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(border, lineWidth: ringWidth))
                }
            } else {
                if let radius = cornerRadius {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(accent.opacity(0.18))
                        .frame(width: size, height: size)
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .stroke(border, lineWidth: ringWidth)
                        )
                } else {
                    Circle()
                        .fill(accent.opacity(0.18))
                        .frame(width: size, height: size)
                        .overlay(Circle().stroke(border, lineWidth: ringWidth))
                }

                Text(StudioTheme.monogram(for: email, notes: notes))
                    .font(.system(size: max(11, size * 0.39), weight: .bold))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
    }
}
