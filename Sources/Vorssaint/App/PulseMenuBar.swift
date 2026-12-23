// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse 1.1 (https://github.com/NoviZXC/pulse), itself based on
// Citrus Battery by Citrus Apps. Personal build, not part of upstream Vorssaint.

import AppKit
import IOKit.ps

/// Pulse's menu bar options, stored in Vorssaint's own defaults under "pulse.".
enum PulseMenuBarKey {
    static let format = "pulse.menuBarFormat"
    static let batterySymbol = "pulse.batterySymbol"
    static let percentInIcon = "pulse.batteryPercentInIcon"
    static let chargeVisibility = "pulse.chargeVisibility"
    static let lowPowerIndicator = "pulse.lowPowerIndicator"
    static let colouring = "pulse.batteryColouring"
    static let leafUsesColour = "pulse.leafUsesColour"
    static let leafColour = "pulse.leafColour"
    static let relativeToLimit = "pulse.chargeRelativeToLimit"
    static let dateIcon = "pulse.menuBarDateIcon"
}

/// Where the battery icon sits next to the text.
enum PulseSymbolPosition: String, CaseIterable, Identifiable {
    case none, left, right
    var id: String { rawValue }
}

/// How the menu bar shows that Low Power Mode is on.
enum PulseLowPowerIndicator: String, CaseIterable, Identifiable {
    /// A yellow battery fill, as macOS's own icon does.
    case yellow
    /// A leaf next to the battery icon.
    case leaf
    /// A leaf drawn over the battery icon, cut out of it.
    case leafOnBattery
    case none
    var id: String { rawValue }
}

/// When the battery fill is coloured, apart from Low Power Mode.
enum PulseBatteryColouring: String, CaseIterable, Identifiable {
    /// Red when nearly empty on battery, as macOS does.
    case macOS
    /// Also yellow when low on battery.
    case chargeLevel
    var id: String { rawValue }
}

/// When the menu bar shows the charge percentage.
enum PulseChargeVisibility: String, CaseIterable, Identifiable {
    case always, pluggedIn, onBattery
    var id: String { rawValue }

    func shows(pluggedIn: Bool) -> Bool {
        switch self {
        case .always: return true
        case .pluggedIn: return pluggedIn
        case .onBattery: return !pluggedIn
        }
    }
}

/// A colour stored as "#RRGGBB" (sRGB).
enum PulseColour {
    static let defaultLeaf = "#34C759"

    static func nsColor(_ hex: String) -> NSColor? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func hex(_ color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let channel = { (value: CGFloat) in Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(rgb.redComponent), channel(rgb.greenComponent),
                      channel(rgb.blueComponent))
    }
}

/// The pieces of the menu bar text, as in Pulse.
enum PulseMenuBarToken: String, CaseIterable, Identifiable {
    case charge = "%CHARGE%"
    case cycles = "%CC%"
    case temperature = "%CUSTEMP%"
    case health = "%HEALTH%"
    case timeRemaining = "%TIMEREM%"
    case status = "%STATUS%"
    case systemPower = "%SYSWATT%"
    case batteryPower = "%BATWATT%"
    case charger = "%CHARGER%"
    case day = "%DAY%"
    case date = "%DATE%"
    case weekday = "%WEEKDAY%"
    case dayMonth = "%DAYMONTH%"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .charge: return "Charge %"
        case .cycles: return "Cycles"
        case .temperature: return "Temperature"
        case .health: return "Health"
        case .timeRemaining: return "Time Remaining"
        case .status: return "Charge Status"
        case .systemPower: return "System Usage"
        case .batteryPower: return "Battery In/Out"
        case .charger: return "Charger"
        case .day: return "Day"
        case .date: return "Date"
        case .weekday: return "Weekday"
        case .dayMonth: return "Day and Month"
        }
    }

    /// Vorssaint's battery block was the icon alone, so that stays the default.
    static let defaultFormat = ""

    var isDate: Bool { [.day, .date, .weekday, .dayMonth].contains(self) }

    /// The tokens in `format`, in order of first appearance; other text is ignored.
    static func tokens(in format: String) -> [PulseMenuBarToken] {
        allCases
            .compactMap { token in format.range(of: token.rawValue).map { (token, $0.lowerBound) } }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// The format string showing `tokens`, separated by spaces.
    static func format(_ tokens: [PulseMenuBarToken]) -> String {
        tokens.map(\.rawValue).joined(separator: " ")
    }
}

