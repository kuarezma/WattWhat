import AppKit

enum WattWidgetSize: String, CaseIterable {
    case small = "small"
    case medium = "medium"
    case large = "large"

    var title: String {
        switch self {
        case .small: return "Küçük (Halka + Watt)"
        case .medium: return "Orta (Detaylı + Grafik)"
        case .large: return "Büyük (Grafik + Uygulamalar)"
        }
    }
}

enum WattWidgetLayerMode: String, CaseIterable {
    case desktop = "desktop"
    case floating = "floating"

    var title: String {
        switch self {
        case .desktop: return "Masaüstüne Sabitle"
        case .floating: return "Her Zaman Üstte"
        }
    }
}

struct WattWidgetSnapshot {
    var watts: Double
    var averageWatts: Double
    var netBatteryWatts: Double
    var systemLoadWatts: Double
    var batteryPercentage: Double
    var timeString: String
    var isPluggedIn: Bool
    var isCharging: Bool
    var isManualLimitActive: Bool
    var statusBadge: String
    var batteryTempC: Double?
    var cpuTempC: Double?
    var healthPercent: Double
    var cycleCount: Int
    var chargeLimitPercent: Int
    var topApps: [(name: String, watts: Double)]
    var attributedTotalWatts: Double
    var wattHistory: [Double]
    var timestamp: Date
}

@MainActor
final class WattWidgetConfig {
    static let shared = WattWidgetConfig()
    private let defaults = UserDefaults.standard

    private let kEnabled = "WattWhat_DesktopWidgetEnabled"
    private let kSize = "WattWhat_DesktopWidgetSize"
    private let kLayer = "WattWhat_DesktopWidgetLayer"
    private let kOriginX = "WattWhat_DesktopWidgetOriginX"
    private let kOriginY = "WattWhat_DesktopWidgetOriginY"
    private let kHasOrigin = "WattWhat_DesktopWidgetHasOrigin"

    var isEnabled: Bool {
        get {
            if defaults.object(forKey: kEnabled) == nil { return true }
            return defaults.bool(forKey: kEnabled)
        }
        set { defaults.set(newValue, forKey: kEnabled) }
    }

    var size: WattWidgetSize {
        get {
            if let raw = defaults.string(forKey: kSize), let s = WattWidgetSize(rawValue: raw) {
                return s
            }
            return .medium
        }
        set { defaults.set(newValue.rawValue, forKey: kSize) }
    }

    var layerMode: WattWidgetLayerMode {
        get {
            if let raw = defaults.string(forKey: kLayer), let m = WattWidgetLayerMode(rawValue: raw) {
                return m
            }
            return .desktop
        }
        set { defaults.set(newValue.rawValue, forKey: kLayer) }
    }

    var savedOrigin: CGPoint? {
        get {
            guard defaults.bool(forKey: kHasOrigin) else { return nil }
            return CGPoint(x: defaults.double(forKey: kOriginX), y: defaults.double(forKey: kOriginY))
        }
        set {
            if let pt = newValue {
                defaults.set(Double(pt.x), forKey: kOriginX)
                defaults.set(Double(pt.y), forKey: kOriginY)
                defaults.set(true, forKey: kHasOrigin)
            } else {
                defaults.removeObject(forKey: kOriginX)
                defaults.removeObject(forKey: kOriginY)
                defaults.set(false, forKey: kHasOrigin)
            }
        }
    }
}

@MainActor
private final class WattWidgetWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .utilityWindow
    }
}

@MainActor
private final class WattWidgetContentView: NSView {
    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var snapshot: WattWidgetSnapshot
    var widgetSize: WattWidgetSize
    private var refreshButtonRect: NSRect = .zero

    var onRefresh: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onContextMenu: (() -> NSMenu)?

    private let primaryText = NSColor(calibratedWhite: 1.0, alpha: 0.96)
    private let secondaryText = NSColor(calibratedWhite: 1.0, alpha: 0.68)
    private let secondaryVal = NSColor(calibratedWhite: 1.0, alpha: 0.90)
    private let tertiaryText = NSColor(calibratedWhite: 1.0, alpha: 0.56)
    private let trackColor = NSColor(calibratedWhite: 1.0, alpha: 0.16)

