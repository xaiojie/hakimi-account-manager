#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="哈基米账号管理助手"
BUNDLE_NAME="AntigravityLite"
RAW_VERSION="${APP_VERSION:-1.0.0}"
CLEAN_VERSION="${RAW_VERSION#v}"
BUILD_NUMBER="${APP_BUILD_NUMBER:-1}"
MAKE_RELEASE_ASSETS="0"
if [[ "${1:-}" == "--release-assets" ]]; then
  MAKE_RELEASE_ASSETS="1"
fi
BUILD_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
XCODE_DEV_DIR="${DEVELOPER_DIR:-/Volumes/OS/Applications/Xcode.app/Contents/Developer}"

if [[ -d "$XCODE_DEV_DIR" ]]; then
  export DEVELOPER_DIR="$XCODE_DEV_DIR"
fi

echo "==> Building $BUNDLE_NAME v$CLEAN_VERSION (Release) with DEVELOPER_DIR=${DEVELOPER_DIR:-system}..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/$BUNDLE_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: Release binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$BUNDLE_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$BUNDLE_NAME"

# Generate bespoke Obsidian + Solar Tangerine Orbital Prism macOS .icns icon
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let iconsetPath = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let w = CGFloat(px)
    let size = NSSize(width: w, height: w)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let rect = NSRect(origin: .zero, size: size)
    let inset = w * 0.085
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let radius = cardRect.width * 0.225
    let squircle = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

    // 1. Subtle outer drop shadow for macOS Dock depth
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -w * 0.015), blur: w * 0.035, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    NSColor(calibratedRed: 0.075, green: 0.075, blue: 0.090, alpha: 1.0).setFill()
    squircle.fill()
    cg.restoreGState()

    // 2. Clip inside squircle for obsidian base + warm ambient glow + specular top sheen
    cg.saveGState()
    squircle.addClip()

    let baseGrad = NSGradient(
        starting: NSColor(calibratedRed: 0.135, green: 0.135, blue: 0.155, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.055, green: 0.055, blue: 0.068, alpha: 1.0)
    )!
    baseGrad.draw(in: cardRect, angle: -90)

    // Warm solar radial glow behind center emblem
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let solarGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(calibratedRed: 1.0, green: 0.44, blue: 0.19, alpha: 0.34).cgColor,
            NSColor(calibratedRed: 0.98, green: 0.66, blue: 0.15, alpha: 0.10).cgColor,
            NSColor.clear.cgColor
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    cg.drawRadialGradient(
        solarGlow,
        startCenter: CGPoint(x: w * 0.50, y: w * 0.46),
        startRadius: 0,
        endCenter: CGPoint(x: w * 0.50, y: w * 0.46),
        endRadius: w * 0.42,
        options: []
    )

    // Subtle mint orbital glow at top-right
    let mintGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.66, alpha: 0.24).cgColor,
            NSColor.clear.cgColor
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    cg.drawRadialGradient(
        mintGlow,
        startCenter: CGPoint(x: w * 0.68, y: w * 0.72),
        startRadius: 0,
        endCenter: CGPoint(x: w * 0.68, y: w * 0.72),
        endRadius: w * 0.28,
        options: []
    )

    // 3. Tilted orbital ring ellipse passing behind & around the levitating prism
    cg.saveGState()
    cg.translateBy(x: w * 0.50, y: w * 0.49)
    cg.rotate(by: -0.34)
    let orbitRect = CGRect(x: -w * 0.30, y: -w * 0.105, width: w * 0.60, height: w * 0.21)
    let orbitPath = NSBezierPath(ovalIn: orbitRect)
    orbitPath.lineWidth = max(1.0, w * 0.018)
    NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.66, alpha: 0.45).setStroke()
    orbitPath.stroke()
    cg.restoreGState()

    // 4. Levitating Dual-Facet Solar Delta Prism (Left warm coral-orange wing, Right bright amber-gold wing)
    let apex = NSPoint(x: w * 0.50, y: w * 0.755)
    let leftTip = NSPoint(x: w * 0.255, y: w * 0.265)
    let rightTip = NSPoint(x: w * 0.745, y: w * 0.265)
    let innerTop = NSPoint(x: w * 0.50, y: w * 0.545)
    let leftInner = NSPoint(x: w * 0.395, y: w * 0.345)
    let rightInner = NSPoint(x: w * 0.605, y: w * 0.345)

    // Left facet
    let leftWing = NSBezierPath()
    leftWing.move(to: apex)
    leftWing.line(to: leftTip)
    leftWing.line(to: leftInner)
    leftWing.line(to: innerTop)
    leftWing.close()

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -w * 0.018), blur: w * 0.04, color: NSColor(calibratedRed: 1.0, green: 0.38, blue: 0.12, alpha: 0.45).cgColor)
    let leftGrad = NSGradient(
        starting: NSColor(calibratedRed: 1.00, green: 0.52, blue: 0.22, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.94, green: 0.29, blue: 0.18, alpha: 1.0)
    )!
    leftGrad.draw(in: leftWing, angle: -65)
    cg.restoreGState()

    // Right facet (warmer golden highlight for 3D prism bevel)
    let rightWing = NSBezierPath()
    rightWing.move(to: apex)
    rightWing.line(to: innerTop)
    rightWing.line(to: rightInner)
    rightWing.line(to: rightTip)
    rightWing.close()

    let rightGrad = NSGradient(
        starting: NSColor(calibratedRed: 1.00, green: 0.78, blue: 0.28, alpha: 1.0),
        ending: NSColor(calibratedRed: 1.00, green: 0.45, blue: 0.18, alpha: 1.0)
    )!
    rightGrad.draw(in: rightWing, angle: -115)

    // Floating mint antigravity core diamond beneath the apex
    let core = NSBezierPath()
    core.move(to: NSPoint(x: w * 0.50, y: w * 0.465))
    core.line(to: NSPoint(x: w * 0.565, y: w * 0.370))
    core.line(to: NSPoint(x: w * 0.50, y: w * 0.305))
    core.line(to: NSPoint(x: w * 0.435, y: w * 0.370))
    core.close()
    let mintGrad = NSGradient(
        starting: NSColor(calibratedRed: 0.32, green: 0.94, blue: 0.76, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.12, green: 0.75, blue: 0.62, alpha: 1.0)
    )!
    mintGrad.draw(in: core, angle: -90)

    // Orbital spark satellite dot on upper-right ring
    let dotRadius = w * 0.036
    let dotRect = NSRect(x: w * 0.735 - dotRadius, y: w * 0.635 - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
    let dotPath = NSBezierPath(ovalIn: dotRect)
    NSColor(calibratedRed: 0.36, green: 0.95, blue: 0.78, alpha: 1.0).setFill()
    dotPath.fill()

    // 5. Crisp subtle inner glass bevel border
    let bevelPath = NSBezierPath(roundedRect: cardRect.insetBy(dx: max(0.5, w * 0.004), dy: max(0.5, w * 0.004)), xRadius: radius, yRadius: radius)
    bevelPath.lineWidth = max(1.0, w * 0.012)
    NSColor.white.withAlphaComponent(0.14).setStroke()
    bevelPath.stroke()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(iconsetPath)/\(filename)"))
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>哈基米账号管理助手</string>
    <key>CFBundleExecutable</key>
    <string>AntigravityLite</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.jay.antigravity-lite</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>哈基米账号管理助手</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$CLEAN_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>哈基米账号管理助手需要通过 AppleScript 在终端或 iTerm2 中启动 Antigravity CLI (agy)。</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
echo "==> Packaged successfully: $APP_BUNDLE (v$CLEAN_VERSION)"
du -sh "$APP_BUNDLE"

if [[ "$MAKE_RELEASE_ASSETS" == "1" ]]; then
  ARCH_TAG="$(uname -m)"
  REL_DIR="$BUILD_DIR/release"
  DMG_STAGE="$BUILD_DIR/dmg-stage"
  rm -rf "$REL_DIR" "$DMG_STAGE"
  mkdir -p "$REL_DIR" "$DMG_STAGE"

  ZIP_NAME="HakimiAccountManager-v${CLEAN_VERSION}-macos-${ARCH_TAG}.zip"
  DMG_NAME="HakimiAccountManager-v${CLEAN_VERSION}-macos-${ARCH_TAG}.dmg"

  echo "==> Creating release ZIP: $ZIP_NAME"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$REL_DIR/$ZIP_NAME"

  echo "==> Creating release DMG: $DMG_NAME"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  hdiutil create -volname "${APP_NAME} v${CLEAN_VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$REL_DIR/$DMG_NAME"
  rm -rf "$DMG_STAGE"

  (cd "$REL_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
  echo "==> Release assets ready in $REL_DIR:"
  ls -lh "$REL_DIR"
  cat "$REL_DIR/SHA256SUMS.txt"
fi