/// The user's choices, read once per draw.
struct PulseMenuBarPreferences: Equatable {
    var format = PulseMenuBarToken.defaultFormat
    var symbolPosition = PulseSymbolPosition.left
    var percentInIcon = false
    var chargeVisibility = PulseChargeVisibility.always
    var lowPowerIndicator = PulseLowPowerIndicator.yellow
    var colouring = PulseBatteryColouring.macOS
    var leafUsesColour = false
    var leafColour = PulseColour.defaultLeaf
    var relativeToLimit = false
    var dateIcon = true

    static func current(_ defaults: UserDefaults = .standard) -> PulseMenuBarPreferences {
        var p = PulseMenuBarPreferences()
        if let value = defaults.string(forKey: PulseMenuBarKey.format) { p.format = value }
        if let value = defaults.string(forKey: PulseMenuBarKey.batterySymbol).flatMap(PulseSymbolPosition.init) {
            p.symbolPosition = value
        }
        p.percentInIcon = defaults.bool(forKey: PulseMenuBarKey.percentInIcon)
        if let value = defaults.string(forKey: PulseMenuBarKey.chargeVisibility).flatMap(PulseChargeVisibility.init) {
            p.chargeVisibility = value
        }
        if let value = defaults.string(forKey: PulseMenuBarKey.lowPowerIndicator).flatMap(PulseLowPowerIndicator.init) {
            p.lowPowerIndicator = value
        }
        if let value = defaults.string(forKey: PulseMenuBarKey.colouring).flatMap(PulseBatteryColouring.init) {
            p.colouring = value
        }
        p.leafUsesColour = defaults.bool(forKey: PulseMenuBarKey.leafUsesColour)
        if let value = defaults.string(forKey: PulseMenuBarKey.leafColour) { p.leafColour = value }
        p.relativeToLimit = defaults.bool(forKey: PulseMenuBarKey.relativeToLimit)
        p.dateIcon = defaults.object(forKey: PulseMenuBarKey.dateIcon) as? Bool ?? true
        return p
    }
}

/// Values available to the menu bar text.
struct PulseMenuBarValues {
    var chargeFraction: Double?
    /// The charge is shown as a share of the charge limit, marked "100·%".
    var chargeIsRelative = false
    /// False hides the charge token, as chosen with `PulseChargeVisibility`.
    var showsCharge = true
    var cycleCount: Int?
    var temperatureText: String?
    var healthFraction: Double?
    var timeRemainingMinutes: Int?
    /// macOS is still estimating the time (shown "--:--").
    var isCalculatingTimeRemaining = false
    var isCharging = false
    var isExternalPowerConnected = false
    var isFullyCharged = false
    var systemWatts: Double?
    var batteryWatts: Double?
    var chargerWatts: Int?
    var date = Date()
    var locale: Locale = .autoupdatingCurrent
    var timeZone: TimeZone = .autoupdatingCurrent
    var showsDateIcon = false
}

/// Turns a format string into the menu bar text.
enum PulseMenuBarFormatter {
    /// Stands in the text for the small calendar drawn before the date.
    static let dateIconMarker = "\u{E000}"
    /// Starts the day ("\u{E001}21") drawn inside a calendar.
    static let dayCalendarMarker = "\u{E001}"

    static let separators: Set<String> = ["·", "•", "|", "/", "-", "–", "—"]