    override var isFlipped: Bool { true }

    init(frame: NSRect, snapshot: WattWidgetSnapshot, widgetSize: WattWidgetSize) {
        self.snapshot = snapshot
        self.widgetSize = widgetSize
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return onContextMenu?()
    }

    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if refreshButtonRect.contains(loc) {
            onRefresh?()
            return
        }
        if event.clickCount == 2 {
            onOpenDashboard?()
            return
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Koyu cam katmanı
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 22, yRadius: 22)
        NSColor(calibratedWhite: 0.08, alpha: 0.54).setFill()
        bgPath.fill()

        // İnce cam kenarlığı
        let borderRect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: 21.5, yRadius: 21.5)
        NSColor(calibratedWhite: 1.0, alpha: 0.22).setStroke()
        borderPath.lineWidth = 1.0
        borderPath.stroke()

        switch widgetSize {
        case .small:
            drawSmallLayout()
        case .medium:
            drawMediumLayout()
        case .large:
            drawLargeLayout()
        }
    }

    private func accentColor() -> NSColor {
        if snapshot.isManualLimitActive {
            return NSColor(calibratedRed: 0.22, green: 0.83, blue: 0.96, alpha: 1.0) // Cyan
        }
        if snapshot.isCharging {
            return NSColor(calibratedRed: 0.24, green: 0.88, blue: 0.48, alpha: 1.0) // Parlak yeşil
        }
        if snapshot.isPluggedIn {
            return NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.75, alpha: 1.0) // Teal
        }
        if snapshot.batteryPercentage <= 20.0 {
            return NSColor(calibratedRed: 1.0, green: 0.34, blue: 0.32, alpha: 1.0) // Kırmızı
        }
        return NSColor(calibratedRed: 1.0, green: 0.70, blue: 0.16, alpha: 1.0) // Sıcak amber
    }

    private func formatWatts(_ w: Double) -> String {
        return String(format: "%.1f W", locale: Locale(identifier: "tr_TR"), max(0, w))
    }

    private func cleanTimeString() -> String {
        let trimmed = snapshot.timeString
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "—" : trimmed
    }

    private func drawTintedSymbol(_ name: String, in rect: NSRect, color: NSColor, pointSize: CGFloat = 13, weight: NSFont.Weight = .semibold) {
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        if let colored = sym.withSymbolConfiguration(cfg) {
            colored.isTemplate = false
            colored.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        }
    }

    private func drawRing(center: NSPoint, radius: CGFloat, lineWidth: CGFloat, fraction: Double, color: NSColor) {
        let trackRect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let track = NSBezierPath(ovalIn: trackRect)
        track.lineWidth = lineWidth
        trackColor.setStroke()
        track.stroke()

        let clamped = max(0.0, min(1.0, fraction))
        guard clamped > 0.001 else { return }

        let startAngle: CGFloat = -90.0
        let endAngle: CGFloat = startAngle + CGFloat(clamped * 360.0)
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }

    private func drawRefreshButton(at origin: NSPoint) {
        let btnRect = NSRect(x: origin.x, y: origin.y, width: 20, height: 20)
        refreshButtonRect = btnRect

        let bg = NSBezierPath(ovalIn: btnRect)
        NSColor(calibratedWhite: 1.0, alpha: 0.14).setFill()
        bg.fill()

        let iconRect = NSRect(x: btnRect.midX - 5.5, y: btnRect.midY - 5.5, width: 11, height: 11)
        drawTintedSymbol("arrow.clockwise", in: iconRect, color: NSColor(calibratedWhite: 1.0, alpha: 0.85), pointSize: 10, weight: .semibold)
    }

    private func drawSparkline(in rect: NSRect, values: [Double], color: NSColor) {
        let bgPath = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        NSColor(calibratedWhite: 1.0, alpha: 0.07).setFill()
        bgPath.fill()

        let series: [Double]
        if values.count >= 2 {
            series = values
        } else {
            let v = max(0.5, snapshot.watts)
            series = [v, v]
        }

        let minVal = max(0.0, (series.min() ?? 0.0) * 0.8)
        let maxVal = max(minVal + 2.0, (series.max() ?? 10.0) * 1.1)
        let inset = rect.insetBy(dx: 6, dy: 5)
        let stepX = inset.width / CGFloat(max(1, series.count - 1))

        var points: [NSPoint] = []
        for (idx, v) in series.enumerated() {
            let norm = CGFloat((v - minVal) / (maxVal - minVal))
            let x = inset.minX + CGFloat(idx) * stepX
            let y = inset.maxY - (norm * inset.height)
            points.append(NSPoint(x: x, y: y))
        }

        guard points.count >= 2 else { return }

        // Alan dolgusu
        let fillPath = NSBezierPath()
        fillPath.move(to: NSPoint(x: points.first!.x, y: inset.maxY))
        for pt in points {
            fillPath.line(to: pt)
        }
        fillPath.line(to: NSPoint(x: points.last!.x, y: inset.maxY))
        fillPath.close()

        if let grad = NSGradient(starting: color.withAlphaComponent(0.32), ending: color.withAlphaComponent(0.02)) {
            grad.draw(in: fillPath, angle: 90)
        }

        // Çizgi
        let linePath = NSBezierPath()
        linePath.move(to: points[0])
        for pt in points.dropFirst() {
            linePath.line(to: pt)
        }
        linePath.lineWidth = 1.8
        linePath.lineJoinStyle = .round
        linePath.lineCapStyle = .round
        color.setStroke()
        linePath.stroke()

        // Son nokta vurgusu
        if let last = points.last {
            let dot = NSBezierPath(ovalIn: NSRect(x: last.x - 2.6, y: last.y - 2.6, width: 5.2, height: 5.2))
            color.setFill()
            dot.fill()
        }
    }

    // MARK: - Küçük Boyut (176 x 176)

    private func drawSmallLayout() {
        let w = bounds.width
        let pad: CGFloat = 14
        let accent = accentColor()

        drawTintedSymbol("bolt.fill", in: NSRect(x: pad, y: 12, width: 14, height: 15), color: accent, pointSize: 12, weight: .bold)
        drawRefreshButton(at: NSPoint(x: w - pad - 20, y: 10))

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineBreakMode = .byTruncatingTail
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: primaryText,
            .paragraphStyle: titlePara
        ]
        NSString(string: snapshot.statusBadge).draw(
            in: NSRect(x: pad + 18, y: 12, width: w - (pad * 2) - 42, height: 16),
            withAttributes: titleAttrs
        )

        // Pil halkası
        let ringCenter = NSPoint(x: w / 2.0, y: 88)
        drawRing(center: ringCenter, radius: 42, lineWidth: 8.5, fraction: snapshot.batteryPercentage / 100.0, color: accent)

        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center
        let wattAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold),
            .foregroundColor: primaryText,
            .paragraphStyle: centerPara
        ]
        NSString(string: formatWatts(snapshot.watts)).draw(
            in: NSRect(x: ringCenter.x - 38, y: ringCenter.y - 13, width: 76, height: 18),
            withAttributes: wattAttrs
        )

        let pctSubAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: accent,
            .paragraphStyle: centerPara
        ]
        NSString(string: "%\(Int(snapshot.batteryPercentage.rounded())) · \(cleanTimeString())").draw(
            in: NSRect(x: ringCenter.x - 36, y: ringCenter.y + 6, width: 72, height: 14),
            withAttributes: pctSubAttrs
        )

        // Alt özet
        let cpuStr = snapshot.cpuTempC.map { String(format: "%.0f°C", $0) } ?? "--°C"
        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: secondaryText,
            .paragraphStyle: centerPara
        ]
        NSString(string: "Ort \(formatWatts(snapshot.averageWatts)) · CPU \(cpuStr)").draw(
            in: NSRect(x: pad, y: bounds.height - 25, width: w - pad * 2, height: 15),
            withAttributes: footerAttrs
        )
    }

    // MARK: - Orta Boyut (326 x 192)

    private func drawMediumLayout() {
        drawMainSummaryBlock(topY: 0)
    }

    // MARK: - Büyük Boyut (326 x 296)

    private func drawLargeLayout() {
        drawMainSummaryBlock(topY: 0)

        let pad: CGFloat = 16
        let w = bounds.width
        let sepY: CGFloat = 190
        let accent = accentColor()

        let sepPath = NSBezierPath()
        sepPath.move(to: NSPoint(x: pad, y: sepY))
        sepPath.line(to: NSPoint(x: w - pad, y: sepY))
        NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
        sepPath.lineWidth = 1.0
        sepPath.stroke()

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: secondaryText
        ]
        NSString(string: "EN ÇOK GÜÇ TÜKETEN UYGULAMALAR").draw(
            at: NSPoint(x: pad, y: sepY + 8),
            withAttributes: headerAttrs
        )

        var rowY = sepY + 26
        if snapshot.topApps.isEmpty {
            let emptyAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: tertiaryText
            ]
            NSString(string: "Uygulama ölçümü hazırlanıyor…").draw(at: NSPoint(x: pad, y: rowY + 4), withAttributes: emptyAttrs)
            return
        }

        let maxAppW = max(0.5, snapshot.topApps.first?.watts ?? 1.0)
        for (idx, app) in snapshot.topApps.prefix(3).enumerated() {
            let rightStr = formatWatts(app.watts)
            let rightAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: idx == 0 ? accent : secondaryVal
            ]
            let rightNS = NSString(string: rightStr)
            let rightSize = rightNS.size(withAttributes: rightAttrs)
            rightNS.draw(at: NSPoint(x: w - pad - rightSize.width, y: rowY), withAttributes: rightAttrs)

            let namePara = NSMutableParagraphStyle()
            namePara.lineBreakMode = .byTruncatingTail
            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: primaryText,
                .paragraphStyle: namePara
            ]
            NSString(string: "\(idx + 1). \(app.name)").draw(
                in: NSRect(x: pad, y: rowY - 1, width: (w - pad * 2) - rightSize.width - 8, height: 15),
                withAttributes: nameAttrs
            )

            // Mini oran çubuğu
            let barRect = NSRect(x: pad, y: rowY + 16, width: w - pad * 2, height: 4.5)
            let bg = NSBezierPath(roundedRect: barRect, xRadius: 2.25, yRadius: 2.25)
            trackColor.setFill()
            bg.fill()

            let frac = max(0.06, min(1.0, app.watts / maxAppW))
            let fillRect = NSRect(x: barRect.minX, y: barRect.minY, width: barRect.width * CGFloat(frac), height: barRect.height)
            let fill = NSBezierPath(roundedRect: fillRect, xRadius: 2.25, yRadius: 2.25)
            (idx == 0 ? accent : accent.withAlphaComponent(0.65)).setFill()
            fill.fill()

            rowY += 26
        }
    }

    // MARK: - Ortak Ana Blok (190pt yükseklik)

    private func drawMainSummaryBlock(topY: CGFloat) {
        let pad: CGFloat = 16
        let w = bounds.width
        let accent = accentColor()

        // 1. Üst şerit
        drawTintedSymbol("bolt.fill", in: NSRect(x: pad, y: topY + 14, width: 15, height: 16), color: accent, pointSize: 14, weight: .bold)
        drawRefreshButton(at: NSPoint(x: w - pad - 20, y: topY + 12))

        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: accent
        ]
        let badgeNS = NSString(string: snapshot.statusBadge)
        let badgeSize = badgeNS.size(withAttributes: badgeAttrs)
        let badgeX = w - pad - 26 - badgeSize.width
        badgeNS.draw(at: NSPoint(x: badgeX, y: topY + 15), withAttributes: badgeAttrs)

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
            .foregroundColor: primaryText
        ]
        NSString(string: "WattWhat").draw(at: NSPoint(x: pad + 20, y: topY + 13), withAttributes: titleAttrs)

        // 2. Sol pil halkası
        let ringCenter = NSPoint(x: pad + 39, y: topY + 86)
        drawRing(center: ringCenter, radius: 34, lineWidth: 7.5, fraction: snapshot.batteryPercentage / 100.0, color: accent)

        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center
        let pctAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold),
            .foregroundColor: primaryText,
            .paragraphStyle: centerPara
        ]
        NSString(string: "%\(Int(snapshot.batteryPercentage.rounded()))").draw(
            in: NSRect(x: ringCenter.x - 28, y: ringCenter.y - 12, width: 56, height: 17),
            withAttributes: pctAttrs
        )
        let timeSubAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: secondaryText,
            .paragraphStyle: centerPara
        ]
        NSString(string: cleanTimeString()).draw(
            in: NSRect(x: ringCenter.x - 28, y: ringCenter.y + 6, width: 56, height: 12),
            withAttributes: timeSubAttrs
        )

        // 3. Sağ büyük Watt + metrik satırları
        let infoX = pad + 92
        let infoRightX = w - pad

        let bigWattAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 23, weight: .bold),
            .foregroundColor: accent
        ]
        NSString(string: formatWatts(snapshot.watts)).draw(at: NSPoint(x: infoX, y: topY + 42), withAttributes: bigWattAttrs)

        let subModeLabel = snapshot.isCharging ? "Şarj Gücü" : (snapshot.isPluggedIn ? "Sistem / Adaptör" : "Pil Tüketimi")
        let subModeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: secondaryText
        ]
        let subNS = NSString(string: subModeLabel)
        let subSize = subNS.size(withAttributes: subModeAttrs)
        subNS.draw(at: NSPoint(x: infoRightX - subSize.width, y: topY + 51), withAttributes: subModeAttrs)

        let cpuStr = snapshot.cpuTempC.map { String(format: "%.0f°", $0) } ?? "--"
        let battTempStr = snapshot.batteryTempC.map { String(format: "%.0f°", $0) } ?? "--"
        let healthStr: String
        if snapshot.healthPercent > 0 {
            healthStr = "%\(Int(snapshot.healthPercent.rounded())) · \(snapshot.cycleCount) devir"
        } else {
            healthStr = "—"
        }

        let rows: [(String, String)] = [
            ("Ortalama", formatWatts(snapshot.averageWatts)),
            ("CPU / Pil", "\(cpuStr) / \(battTempStr)"),
            ("Pil Sağlığı", healthStr)
        ]

        let lblAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: secondaryText
        ]
        let valAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: secondaryVal
        ]

        var y = topY + 74
        for (label, value) in rows {
            NSString(string: label).draw(at: NSPoint(x: infoX, y: y), withAttributes: lblAttrs)
            let vNS = NSString(string: value)
            let vSize = vNS.size(withAttributes: valAttrs)
            vNS.draw(at: NSPoint(x: infoRightX - vSize.width, y: y), withAttributes: valAttrs)
            y += 17.5
        }

        // 4. Alt sparkline grafik + saat
        let timeStr = WattWidgetContentView.timeFormatter.string(from: snapshot.timestamp)
        let timeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: tertiaryText
        ]
        let timeNS = NSString(string: timeStr)
        let timeSize = timeNS.size(withAttributes: timeAttrs)
        timeNS.draw(at: NSPoint(x: w - pad - timeSize.width, y: topY + 157), withAttributes: timeAttrs)

        let sparkW = (w - pad - timeSize.width - 10) - pad
        drawSparkline(
            in: NSRect(x: pad, y: topY + 140, width: max(120, sparkW), height: 38),
            values: snapshot.wattHistory,
            color: accent
        )
    }
}

