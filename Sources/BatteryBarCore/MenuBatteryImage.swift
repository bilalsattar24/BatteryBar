import AppKit

enum MenuBatteryImage {
    /// Menu-bar glyph plus the percentage, drawn as one image so the gap matches the system item.
    static func make(percent: Int, charging: Bool, lowPower: Bool, appearance: NSAppearance) -> NSImage {
        let clamped = min(100, max(0, percent))
        let critical = clamped <= 10 && !charging
        let colors = palette(critical: critical, lowPower: lowPower, appearance: appearance)
        let glyphColor = colors.fill
        let trackColor = colors.track
        let textColor = colors.text

        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let title = "\(clamped)%" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        let textSize = title.size(withAttributes: attributes)
        let glyphSize = NSSize(width: Self.glyphWidth, height: Self.bodyHeight)
        let gap: CGFloat = 5
        let height = max(glyphSize.height, ceil(textSize.height))
        let width = glyphSize.width + gap + ceil(textSize.width)
        let size = NSSize(width: width, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            let glyphRect = NSRect(
                x: 0,
                y: (height - glyphSize.height) / 2,
                width: glyphSize.width,
                height: glyphSize.height
            )
            drawBattery(in: glyphRect, percent: clamped, charging: charging, fill: glyphColor, track: trackColor)
            let textRect = NSRect(
                x: glyphSize.width + gap,
                y: ((height - textSize.height) / 2) - 0.5,
                width: ceil(textSize.width),
                height: textSize.height
            )
            title.draw(in: textRect, withAttributes: attributes)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = charging
            ? "Battery charging, \(clamped) percent"
            : "Battery, \(clamped) percent"
        return image
    }

    private static let bodyWidth: CGFloat = 23
    private static let bodyHeight: CGFloat = 12
    private static let cornerRadius: CGFloat = 3.4
    private static let nubGap: CGFloat = 1
    private static let nubWidth: CGFloat = 1.7
    private static let nubHeight: CGFloat = 4
    private static var glyphWidth: CGFloat { bodyWidth + nubGap + nubWidth }

    private struct Palette {
        var fill: NSColor
        var track: NSColor
        var text: NSColor
    }

    /// Opaque white charge and gray remainder, so the empty part stays gray on a tinted menu bar.
    private static func palette(critical: Bool, lowPower: Bool, appearance: NSAppearance) -> Palette {
        let text = Self.resolvedLabelColor(appearance)
        let lightIcons = text.brightnessComponent > 0.5
        let fill: NSColor
        let track: NSColor
        if critical {
            fill = .systemRed
            track = NSColor(calibratedRed: 0.45, green: 0.16, blue: 0.16, alpha: 1)
        } else if lowPower {
            fill = .systemYellow
            track = NSColor(calibratedRed: 0.45, green: 0.38, blue: 0.12, alpha: 1)
        } else if lightIcons {
            fill = NSColor(white: 0.945, alpha: 1)
            track = NSColor(white: 0.45, alpha: 1)
        } else {
            fill = .black
            track = NSColor(white: 0.62, alpha: 1)
        }
        return Palette(fill: fill, track: track, text: text)
    }

    private static func resolvedLabelColor(_ appearance: NSAppearance) -> NSColor {
        var resolved = NSColor.white
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.labelColor.usingColorSpace(.sRGB) ?? .white
        }
        return resolved
    }

    private static func drawBattery(in rect: NSRect, percent: Int, charging: Bool, fill: NSColor, track: NSColor) {
        let body = NSRect(x: rect.minX, y: rect.minY, width: bodyWidth, height: bodyHeight)
        let bodyPath = NSBezierPath(roundedRect: body, xRadius: cornerRadius, yRadius: cornerRadius)

        track.setFill()
        bodyPath.fill()

        let fraction = CGFloat(percent) / 100
        if fraction > 0 {
            NSGraphicsContext.current?.saveGraphicsState()
            bodyPath.addClip()
            fill.setFill()
            NSRect(x: body.minX, y: body.minY, width: body.width * fraction, height: body.height).fill()
            NSGraphicsContext.current?.restoreGraphicsState()
        }

        let nub = NSRect(
            x: body.maxX + nubGap,
            y: body.midY - nubHeight / 2,
            width: nubWidth,
            height: nubHeight
        )
        track.setFill()
        NSBezierPath(roundedRect: nub, xRadius: nubWidth / 2, yRadius: nubWidth / 2).fill()

        guard charging else { return }
        let bolt = boltPath(in: body)
        NSGraphicsContext.current?.saveGraphicsState()
        bodyPath.addClip()
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        bolt.fill()
        bolt.stroke()
        NSGraphicsContext.current?.restoreGraphicsState()
        fill.setFill()
        bolt.fill()
    }

    /// Zigzag bolt centered on the battery, with a knocked-out edge so it stays visible on the charge.
    private static func boltPath(in body: NSRect) -> NSBezierPath {
        let points: [(CGFloat, CGFloat)] = [
            (1.5, 5.45),
            (-4.1, -0.85),
            (-1.15, -1.15),
            (-1.25, -5.45),
            (4.1, 0.85),
            (1.2, 1.15),
        ]
        let path = NSBezierPath()
        path.move(to: NSPoint(x: body.midX + points[0].0, y: body.midY + points[0].1))
        for point in points.dropFirst() {
            path.line(to: NSPoint(x: body.midX + point.0, y: body.midY + point.1))
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = 1.15
        return path
    }
}