    /// Replaces every token in `format`; unavailable values render as "–", and a
    /// token with nothing to show is left out along with a space beside it.
    static func render(_ format: String, values v: PulseMenuBarValues) -> String {
        var text = format
        var removed = false
        let shown = PulseMenuBarToken.tokens(in: format)
        let dayCalendar = v.showsDateIcon && shown.contains(.day)
        let iconToken = v.showsDateIcon && !dayCalendar ? shown.first(where: \.isDate) : nil
        for token in PulseMenuBarToken.allCases where text.contains(token.rawValue) {
            var value = value(for: token, in: v) ?? "–"
            if token == iconToken, !value.isEmpty { value = dateIconMarker + value }
            if dayCalendar, token == .day, !value.isEmpty { value = dayCalendarMarker + value }
            if value.isEmpty {
                removed = true
                for spaced in [" " + token.rawValue, token.rawValue + " ", token.rawValue] {
                    text = text.replacingOccurrences(of: spaced, with: "")
                }
            } else {
                text = text.replacingOccurrences(of: token.rawValue, with: value)
            }
        }
        if removed { text = dropStraySeparators(text) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// After a token is left out, a separator beside it can end up at either end
    /// or next to another: those go.
    static func dropStraySeparators(_ text: String) -> String {
        var words: [String] = []
        for word in text.split(separator: " ").map(String.init) {
            if separators.contains(word), words.last.map(separators.contains) ?? true { continue }
            words.append(word)
        }
        while let last = words.last, separators.contains(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    static func value(for token: PulseMenuBarToken, in v: PulseMenuBarValues) -> String? {
        switch token {
        case .charge:
            guard v.showsCharge else { return "" }
            return v.chargeFraction.map { "\(Int(($0 * 100).rounded()))\(v.chargeIsRelative ? "·" : "")%" }
        case .cycles:
            return v.cycleCount.map(String.init)
        case .temperature:
            return v.temperatureText
        case .health:
            return v.healthFraction.map { "\(Int(($0 * 100).rounded()))%" }
        case .timeRemaining:
            // Nothing to count down when full or when charging is paused on the
            // adapter; "Full" and "Not charging" are the status token's to show.
            if v.isFullyCharged || (v.isExternalPowerConnected && !v.isCharging) { return "" }
            if v.isCalculatingTimeRemaining { return "--:--" }
            return v.timeRemainingMinutes.map { String(format: "%d:%02d", $0 / 60, $0 % 60) }
        case .status:
            if v.isFullyCharged { return "Full" }
            if v.isCharging { return "Charging" }
            return v.isExternalPowerConnected ? "Not charging" : "Battery"
        case .systemPower:
            return v.systemWatts.map { String(format: "%.1f W", $0) }
        case .batteryPower:
            return v.batteryWatts.map { String(format: "%@%.1f W", $0 >= 0 ? "+" : "−", abs($0)) }
        case .charger:
            return v.chargerWatts.flatMap { $0 > 0 ? "\($0) W" : nil }
        case .day, .date, .weekday, .dayMonth:
            return dateText(for: token, in: v)
        }
    }

    /// The date pieces, each in the region's own order and words.
    static func dateText(for token: PulseMenuBarToken, in v: PulseMenuBarValues) -> String? {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: v.locale,
                                     calendar: v.locale.calendar, timeZone: v.timeZone)
        switch token {
        case .day: style = style.day()
        case .date: style = style.day().month(.defaultDigits)
        case .weekday: style = style.weekday(.abbreviated)
        case .dayMonth: style = style.day().month(.abbreviated)
        default: return nil
        }
        return v.date.formatted(style)
    }
}

/// Small drawing helpers shared by the label and the battery icon.
enum PulseDrawing {
    /// `image`'s shape in `color`, drawn lazily so a dynamic colour resolves
    /// against the appearance it is drawn into.
    static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
}

/// The menu bar battery block drawn as Pulse 1.1 draws its status item: the
/// battery icon (macOS's own), an optional Low Power Mode leaf, and the user's
/// text, with the date in a calendar when chosen.
enum PulseMenuBar {
    /// At or below this charge, on battery, "By charge level" turns the fill yellow.
    static let lowLevel = 0.20

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 12
        return cache
    }()

    /// Vorssaint redraws the menu bar when a reading arrives, which can be
    /// 15 s apart; the day turning over, the region or time zone changing and
    /// Low Power Mode change what's drawn without a new reading, so they ask
    /// for a redraw the way a settings change does.
    private static let observers: [NSObjectProtocol] = {
        let names: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemTimeZoneDidChange,
                                          NSLocale.currentLocaleDidChangeNotification,
                                          .NSProcessInfoPowerStateDidChange]
        return names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
                }
            }
        }
    }()

    /// The values for the text from Vorssaint's latest reading.
    static func values(percent: Int, isCharging: Bool, externalConnected: Bool,
                       preferences p: PulseMenuBarPreferences, limit: ChargeLimit) -> PulseMenuBarValues {
        let snapshot = SystemMonitor.shared.snapshot
        let power = snapshot.power
        let actual = Double(max(0, min(100, percent))) / 100
        let relative = p.relativeToLimit && limit.limitPercent != nil
        var v = PulseMenuBarValues()
        v.chargeFraction = relative ? limit.fractionOfLimit(actual) : actual
        v.chargeIsRelative = relative
        v.showsCharge = p.chargeVisibility.shows(pluggedIn: externalConnected)
        v.cycleCount = power?.cycleCount
        let shown = PulseMenuBarToken.tokens(in: p.format)
        // Vorssaint samples the battery temperature only when something of its
        // own asks for it, so read it here when the text needs it.
        if shown.contains(.temperature) {
            v.temperatureText = (snapshot.batteryTemperature ?? BatteryReadings.temperatureCelsius())
                .map(temperatureText)
        }
        v.healthFraction = power?.healthPercent.map { $0 / 100 }
        // As Pulse: time to empty on battery, time to full while charging.
        if shown.contains(.timeRemaining) {
            let time = BatteryReadings.timeRemaining()
            v.timeRemainingMinutes = time.minutes
            v.isCalculatingTimeRemaining = time.calculating
        }
        v.isCharging = isCharging
        v.isExternalPowerConnected = externalConnected
        v.isFullyCharged = externalConnected && !isCharging && percent >= 100
        v.systemWatts = power?.systemWatts
        v.batteryWatts = power?.batteryWatts
        v.chargerWatts = power?.adapterMaxWatts.map { Int($0.rounded()) }
        v.showsDateIcon = p.dateIcon
        return v
    }

    private static func temperatureText(_ celsius: Double) -> String {
        let unit = UserDefaults.standard.string(forKey: DefaultsKey.temperatureUnit)
            .flatMap(TemperatureUnit.init) ?? .celsius
        switch unit {
        case .celsius: return String(format: "%.1f°C", celsius)
        case .fahrenheit: return String(format: "%.1f°F", celsius * 9 / 5 + 32)
        }
    }

    /// The icon's fill colour and Low Power Mode leaf, by Pulse's rules: macOS's
    /// yellow in Low Power Mode, red when nearly empty on battery; the leaf can
    /// replace the yellow, and "By charge level" adds yellow when low.
    private static func style(actual: Double, onBattery: Bool, lowPowerMode: Bool,
                              p: PulseMenuBarPreferences) -> (fill: SystemBatteryIcon.Colour, leaf: Bool, leafOnIcon: Bool) {
        if lowPowerMode && p.lowPowerIndicator == .yellow { return (.yellow, false, false) }
        let fill: SystemBatteryIcon.Colour
        if onBattery && actual <= SystemBatteryIcon.lowLevel { fill = .red }
        else if p.colouring == .chargeLevel && onBattery && actual <= lowLevel { fill = .yellow }
        else { fill = .none }
        let leaf = lowPowerMode && (p.lowPowerIndicator == .leaf || p.lowPowerIndicator == .leafOnBattery)
        return (fill, leaf, leaf && p.lowPowerIndicator == .leafOnBattery)
    }

    /// The SF Symbol drawn where macOS's renderer isn't available.
    private static func fallbackSymbol(level: Double, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case 0.88...: return "battery.100percent"
        case 0.63..<0.88: return "battery.75percent"
        case 0.38..<0.63: return "battery.50percent"
        case 0.13..<0.38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    /// A piece of the label laid out left to right.
    private struct Piece {
        var size: NSSize
        var draw: (NSRect, NSColor) -> Void
    }

    /// The whole label, `height` points tall. With `ink` nil everything follows
    /// the menu bar's text colour (labelColor, resolved while drawing).
    static func image(percent: Int, isCharging: Bool, externalConnected: Bool, height: CGFloat,
                      ink fixedInk: NSColor? = nil,
                      preferences: PulseMenuBarPreferences = .current()) -> NSImage? {
        _ = observers
        let p = preferences
        let limit = ChargeLimit.current
        let actual = Double(max(0, min(100, percent))) / 100
        let values = values(percent: percent, isCharging: isCharging, externalConnected: externalConnected,
                            preferences: p, limit: limit)
        let text = PulseMenuBarFormatter.render(p.format, values: values)
        let level = p.relativeToLimit ? limit.fractionOfLimit(actual) : actual
        // A bolt while charging and, as macOS draws it, while a limit holds the charge.
        let charging = isCharging || (externalConnected && limit.isHolding(fraction: actual))
        let percentInIcon = p.percentInIcon && p.chargeVisibility.shows(pluggedIn: externalConnected)
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let style = style(actual: actual, onBattery: !externalConnected, lowPowerMode: lowPower, p: p)
        let showsIcon = p.symbolPosition != .none || text.isEmpty
        let systemIcon = SystemBatteryIcon.isAvailable
        let iconHasMark = systemIcon ? percentInIcon || charging || externalConnected : charging
        let leafOnIcon = style.leaf && style.leafOnIcon && showsIcon && !iconHasMark
        let leafBeside = style.leaf && !leafOnIcon
        let fill: SystemBatteryIcon.Colour = systemIcon ? style.fill : .none
        let leafColour = p.leafUsesColour ? PulseColour.nsColor(p.leafColour) : nil
        // Keep Awake colours the battery's outline and empty part; a red or
        // yellow fill keeps its colour.
        let keepAwake = keepAwakeColour()

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = [text, p.symbolPosition.rawValue, "\(Int((level * 1000).rounded()))", "\(charging)",
                   "\(externalConnected)", "\(percentInIcon)", fill.rawValue, "\(showsIcon)", "\(leafOnIcon)",
                   "\(leafBeside)", leafColour.flatMap(PulseColour.hex) ?? "-",
                   fixedInk.flatMap(PulseColour.hex) ?? "label", keepAwake == nil ? "-" : KeepAwakeIconTint.current.rawValue,
                   "\(height)", "\(scale)"]
            .joined(separator: "|") as NSString
        if let cached = cache.object(forKey: key) { return cached }

        // The icon group: battery and, beside or on it, the leaf.
        var iconGroup: [Piece] = []
        if showsIcon {
            if let icon = SystemBatteryIcon.icon(level: level, charging: charging, pluggedIn: externalConnected,
                                                 showsPercentage: percentInIcon, colour: fill) {
                if leafOnIcon, let leaf = PulseDrawing.symbol("leaf.fill", size: 15) {
                    let size = NSSize(width: icon.size.width, height: min(height, icon.size.height + 8))
                    iconGroup.append(Piece(size: size) { rect, ink in
                        drawLeafOnIcon(icon, leaf: leaf, in: rect, ink: keepAwake ?? ink, leafColour: leafColour ?? ink)
                    })
                } else {
                    iconGroup.append(Piece(size: icon.size) { rect, ink in icon.draw(in: rect, ink: keepAwake ?? ink) })
                }
            } else if let symbol = PulseDrawing.symbol(fallbackSymbol(level: level, charging: charging), size: 13) {
                iconGroup.append(Piece(size: symbol.size) { rect, ink in
                    PulseDrawing.tinted(symbol, keepAwake ?? ink).draw(in: rect)
                })
            }
        }
        if leafBeside, let leaf = PulseDrawing.symbol("leaf.fill", size: 11) {
            iconGroup.append(Piece(size: leaf.size) { rect, ink in
                PulseDrawing.tinted(leaf, leafColour ?? ink).draw(in: rect)
            })
        }

        let textPieces = self.textPieces(text)
        var row: [(pieces: [Piece], spacing: CGFloat)] = []
        let iconRow = (pieces: iconGroup, spacing: CGFloat(2))
        if !iconGroup.isEmpty && p.symbolPosition != .right { row.append(iconRow) }
        if !textPieces.isEmpty { row.append((textPieces, 4)) }
        if !iconGroup.isEmpty && p.symbolPosition == .right { row.append(iconRow) }
        guard !row.isEmpty else { return nil }

        let groupWidths = row.map { group in
            group.pieces.map(\.size.width).reduce(0, +) + group.spacing * CGFloat(max(0, group.pieces.count - 1))
        }
        let width = ceil(groupWidths.reduce(0, +) + groupGap * CGFloat(row.count - 1))
        func label(_ ink: NSColor) -> NSImage {
            NSImage(size: NSSize(width: max(1, width), height: height), flipped: false) { _ in
                var x: CGFloat = 0
                for (index, group) in row.enumerated() {
                    if index > 0 { x += groupGap }
                    for (pieceIndex, piece) in group.pieces.enumerated() {
                        if pieceIndex > 0 { x += group.spacing }
                        let rect = NSRect(x: x, y: ((height - piece.size.height) / 2).rounded(),
                                          width: piece.size.width, height: piece.size.height)
                        piece.draw(rect, ink)
                        x += piece.size.width
                    }
                }
                return true
            }
        }
        let image = label(fixedInk ?? .labelColor)
        let leafIsColoured = leafColour != nil && (leafOnIcon || leafBeside)
        if fixedInk == nil && fill == .none && !leafIsColoured && !(keepAwake != nil && showsIcon) {
            templates.setObject(label(.black), forKey: image)
        }
        if keepAwake != nil && showsIcon && !iconGroup.isEmpty { keepAwakeImages.add(image) }
        cache.setObject(image, forKey: key)
        return image
    }

    /// The colour Keep Awake gives the battery icon while a session runs: the
    /// one chosen for Vorssaint's glyph, which then stays hidden.
    static func keepAwakeColour() -> NSColor? {
        guard KeepAwakeManager.shared.isActive else { return nil }
        switch KeepAwakeIconTint.current {
        case .orange: return .systemOrange
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .none: return nil
        }
    }

    /// For each label drawn only in the menu bar's text colour, the same label as
    /// a mask that macOS can tint and, on an inactive display, dim.
    private static let templates = NSMapTable<NSImage, NSImage>.weakToStrongObjects()
    private static var lastTemplate: (label: NSImage, glyph: NSImage?, image: NSImage)?

    /// One template image with `glyph` and the label in `title`, or nil when the
    /// title has anything else or something is coloured.
    static func template(for title: NSAttributedString, after glyph: NSImage?) -> NSImage? {
        var label: NSImage?
        var count = 0
        title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            count += 1
            label = attachment.image
        }
        let rest = title.string.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces)
        guard count == 1, rest.isEmpty, title.string.filter({ $0 == "\u{FFFC}" }).count == 1,
              let label, let mask = templates.object(forKey: label),
              glyph?.isTemplate != false else { return nil }
        if let lastTemplate, lastTemplate.label === label, lastTemplate.glyph === glyph { return lastTemplate.image }
        let lead = glyph.map { $0.size.width + 8 } ?? 0
        let size = NSSize(width: lead + mask.size.width, height: max(mask.size.height, glyph?.size.height ?? 0))
        let image = NSImage(size: size, flipped: false) { rect in
            if let glyph {
                glyph.draw(in: NSRect(x: 0, y: (rect.height - glyph.size.height) / 2,
                                      width: glyph.size.width, height: glyph.size.height))
            }
            mask.draw(in: NSRect(x: lead, y: (rect.height - mask.size.height) / 2,
                                 width: mask.size.width, height: mask.size.height))
            return true
        }
        image.isTemplate = true
        lastTemplate = (label, glyph, image)
        return image
    }

    /// The labels drawn with Keep Awake's colour, to recognise them in a title.
    private static let keepAwakeImages = NSHashTable<NSImage>.weakObjects()

    /// Whether `title` (the status item's) really shows a battery in Keep
    /// Awake's colour, so Vorssaint's glyph needn't come back to show the
    /// session. Looking at what was drawn, not at the settings, keeps a session
    /// from going unseen whenever the battery isn't there.
    static func showsKeepAwake(in title: NSAttributedString?) -> Bool {
        guard let title, title.length > 0, keepAwakeColour() != nil else { return false }
        var found = false
        title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { value, _, stop in
            if let image = (value as? NSTextAttachment)?.image, keepAwakeImages.contains(image) {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// Whether the menu bar text shows the battery temperature, which Vorssaint
    /// otherwise samples only for its own temperature readings.
    static func needsBatteryTemperature(_ defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: DefaultsKey.menuBarBattery)
            && (defaults.string(forKey: PulseMenuBarKey.format) ?? "").contains(PulseMenuBarToken.temperature.rawValue)
    }

    /// The label for Settings' menu bar preview, drawn in white on its dark bar.
    static func previewImage(percent: Int, isCharging: Bool, externalConnected: Bool,
                             readable: Bool) -> NSImage? {
        image(percent: percent, isCharging: isCharging, externalConnected: externalConnected,
              height: readable ? 22 : 20, ink: .white)
    }

    /// Between the battery and the text: wide enough that the visible gap matches
    /// the one between separate menu bar items (about 20 pt at 2x, measured),
    /// since the battery and the symbols carry a little transparent margin.
    private static let groupGap: CGFloat = 16

    /// The text split where a day goes inside a calendar or a small calendar
    /// goes before the date.
    private static func textPieces(_ text: String) -> [Piece] {
        guard !text.isEmpty else { return [] }
        var pieces: [Piece] = []
        var words: [String] = []
        func flush() {
            guard !words.isEmpty else { return }
            pieces.append(contentsOf: inlinePieces(words.joined(separator: " ")))
            words = []
        }
        for word in text.split(separator: " ").map(String.init) {
            if word.hasPrefix(PulseMenuBarFormatter.dayCalendarMarker) {
                flush()
                pieces.append(dayPiece(String(word.dropFirst(PulseMenuBarFormatter.dayCalendarMarker.count))))
            } else {
                words.append(word)
            }
        }
        flush()
        return pieces
    }

    private static let textFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)

    /// Plain text, with a small calendar where the date marker stands, a thin
    /// space before the date as in Pulse.
    private static func inlinePieces(_ text: String) -> [Piece] {
        let parts = text.components(separatedBy: PulseMenuBarFormatter.dateIconMarker)
        var pieces: [Piece] = []
        for (index, part) in parts.enumerated() {
            let words = part.trimmingCharacters(in: .whitespaces)
            let calendar = index > 0 ? PulseDrawing.symbol("calendar", size: 11) : nil
            let lead = calendar.map { $0.size.width + 2.5 } ?? 0
            let textSize = words.isEmpty ? .zero : (words as NSString).size(withAttributes: [.font: textFont])
            guard lead > 0 || !words.isEmpty else { continue }
            let size = NSSize(width: ceil(lead + textSize.width),
                              height: ceil(max(textSize.height, calendar?.size.height ?? 0)))
            pieces.append(Piece(size: size) { rect, ink in
                if let calendar {
                    PulseDrawing.tinted(calendar, ink)
                        .draw(in: NSRect(x: rect.minX, y: rect.midY - calendar.size.height / 2,
                                         width: calendar.size.width, height: calendar.size.height))
                }
                guard !words.isEmpty else { return }
                (words as NSString).draw(at: NSPoint(x: rect.minX + lead, y: rect.midY - textSize.height / 2),
                                         withAttributes: [.font: textFont, .foregroundColor: ink])
            })
        }
        return pieces
    }

    /// The day inside a small calendar: Apple's numbered symbol for 1–31, or a
    /// drawn calendar page with the text inside for other numbering systems.
    private static func dayPiece(_ day: String) -> Piece {
        if let n = Int(day), (1...31).contains(n), let symbol = PulseDrawing.symbol("\(n).calendar", size: 14) {
            return Piece(size: symbol.size) { rect, ink in PulseDrawing.tinted(symbol, ink).draw(in: rect) }
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .medium)
        return Piece(size: NSSize(width: 16, height: 14)) { rect, ink in
            ink.set()
            let page = NSBezierPath(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), xRadius: 3, yRadius: 3)
            page.lineWidth = 1.2
            page.stroke()
            NSBezierPath(rect: NSRect(x: rect.minX, y: rect.maxY - 2.5, width: rect.width, height: 2.5)).fill()
            let size = (day as NSString).size(withAttributes: [.font: font])
            (day as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.minY + (rect.height - 2.5 - size.height) / 2),
                                   withAttributes: [.font: font, .foregroundColor: ink])
        }
    }

    /// The battery with an upright leaf over its middle and a gap cut around the
    /// leaf so it stays readable against the fill and outline.
    private static func drawLeafOnIcon(_ icon: SystemBatteryIcon.Icon, leaf: NSImage, in rect: NSRect,
                                       ink: NSColor, leafColour: NSColor) {
        let layer = NSImage(size: rect.size, flipped: false) { bounds in
            let iconRect = NSRect(x: 0, y: ((bounds.height - icon.size.height) / 2).rounded(),
                                  width: icon.size.width, height: icon.size.height)
            icon.draw(in: iconRect, ink: ink)
            let centre = NSPoint(x: bounds.midX, y: bounds.midY)
            let gap: CGFloat = 1.2
            for degrees in stride(from: 0.0, to: 360.0, by: 15.0) {
                let radians = degrees * .pi / 180
                drawLeaf(leaf, colour: .black, at: NSPoint(x: centre.x + gap * cos(radians), y: centre.y + gap * sin(radians)),
                         operation: .destinationOut)
            }
            drawLeaf(leaf, colour: leafColour, at: centre, operation: .sourceOver)
            return true
        }
        layer.draw(in: rect)
    }

    /// The symbol's leaf lies diagonally: stand it upright, narrow it, then tilt it
    /// slightly to the right, as Pulse does.
    private static func drawLeaf(_ leaf: NSImage, colour: NSColor, at centre: NSPoint,
                                 operation: NSCompositingOperation) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: centre.x, yBy: centre.y)
        transform.rotate(byDegrees: 15)
        transform.scaleX(by: 0.62, yBy: 1)
        transform.rotate(byDegrees: -45)
        transform.concat()
        let size = leaf.size
        PulseDrawing.tinted(leaf, colour).draw(in: NSRect(x: -size.width / 2, y: -size.height / 2,
                                                          width: size.width, height: size.height),
                                               from: .zero, operation: operation, fraction: 1)
        context.restoreGraphicsState()
    }
}

