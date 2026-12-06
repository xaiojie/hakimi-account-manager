import AppKit
import SwiftUI

/// High-performance dark obsidian design system inspired by Cockpit Tools.
/// Intentionally avoids live NSVisualEffectView backdrop blurs and per-card drop shadows
/// so window dragging and resizing remain locked at 60/120fps on macOS.
enum CockpitTheme {
    // Core Surfaces
    static let windowBackground = Color(red: 0.043, green: 0.063, blue: 0.106)       // #0B101B
    static let sidebarBackground = Color(red: 0.055, green: 0.078, blue: 0.133)      // #0E1422
    static let surfacePanel = Color(red: 0.082, green: 0.114, blue: 0.184)           // #151D2F
    static let surfaceCard = Color(red: 0.078, green: 0.110, blue: 0.176)            // #141C2D
    static let surfaceTile = Color(red: 0.118, green: 0.157, blue: 0.239)            // #1E283D
    static let surfaceInput = Color(red: 0.067, green: 0.094, blue: 0.153)           // #111827
    static let surfacePill = Color(red: 0.110, green: 0.149, blue: 0.227)            // #1C263A

    // Borders
    static let borderSubtle = Color.white.opacity(0.08)
    static let borderMedium = Color.white.opacity(0.13)
    static let borderActive = Color(red: 0.231, green: 0.510, blue: 0.965)           // #3B82F6

    // Accents
    static let accentBlue = Color(red: 0.145, green: 0.557, blue: 0.980)             // #258EFA
    static let accentCyan = Color(red: 0.082, green: 0.722, blue: 0.855)             // #15B8DA
    static let emerald = Color(red: 0.133, green: 0.773, blue: 0.459)                // #22C575
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)                  // #F59E0B
    static let coral = Color(red: 0.937, green: 0.267, blue: 0.267)                  // #EF4444
    static let purple = Color(red: 0.659, green: 0.333, blue: 0.969)                 // #A855F7

    // Typography
    static let textPrimary = Color(red: 0.945, green: 0.961, blue: 0.988)            // #F1F5FC
    static let textSecondary = Color(red: 0.580, green: 0.639, blue: 0.745)          // #94A3BE
    static let textMuted = Color(red: 0.412, green: 0.471, blue: 0.576)              // #697893

    static func quotaColor(for percentage: Int) -> Color {
        if percentage >= 60 { return emerald }
        if percentage >= 25 { return amber }
        return coral
    }

    static func tierBadgeStyle(for tier: String) -> (bg: Color, fg: Color) {
        switch tier.uppercased() {
        case "ULTRA":
            return (purple.opacity(0.24), Color(red: 0.80, green: 0.60, blue: 1.0))
        case "PRO":
            return (accentBlue.opacity(0.24), Color(red: 0.45, green: 0.78, blue: 1.0))
        default:
            return (Color.white.opacity(0.10), textSecondary)
        }
    }
}

/// Zero-GeometryReader GPU-accelerated horizontal progress bar.
/// Uses `scaleEffect` on the GPU so resizing/dragging a window never triggers SwiftUI geometry layout passes.
struct FastProgressBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5

    var body: some View {
        let clamped = max(0, min(1, fraction))
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.10))
            Capsule()
                .fill(color)
                .scaleEffect(x: clamped, y: 1, anchor: .leading)
        }
        .frame(height: height)
        .clipped()
    }
}

/// Reusable dark glass-style toolbar icon button matching Cockpit Tools.
struct CockpitIconButton: View {
    let systemName: String
    let tooltip: String
    var tint: Color = CockpitTheme.textSecondary
    var isActive: Bool = false
    var isLoading: Bool = false
    var action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(CockpitTheme.accentBlue)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isActive ? .white : (hovered ? CockpitTheme.textPrimary : tint))
                }
            }
            .frame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isActive
                            ? AnyShapeStyle(LinearGradient(colors: [CockpitTheme.accentBlue, CockpitTheme.accentCyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(hovered ? Color.white.opacity(0.10) : CockpitTheme.surfacePill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isActive ? CockpitTheme.accentCyan.opacity(0.5) : CockpitTheme.borderSubtle, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tooltip)
    }
}

/// Compact card footer icon button (28x28, clean hover highlight).
struct CardActionIconButton: View {
    let systemName: String
    let tooltip: String
    var tint: Color = CockpitTheme.textSecondary
    var hoverTint: Color = CockpitTheme.textPrimary
    var isLoading: Bool = false
    var action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(hovered ? hoverTint : tint)
                }
            }
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovered ? Color.white.opacity(0.10) : Color.white.opacity(0.03))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tooltip)
    }
}

/// Configures the hosting macOS NSWindow for buttery-smooth dragging, full-size dark titlebar,
/// and non-opaque backdrop optimization.
struct WindowPerformanceConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.backgroundColor = NSColor(red: 0.043, green: 0.063, blue: 0.106, alpha: 1.0)
            window.appearance = NSAppearance(named: .darkAqua)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
