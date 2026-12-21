// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse (https://github.com/NoviZXC/pulse), itself based on
// Citrus Battery by Citrus Apps. Personal build, not part of upstream Vorssaint.

import AppKit
import Darwin

/// Draws the menu bar battery the way Pulse does: with the private renderer
/// behind macOS's own battery menu (BatteryUIKit), so the fill, bolt and plug
/// match the system icon exactly. Returns nil where that renderer is missing,
/// and the caller falls back to Vorssaint's SF Symbol icon.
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

    private enum Colour: String {
        case none, yellow, red
    }

    /// At or below this charge, on battery, macOS turns the fill red.
    private static let lowLevel = 0.10

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 16
        return cache
    }()

    /// The icon alone, as configured in Pulse: the percentage cut into it only
    /// while on the adapter, no text beside it, yellow in Low Power Mode and red
    /// when nearly empty on battery. `height` matches the block it replaces so
    /// the attachment keeps its baseline.
    static func menuBarImage(percent: Int, isCharging: Bool, externalConnected: Bool,
                             height: CGFloat) -> NSImage? {
        guard let renderer else { return nil }
        let clamped = max(0, min(100, percent))
        let level = Double(clamped) / 100
        let colour: Colour = ProcessInfo.processInfo.isLowPowerModeEnabled ? .yellow
            : (!externalConnected && level <= lowLevel ? .red : .none)
        // As macOS draws it: a bolt while charging or while a limit holds the
        // charge below full, the plug once it is full on the adapter.
        let charging = isCharging || (externalConnected && clamped < 99)
        let showsPercentage = externalConnected

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = "\(clamped)|\(charging)|\(externalConnected)|\(colour.rawValue)|\(height)|\(scale)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        guard let base = renderer.render(renderer.cache, renderer.selector, level, charging,
                                         externalConnected, false, false, colour == .yellow,
                                         showsPercentage, colour == .red) else { return nil }
        let solid = colour == .none ? solidFill(base) : nil
        if colour == .none, solid == nil { return nil }

        let iconSize = base.size
        let image = NSImage(size: NSSize(width: ceil(iconSize.width), height: height),
                            flipped: false) { _ in
            let iconRect = NSRect(x: 0, y: ((height - iconSize.height) / 2).rounded(),
                                  width: iconSize.width, height: iconSize.height)
            // Runs at draw time, so labelColor follows the menu bar's appearance.
            if let solid {
                solid.draw(in: iconRect)
                NSColor.labelColor.set()
                iconRect.fill(using: .sourceAtop)
            } else if let inked = inked(base, with: NSColor.labelColor) {
                inked.draw(in: iconRect)
            } else {
                base.draw(in: iconRect)
            }
            return true
        }
        image.isTemplate = false
        cache.setObject(image, forKey: key)
        return image
    }

    /// The coloured icon with its grey parts (outline, empty part, bolt) redrawn
    /// in `ink`, keeping their opacity; the coloured fill is left as it is.
    private static func inked(_ image: NSImage, with ink: NSColor) -> NSImage? {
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