/// Battery readings Vorssaint doesn't keep up to date for the menu bar, read
/// only when the text shows them and kept briefly.
enum BatteryReadings {
    private static let lock = NSLock()
    private static var temperature: (value: Double?, at: Date)?
    private static var time: (minutes: Int?, calculating: Bool, charging: Bool, at: Date)?

    /// The battery's own sensor, in °C (AppleSmartBattery reports hundredths).
    static func temperatureCelsius() -> Double? {
        lock.lock(); defer { lock.unlock() }
        if let temperature, Date().timeIntervalSince(temperature.at) < 30 { return temperature.value }
        var value: Double?
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            for key in ["Temperature", "VirtualTemperature"] where value == nil {
                if let raw = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Int, raw > 0 {
                    value = Double(raw) / 100
                }
            }
        }
        temperature = (value, Date())
        return value
    }

    /// macOS's estimate: to empty on battery, to full while charging.
    static func timeRemaining(charging expected: Bool? = nil) -> (minutes: Int?, calculating: Bool) {
        lock.lock(); defer { lock.unlock() }
        if let time, Date().timeIntervalSince(time.at) < 10, expected == nil || expected == time.charging { return (time.minutes, time.calculating) }
        var minutes: Int?
        var calculating = false
        var isCharging = false
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
                        as? [String: Any],
                      description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                let charging = description[kIOPSIsChargingKey] as? Bool ?? false
                isCharging = charging
                let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
                if let value = description[key] as? Int {
                    if value < 0 { calculating = true } else { minutes = value }
                }
            }
        }
        time = (minutes, calculating, isCharging, Date())
        return (minutes, calculating)
    }
}
