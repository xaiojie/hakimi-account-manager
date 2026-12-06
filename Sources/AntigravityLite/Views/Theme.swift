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
    static let hairline = Color.white.opacity(0.075)
    static let hairlineStrong = Color.white.opacity(0.14)

    // Signature Accents (Solar Tangerine + Crisp Mint)
    static let solar = Color(red: 1.000, green: 0.435, blue: 0.188)           // #FF6F30
    static let amber = Color(red: 0.980, green: 0.659, blue: 0.145)           // #FAA825
    static let mint = Color(red: 0.176, green: 0.831, blue: 0.655)            // #2DD4A7
    static let coral = Color(red: 0.961, green: 0.314, blue: 0.357)           // #F5505B
    static let iris = Color(red: 0.620, green: 0.490, blue: 0.980)            // #9E7DFA

    static let solarGradient = LinearGradient(
        colors: [solar, amber],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // Typography
    static let inkPrimary = Color(red: 0.965, green: 0.965, blue: 0.973)      // #F6F6F8
    static let inkSecondary = Color(red: 0.635, green: 0.635, blue: 0.675)    // #A2A2AC
    static let inkMuted = Color(red: 0.440, green: 0.440, blue: 0.480)        // #70707A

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
