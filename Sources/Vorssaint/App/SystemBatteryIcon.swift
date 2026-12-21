// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse (https://github.com/NoviZXC/pulse), itself based on
// Citrus Battery by Citrus Apps. Personal build, not part of upstream Vorssaint.

import AppKit
import Darwin

/// Draws the battery the way Pulse does: with the private renderer behind
/// macOS's own battery menu (BatteryUIKit), so the fill, bolt and plug match the
/// system icon exactly. The icon is nil where that renderer is missing; the
/// menu bar label then draws the nearest SF Symbol instead.
enum SystemBatteryIcon {
    private typealias Render = @convention(c) (
        AnyObject, Selector, Double, Bool, Bool, Bool, Bool, Bool, Bool, Bool) -> NSImage?

    private static let renderer: (cache: AnyObject, selector: Selector, render: Render)? = {
        guard dlopen("/System/Library/PrivateFrameworks/BatteryUIKit.framework/BatteryUIKit", RTLD_NOW) != nil,
              let type = NSClassFromString("BUIImage") as? NSObject.Type else { return nil }
        let shared = NSSelectorFromString("sharedBUIImageCache")
        let selector = NSSelectorFromString(
            "_modernBatteryImageForLevel:charging:pluggedIn:noBattery:needsReplacement:lowPowerMode:showPercentage:useRed:")
        guard type.responds(to: shared), type.instancesRespond(to: selector),
              let cache = type.perform(shared)?.takeUnretainedValue(),
              let method = class_getInstanceMethod(type, selector) else { return nil }
        return (cache, selector, unsafeBitCast(method_getImplementation(method), to: Render.self))
    }()

    static var isAvailable: Bool { renderer != nil }

    /// macOS's colours for the fill: yellow is the one it uses for Low Power Mode.
    enum Colour: String {
        case none, yellow, red
    }

    /// At or below this charge, on battery, macOS turns the fill red.
    static let lowLevel = 0.10

    /// The icon, ready to draw in any ink: a solid alpha mask when uncoloured,
    /// or macOS's coloured image whose grey parts take the ink.
    struct Icon {
        let size: NSSize
        fileprivate let mask: NSImage?
        fileprivate let coloured: NSImage

        /// Call while drawing: a dynamic `ink` such as labelColor resolves
        /// against the appearance being drawn into.
        func draw(in rect: NSRect, ink: NSColor) {
            if let mask {
                PulseDrawing.tinted(mask, ink).draw(in: rect)
            } else if let inked = SystemBatteryIcon.inked(coloured, with: ink) {
                inked.draw(in: rect)
            } else {
                coloured.draw(in: rect)
            }
        }
    }

    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 24
        return cache
    }()

    private final class Box {
        let icon: Icon
        init(_ icon: Icon) { self.icon = icon }
    }

    /// `level` is the fill from 0 to 1; with `showsPercentage` it is also cut
    /// into the icon as digits.
    static func icon(level: Double, charging: Bool, pluggedIn: Bool, showsPercentage: Bool,
                     colour: Colour) -> Icon? {
        guard let renderer else { return nil }
        let level = min(max(level, 0), 1)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = "\(Int((level * 1000).rounded()))|\(charging)|\(pluggedIn)|\(showsPercentage)|\(colour.rawValue)|\(scale)" as NSString
        if let cached = cache.object(forKey: key) { return cached.icon }
        guard let base = renderer.render(renderer.cache, renderer.selector, level, charging, pluggedIn,
                                         false, false, colour == .yellow, showsPercentage,
                                         colour == .red) else { return nil }
        let mask = colour == .none ? solidFill(base) : nil
        if colour == .none, mask == nil { return nil }
        let icon = Icon(size: base.size, mask: mask, coloured: base)
        cache.setObject(Box(icon), forKey: key)
        return icon
    }

    /// The menu bar battery block: Pulse's label (icon plus the chosen text).
    /// `height` matches the block it replaces so the attachment keeps its baseline.
    static func menuBarImage(percent: Int, isCharging: Bool, externalConnected: Bool,
                             height: CGFloat) -> NSImage? {
        PulseMenuBar.image(percent: percent, isCharging: isCharging,
                           externalConnected: externalConnected, height: height)
    }

    /// The coloured icon with its grey parts (outline, empty part, bolt) redrawn
    /// in `ink`, keeping their opacity; the coloured fill is left as it is.
    fileprivate static func inked(_ image: NSImage, with ink: NSColor) -> NSImage? {
        guard let rgb = ink.usingColorSpace(.deviceRGB) else { return nil }
        return transformed(image) { red, green, blue, alpha in
            guard alpha > 0 else { return (0, 0, 0, 0) }
            let spread = max(red, green, blue) - min(red, green, blue)
            if spread > 0.2 * alpha { return (red, green, blue, alpha) }
            let inked = alpha * rgb.alphaComponent
            return (rgb.redComponent * inked, rgb.greenComponent * inked, rgb.blueComponent * inked, inked)
        }
    }

    /// The renderer draws the charge at 85% opacity; the menu bar shows it
    /// opaque, so raise the fill to full opacity and leave the rest as it is.
    private static func solidFill(_ image: NSImage) -> NSImage? {
        let empty = 150.0 / 255, fill = 216.0 / 255
        return transformed(image) { _, _, _, alpha in
            (0, 0, 0, alpha > empty ? min(1, empty + (alpha - empty) * (1 - empty) / (fill - empty)) : alpha)
        }
    }

    /// Redraws every pixel through `body`, which takes and returns premultiplied
    /// red, green, blue and alpha from 0 to 1.
    private static func transformed(
        _ image: NSImage, _ body: (Double, Double, Double, Double) -> (Double, Double, Double, Double)
    ) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = source.width, height = source.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for index in stride(from: 0, to: width * height * 4, by: 4) {
            let result = body(Double(pixels[index]) / 255, Double(pixels[index + 1]) / 255,
                              Double(pixels[index + 2]) / 255, Double(pixels[index + 3]) / 255)
            pixels[index] = UInt8((min(max(result.0, 0), 1) * 255).rounded())
            pixels[index + 1] = UInt8((min(max(result.1, 0), 1) * 255).rounded())
            pixels[index + 2] = UInt8((min(max(result.2, 0), 1) * 255).rounded())
            pixels[index + 3] = UInt8((min(max(result.3, 0), 1) * 255).rounded())
        }
        return context.makeImage().map { NSImage(cgImage: $0, size: image.size) }
    }
}