@MainActor
final class WattWhatDesktopWidgetController: NSObject, NSWindowDelegate {
    private let config = WattWidgetConfig.shared
    private var window: WattWidgetWindow?
    private var contentView: WattWidgetContentView?
    private var recentWatts: [Double] = []
    private var latestSnapshot: WattWidgetSnapshot

    var onRefreshRequested: (() -> Void)?
    var onOpenDashboardRequested: (() -> Void)?
    var onOpenBatterySettingsRequested: (() -> Void)?
    var onStateChanged: (() -> Void)?

    override init() {
        self.latestSnapshot = WattWidgetSnapshot(
            watts: 0,
            averageWatts: 0,
            netBatteryWatts: 0,
            systemLoadWatts: 0,
            batteryPercentage: 0,
            timeString: "(...)",
            isPluggedIn: false,
            isCharging: false,
            isManualLimitActive: false,
            statusBadge: "Ölçülüyor",
            batteryTempC: nil,
            cpuTempC: nil,
            healthPercent: 0,
            cycleCount: 0,
            chargeLimitPercent: 100,
            topApps: [],
            attributedTotalWatts: 0,
            wattHistory: [],
            timestamp: Date()
        )
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func seedHistory(_ points: [Double]) {
        if recentWatts.isEmpty && !points.isEmpty {
            recentWatts = Array(points.suffix(36))
        }
    }

    func show() {
        if window == nil {
            createWindow()
        }
        applyLayerMode()
        resizeWindow(keepTopLeft: true)
        clampToVisibleScreen()
        window?.orderFrontRegardless()
    }

    func hide() {
        window?.orderOut(nil)
    }

    func update(_ snapshot: WattWidgetSnapshot, appendSample: Bool = true) {
        if appendSample && snapshot.watts >= 0 {
            recentWatts.append(snapshot.watts)
            if recentWatts.count > 36 {
                recentWatts.removeFirst(recentWatts.count - 36)
            }
        }
        var updated = snapshot
        updated.wattHistory = recentWatts
        latestSnapshot = updated
        contentView?.snapshot = updated
        contentView?.needsDisplay = true
    }

    func setSize(_ size: WattWidgetSize) {
        config.size = size
        contentView?.widgetSize = size
        if window != nil {
            resizeWindow(keepTopLeft: true)
            clampToVisibleScreen()
        }
        contentView?.needsDisplay = true
        onStateChanged?()
    }

    func setLayerMode(_ mode: WattWidgetLayerMode) {
        config.layerMode = mode
        applyLayerMode()
        onStateChanged?()
    }

    func resetPosition() {
        config.savedOrigin = nil
        guard let win = window else { return }
        let origin = defaultOrigin(for: win.frame.size)
        win.setFrameOrigin(origin)
        config.savedOrigin = origin
    }

    private func desiredSize() -> NSSize {
        switch config.size {
        case .small: return NSSize(width: 176, height: 176)
        case .medium: return NSSize(width: 326, height: 192)
        case .large: return NSSize(width: 326, height: 298)
        }
    }

    private func defaultOrigin(for size: NSSize) -> NSPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Sol üst köşede DiskBar widget'ının (162pt + 24pt üst boşluk + 16pt ara) hemen altına hizalı
        let topOffset: CGFloat = 24 + 162 + 16
        return NSPoint(
            x: visible.minX + 24,
            y: visible.maxY - topOffset - size.height
        )
    }

