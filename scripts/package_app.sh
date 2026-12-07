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

# Bundle built-in default wallpaper if present
DEFAULT_WALLPAPER="$ROOT_DIR/Sources/AntigravityLite/Resources/default-wallpaper.jpg"
if [[ -f "$DEFAULT_WALLPAPER" ]]; then
  cp "$DEFAULT_WALLPAPER" "$APP_BUNDLE/Contents/Resources/default-wallpaper.jpg"
fi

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

  echo "==> Creating styled macOS installer DMG: $DMG_NAME"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  mkdir -p "$DMG_STAGE/.background"

  # Render bespoke 660x420 @2x Retina DMG drag-to-install guide background
  BG_PNG="$DMG_STAGE/.background/background.png"
  swift - "$BG_PNG" "$CLEAN_VERSION" <<'DMGSWIFT'
import AppKit
import CoreGraphics
import Foundation

let outPath = CommandLine.arguments[1]
let versionStr = "v" + CommandLine.arguments[2]
let logicalW: CGFloat = 660
let logicalH: CGFloat = 420
let scale: CGFloat = 2
let pxW = Int(logicalW * scale)
let pxH = Int(logicalH * scale)

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pxW,
    pixelsHigh: pxH,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
rep.size = NSSize(width: logicalW, height: logicalH)

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext
cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)

let fullRect = NSRect(x: 0, y: 0, width: logicalW, height: logicalH)

// 1. Deep warm carbon gradient background
let bgGrad = NSGradient(
    starting: NSColor(calibratedRed: 0.095, green: 0.095, blue: 0.112, alpha: 1.0),
    ending: NSColor(calibratedRed: 0.045, green: 0.045, blue: 0.056, alpha: 1.0)
)!
bgGrad.draw(in: fullRect, angle: -90)

// 2. Ambient solar + mint glows behind drop zones
let cs = CGColorSpaceCreateDeviceRGB()
let solarGlow = CGGradient(
    colorsSpace: cs,
    colors: [
        NSColor(calibratedRed: 1.0, green: 0.44, blue: 0.19, alpha: 0.20).cgColor,
        NSColor.clear.cgColor
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawRadialGradient(
    solarGlow,
    startCenter: CGPoint(x: 175, y: 205),
    startRadius: 0,
    endCenter: CGPoint(x: 175, y: 205),
    endRadius: 170,
    options: []
)

let mintGlow = CGGradient(
    colorsSpace: cs,
    colors: [
        NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.66, alpha: 0.18).cgColor,
        NSColor.clear.cgColor
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawRadialGradient(
    mintGlow,
    startCenter: CGPoint(x: 485, y: 205),
    startRadius: 0,
    endCenter: CGPoint(x: 485, y: 205),
    endRadius: 170,
    options: []
)

// 3. Soft rounded icon pedestals (left: App, right: Applications drop target)
let leftSlot = NSBezierPath(roundedRect: NSRect(x: 92, y: 122, width: 166, height: 166), xRadius: 24, yRadius: 24)
NSColor.white.withAlphaComponent(0.035).setFill()
leftSlot.fill()
NSColor.white.withAlphaComponent(0.11).setStroke()
leftSlot.lineWidth = 1.0
leftSlot.stroke()

let rightSlot = NSBezierPath(roundedRect: NSRect(x: 402, y: 122, width: 166, height: 166), xRadius: 24, yRadius: 24)
NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.66, alpha: 0.05).setFill()
rightSlot.fill()
NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.66, alpha: 0.35).setStroke()
rightSlot.lineWidth = 1.5
let dash: [CGFloat] = [6, 5]
rightSlot.setLineDash(dash, count: 2, phase: 0)
rightSlot.stroke()

// 4. Sleek solar-amber drag arrow connecting left -> right
let arrowY: CGFloat = 208
let arrowShaft = NSBezierPath()
arrowShaft.move(to: NSPoint(x: 282, y: arrowY))
arrowShaft.line(to: NSPoint(x: 368, y: arrowY))
arrowShaft.lineWidth = 4.0
arrowShaft.lineCapStyle = .round
NSColor(calibratedRed: 1.0, green: 0.56, blue: 0.20, alpha: 0.95).setStroke()
arrowShaft.stroke()

let arrowHead = NSBezierPath()
arrowHead.move(to: NSPoint(x: 356, y: arrowY + 12))
arrowHead.line(to: NSPoint(x: 374, y: arrowY))
arrowHead.line(to: NSPoint(x: 356, y: arrowY - 12))
arrowHead.lineWidth = 4.0
arrowHead.lineCapStyle = .round
arrowHead.lineJoinStyle = .round
NSColor(calibratedRed: 0.98, green: 0.68, blue: 0.18, alpha: 1.0).setStroke()
arrowHead.stroke()

let dragHintStyle = NSMutableParagraphStyle()
dragHintStyle.alignment = .center
let dragHintAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
    .foregroundColor: NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.28, alpha: 0.95),
    .paragraphStyle: dragHintStyle
]
NSString(string: "拖入安装").draw(in: NSRect(x: 270, y: 170, width: 120, height: 20), withAttributes: dragHintAttrs)