/// macOS's charging policy, read from the private PowerUI framework as Pulse
/// does: the Charge Limit percentage and whether Optimized Battery Charging is
/// holding the charge. Read-only. The read is synchronous XPC, so it runs off the
/// main thread at most once a minute and the icon uses the last answer.
struct ChargeLimit {
    /// macOS Charge Limit, when enabled and below 100%.
    var limitPercent: Int?
    var optimizedEngaged = false

    /// How far under a known limit the charge can sit while still held by it.
    private static let onHoldTolerance = 0.03

    func fractionOfLimit(_ fraction: Double) -> Double {
        guard let limitPercent else { return fraction }
        return min(fraction / (Double(limitPercent) / 100), 1)
    }

    /// Plugged in and not charging because a limit holds the charge below full.
    func isHolding(fraction: Double) -> Bool {
        guard fraction < 0.995 else { return false }
        if let limitPercent { return fraction >= Double(limitPercent) / 100 - Self.onHoldTolerance }
        return optimizedEngaged
    }

    private static let lock = NSLock()
    private static var cached = ChargeLimit()
    private static var readAt: Date?
    private static var reading = false
    private static let queue = DispatchQueue(label: "io.github.novizxc.charge-limit", qos: .utility)

    static var current: ChargeLimit {
        lock.lock(); defer { lock.unlock() }
        let stale = readAt.map { Date().timeIntervalSince($0) > 60 } ?? true
        if stale && !reading {
            reading = true
            queue.async {
                let value = read()
                lock.lock()
                cached = value
                readAt = Date()
                reading = false
                lock.unlock()
            }
        }
        return cached
    }

    private typealias BoolMethod = @convention(c) (AnyObject, Selector) -> Bool
    private typealias BoolErrorMethod = @convention(c) (
        AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
    private typealias FlagErrorMethod = @convention(c) (
        AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias ByteErrorMethod = @convention(c) (
        AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt8

    private static let clientType: NSObject.Type? = {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil,
              let type = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              type.instancesRespond(to: NSSelectorFromString("initWithClientName:")) else { return nil }
        return type
    }()

    /// A fresh client per read, as Pulse does, so a dropped connection recovers.
    private static func makeClient() -> AnyObject? {
        guard let clientType,
              let allocated = clientType.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
        else { return nil }
        return allocated.perform(NSSelectorFromString("initWithClientName:"),
                                 with: "io.github.novizxc.vorssaint")?.takeUnretainedValue()
    }

    private static func implementation<T>(_ client: AnyObject, _ name: String, as _: T.Type) -> (Selector, T)? {
        let selector = NSSelectorFromString(name)
        guard client.responds(to: selector),
              let cls = object_getClass(client),
              let method = class_getInstanceMethod(cls, selector) else { return nil }
        return (selector, unsafeBitCast(method_getImplementation(method), to: T.self))
    }

    private static func read() -> ChargeLimit {
        autoreleasepool {
            var result = ChargeLimit()
            guard let client = makeClient() else { return result }
            // Every selector is checked: the private API changes between macOS versions.
            var error: NSError?
            if let (sel, supported) = implementation(client, "isMCLSupported", as: BoolMethod.self),
               supported(client, sel),
               let (enabledSel, enabled) = implementation(client, "isMCLCurrentlyEnabled:", as: FlagErrorMethod.self),
               enabled(client, enabledSel, &error) == 1, error == nil,
               let (limitSel, limit) = implementation(client, "getMCLLimitWithError:", as: ByteErrorMethod.self) {
                let percent = Int(limit(client, limitSel, &error))
                if error == nil, (50..<100).contains(percent) { result.limitPercent = percent }
            }
            error = nil
            if let (sel, supported) = implementation(client, "isOBCSupported", as: BoolMethod.self),
               supported(client, sel),
               let (engagedSel, engaged) = implementation(client, "isOBCEngaged:", as: BoolErrorMethod.self) {
                let isEngaged = engaged(client, engagedSel, &error)
                result.optimizedEngaged = isEngaged && error == nil
            }
            return result
        }
    }
}