    private func createWindow() {
        let size = desiredSize()
        let origin = config.savedOrigin ?? defaultOrigin(for: size)
        let frame = NSRect(origin: origin, size: size)

        let win = WattWidgetWindow(contentRect: frame)
        win.delegate = self

        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        fx.autoresizingMask = [.width, .height]
        fx.appearance = NSAppearance(named: .darkAqua)
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 22
        fx.layer?.masksToBounds = true

        let body = WattWidgetContentView(
            frame: NSRect(origin: .zero, size: size),
            snapshot: latestSnapshot,
            widgetSize: config.size
        )
        body.autoresizingMask = [.width, .height]
        body.onRefresh = { [weak self] in self?.onRefreshRequested?() }
        body.onOpenDashboard = { [weak self] in self?.onOpenDashboardRequested?() }
        body.onContextMenu = { [weak self] in self?.buildContextMenu() ?? NSMenu() }

        fx.addSubview(body)
        win.contentView = fx

        self.window = win
        self.contentView = body
    }

    private func resizeWindow(keepTopLeft: Bool) {
        guard let win = window else { return }
        let newSize = desiredSize()
        guard abs(win.frame.width - newSize.width) > 0.5 || abs(win.frame.height - newSize.height) > 0.5 else {
            return
        }
        var newOrigin = win.frame.origin
        if keepTopLeft {
            let oldTop = win.frame.maxY
            newOrigin.y = oldTop - newSize.height
        }
        win.setFrame(NSRect(origin: newOrigin, size: newSize), display: true, animate: false)
        config.savedOrigin = win.frame.origin
    }

