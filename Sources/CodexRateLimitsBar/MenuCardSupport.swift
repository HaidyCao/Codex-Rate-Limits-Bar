import AppKit
import Foundation

@MainActor
class PopoverCardView: NSVisualEffectView {
    var cardCornerRadius: CGFloat { 12 }
    var lightBorderAlpha: CGFloat { 0.08 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupCard()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupCard()
    }

    func setupCard() {
        wantsLayer = true
        material = .popover
        blendingMode = .withinWindow
        state = .active
        layer?.cornerRadius = cardCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        updateBorderColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    private func updateBorderColor() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.borderColor = isDark
            ? NSColor(white: 1.0, alpha: 0.15).cgColor
            : NSColor(white: 0.0, alpha: lightBorderAlpha).cgColor
    }
}

@MainActor
enum MenuDrawing {
    private static let rawNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    static func drawText(
        _ text: String,
        in rect: NSRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        NSString(string: text).draw(in: rect, withAttributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
    }

    static func drawSymbol(_ name: String, in rect: NSRect, color: NSColor) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let sizeConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
        let configured = image.withSymbolConfiguration(sizeConfig) ?? image
        let imgSize = configured.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }
        let aspect = imgSize.width / imgSize.height
        var targetWidth = rect.width
        var targetHeight = rect.height
        if aspect > 1.0 {
            targetHeight = rect.width / aspect
        } else {
            targetWidth = rect.height * aspect
        }
        let targetRect = NSRect(
            x: rect.minX + (rect.width - targetWidth) / 2,
            y: rect.minY + (rect.height - targetHeight) / 2,
            width: targetWidth,
            height: targetHeight
        )
        guard let cgContext = NSGraphicsContext.current?.cgContext else {
            configured.draw(in: targetRect)
            return
        }
        cgContext.saveGState()
        cgContext.beginTransparencyLayer(in: targetRect, auxiliaryInfo: nil)
        configured.draw(in: targetRect)
        color.setFill()
        targetRect.fill(using: .sourceIn)
        cgContext.endTransparencyLayer()
        cgContext.restoreGState()
    }

    static func formatPercent(_ percent: Double?) -> String {
        guard let percent else { return "--" }
        return String(format: "%.1f%%", percent)
    }

    static func formatRawNumber(_ value: Int64) -> String {
        rawNumberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