// 5. Header Title & Subtitle (Cocoa coords: y=0 is bottom, so top is near 420)
let titleStyle = NSMutableParagraphStyle()
titleStyle.alignment = .center
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 21, weight: .bold),
    .foregroundColor: NSColor(calibratedWhite: 0.98, alpha: 1.0),
    .paragraphStyle: titleStyle
]
NSString(string: "哈基米账号管理助手  \(versionStr)").draw(in: NSRect(x: 40, y: 358, width: logicalW - 80, height: 32), withAttributes: titleAttrs)

let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
    .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 1.0),
    .paragraphStyle: titleStyle
]
NSString(string: "将左侧应用图标拖动到右侧 Applications 文件夹即可完成安装").draw(in: NSRect(x: 40, y: 328, width: logicalW - 80, height: 22), withAttributes: subAttrs)

// 6. Subtle bottom Gatekeeper & update tip
let footerAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
    .foregroundColor: NSColor(calibratedWhite: 0.58, alpha: 1.0),
    .paragraphStyle: titleStyle
]
NSString(string: "安装到 Applications 后即可在应用内自动检测并一键更新  ·  首次打开如遇提示请右键选择「打开」").draw(
    in: NSRect(x: 30, y: 30, width: logicalW - 60, height: 20),
    withAttributes: footerAttrs
)

NSGraphicsContext.restoreGraphicsState()
let pngData = rep.representation(using: .png, properties: [:])!
try! pngData.write(to: URL(fileURLWithPath: outPath))
DMGSWIFT

  RW_DMG="$BUILD_DIR/temp-rw.dmg"
  VOL_NAME="${APP_NAME} v${CLEAN_VERSION}"
  rm -f "$RW_DMG" "$REL_DIR/$DMG_NAME"
  hdiutil create -volname "$VOL_NAME" -srcfolder "$DMG_STAGE" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null

  MOUNT_DIR="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"
  if [[ -n "$MOUNT_DIR" && -d "$MOUNT_DIR" ]]; then
    # Configure polished Finder icon view layout (graceful fallback on headless CI)
    osascript <<APPLESCRIPT || true
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 140, 860, 560}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 108
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.png"
    set position of item "${APP_NAME}.app" of container window to {175, 212}
    set position of item "Applications" of container window to {485, 212}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
    sync
    hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet || true
  fi

  hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$REL_DIR/$DMG_NAME" >/dev/null
  rm -f "$RW_DMG" "$DMG_STAGE/.background/background.png"
  rm -rf "$DMG_STAGE"

  (cd "$REL_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
  echo "==> Release assets ready in $REL_DIR:"
  ls -lh "$REL_DIR"
  cat "$REL_DIR/SHA256SUMS.txt"
fi