    private func applyLayerMode() {
        guard let win = window else { return }
        switch config.layerMode {
        case .desktop:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            win.level = NSWindow.Level(rawValue: desktopLevel)
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        case .floating:
            win.level = .floating
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
    }

    private func clampToVisibleScreen() {
        guard let win = window else { return }
        let screen = win.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        var frame = win.frame
        if frame.maxX > visible.maxX { frame.origin.x = visible.maxX - frame.width - 12 }
        if frame.minX < visible.minX { frame.origin.x = visible.minX + 12 }
        if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height - 12 }
        if frame.minY < visible.minY { frame.origin.y = visible.minY + 12 }
        if frame.origin != win.frame.origin {
            win.setFrameOrigin(frame.origin)
        }
    }

    @objc private func screenParametersDidChange() {
        clampToVisibleScreen()
    }

    func windowDidMove(_ notification: Notification) {
        guard let origin = window?.frame.origin else { return }
        config.savedOrigin = origin
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let refreshItem = NSMenuItem(title: "⚡ Şimdi Yenile", action: #selector(handleRefresh), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let dashItem = NSMenuItem(title: "📊 Enerji Geçmişini Aç...", action: #selector(handleOpenDashboard), keyEquivalent: "")
        dashItem.target = self
        menu.addItem(dashItem)

        menu.addItem(NSMenuItem.separator())

        let sizeMenu = NSMenu(title: "Boyut")
        for s in WattWidgetSize.allCases {
            let item = NSMenuItem(title: s.title, action: #selector(handleSelectSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s
            item.state = (config.size == s) ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeItem = NSMenuItem(title: "📐 Widget Boyutu", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let layerMenu = NSMenu(title: "Konum Seviyesi")
        for m in WattWidgetLayerMode.allCases {
            let item = NSMenuItem(title: m.title, action: #selector(handleSelectLayer(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m
            item.state = (config.layerMode == m) ? .on : .off
            layerMenu.addItem(item)
        }
        let layerItem = NSMenuItem(title: "📌 Konum Seviyesi", action: nil, keyEquivalent: "")
        layerItem.submenu = layerMenu
        menu.addItem(layerItem)

        let resetPosItem = NSMenuItem(title: "↺ Konumu Sıfırla", action: #selector(handleResetPosition), keyEquivalent: "")
        resetPosItem.target = self
        menu.addItem(resetPosItem)

        menu.addItem(NSMenuItem.separator())

        let battItem = NSMenuItem(title: "🔋 Pil Ayarlarını Aç...", action: #selector(handleOpenBattery), keyEquivalent: "")
        battItem.target = self
        menu.addItem(battItem)

        let hideItem = NSMenuItem(title: "🙈 Widget'ı Gizle", action: #selector(handleHide), keyEquivalent: "")
        hideItem.target = self
        menu.addItem(hideItem)

        return menu
    }

    @objc private func handleRefresh() { onRefreshRequested?() }
    @objc private func handleOpenDashboard() { onOpenDashboardRequested?() }
    @objc private func handleOpenBattery() { onOpenBatterySettingsRequested?() }
    @objc private func handleResetPosition() { resetPosition() }

    @objc private func handleSelectSize(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? WattWidgetSize else { return }
        setSize(s)
    }

    @objc private func handleSelectLayer(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? WattWidgetLayerMode else { return }
        setLayerMode(m)
    }

    @objc private func handleHide() {
        config.isEnabled = false
        hide()
        onStateChanged?()
    }
}

extension AppDelegate {
    func setupDesktopWidget() {
        let controller = WattWhatDesktopWidgetController()
        controller.onRefreshRequested = { [weak self] in
            guard let self else { return }
            self.lastThermalSampleDate = .distantPast
            self.updateBatteryStatus()
        }
        controller.onOpenDashboardRequested = { [weak self] in
            self?.openEnergyDashboard()
        }
        controller.onOpenBatterySettingsRequested = { [weak self] in
            self?.openBatterySettings()
        }
        controller.onStateChanged = { [weak self] in
            self?.updateDesktopWidgetMenuState()
        }

        let seeded = energyHistoryStore.points.suffix(36).map { max(0.0, $0.batteryWatts) }
        controller.seedHistory(seeded)

        self.desktopWidgetController = controller
        updateDesktopWidgetMenuState()

        if WattWidgetConfig.shared.isEnabled {
            controller.show()
        }
    }

    func updateDesktopWidget(appendSample: Bool) {
        guard let controller = desktopWidgetController else { return }

        let isManualActive = lastPluggedIn
            && chargeControlConfig.mode == .manualWatts
            && (lastHelperResponse?.activeRegulationMethod.isActivelyRegulating == true)

        let badge: String
        if lastPluggedIn {
            switch chargeControlConfig.mode {
            case .manualWatts:
                let target = lastHelperResponse?.appliedTargetWatts ?? chargeControlConfig.targetWatts
                badge = "Limit \(target)W"
            case .passthroughHold:
                badge = "Güç Geçişi"
            case .forceDischarge:
                badge = "Deşarj ↓%\(chargeControlConfig.dischargeTargetPercent)"
            case .automatic:
                badge = lastIsCharging ? "Şarj Oluyor" : "Adaptörde"
            }
        } else {
            badge = "Pilde"
        }

        let avg = wattSamplesCount > 0 ? (totalWatts / Double(wattSamplesCount)) : lastWatts
        let topApps = latestDisplayedUsages.prefix(3).map { (name: $0.applicationName, watts: $0.watts) }

        let snap = WattWidgetSnapshot(
            watts: lastWatts,
            averageWatts: avg,
            netBatteryWatts: lastNetBatteryWatts,
            systemLoadWatts: lastSystemLoadWatts,
            batteryPercentage: lastPercentage,
            timeString: lastTimeString,
            isPluggedIn: lastPluggedIn,
            isCharging: lastIsCharging,
            isManualLimitActive: isManualActive,
            statusBadge: badge,
            batteryTempC: lastBatteryTemperature,
            cpuTempC: lastCPUTemperature,
            healthPercent: cachedHealthPercentage,
            cycleCount: cachedCycleCount,
            chargeLimitPercent: chargeControlConfig.maxChargeLimitPercent,
            topApps: topApps,
            attributedTotalWatts: latestAttributedWatts,
            wattHistory: [],
            timestamp: Date()
        )
        controller.update(snap, appendSample: appendSample)
    }

    func updateDesktopWidgetMenuState() {
        let cfg = WattWidgetConfig.shared
        widgetToggleItem?.state = cfg.isEnabled ? .on : .off
        for item in widgetSizeItems {
            if let s = item.representedObject as? WattWidgetSize {
                item.state = (cfg.size == s) ? .on : .off
            }
        }
        for item in widgetLayerItems {
            if let m = item.representedObject as? WattWidgetLayerMode {
                item.state = (cfg.layerMode == m) ? .on : .off
            }
        }
    }

    @objc func toggleDesktopWidget() {
        let cfg = WattWidgetConfig.shared
        cfg.isEnabled.toggle()
        if cfg.isEnabled {
            updateDesktopWidget(appendSample: false)
            desktopWidgetController?.show()
        } else {
            desktopWidgetController?.hide()
        }
        updateDesktopWidgetMenuState()
    }

    @objc func changeDesktopWidgetSize(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? WattWidgetSize else { return }
        WattWidgetConfig.shared.isEnabled = true
        desktopWidgetController?.setSize(s)
        desktopWidgetController?.show()
        updateDesktopWidgetMenuState()
    }

    @objc func changeDesktopWidgetLayer(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? WattWidgetLayerMode else { return }
        desktopWidgetController?.setLayerMode(m)
        updateDesktopWidgetMenuState()
    }

    @objc func resetDesktopWidgetPosition() {
        WattWidgetConfig.shared.isEnabled = true
        desktopWidgetController?.show()
        desktopWidgetController?.resetPosition()
        updateDesktopWidgetMenuState()
    }
}
