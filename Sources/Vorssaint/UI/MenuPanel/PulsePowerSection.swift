// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse (https://github.com/NoviZXC/pulse), itself based on
// Citrus Battery by Citrus Apps. Personal build, not part of upstream Vorssaint.

import AppKit
import SwiftUI

/// A block of Pulse's panel, which can be hidden or moved. The names are saved
/// in the layout, so keep them stable.
enum PulsePowerBlock: String, CaseIterable, Identifiable {
    case ring, charge, health, doubleBar, circles, battery, system, fan, significantEnergy, devices

    var id: String { rawValue }

    /// The ring and the bars are drawn as one group.
    var isMeter: Bool { [.ring, .charge, .health, .doubleBar].contains(self) }

    /// Blocks that show other blocks' readings another way: hidden until turned on.
    static let hiddenByDefault: Set<PulsePowerBlock> = [.doubleBar, .circles]

    /// Whether this Mac can ever show the block.
    var isAvailable: Bool {
        switch self {
        case .ring, .charge, .health, .doubleBar, .circles, .battery: return PowerSampler.hasInternalBattery
        case .fan: return AppFeature.fanControl.isAvailable && SystemMonitor.fanTelemetryAvailable
        case .system, .significantEnergy, .devices: return true
        }
    }

    var title: String {
        switch self {
        case .ring: return "Charge Ring"
        case .charge: return "Charge"
        case .health: return "Health"
        case .doubleBar: return "Double Bar"
        case .circles: return "Circles"
        case .battery: return "Battery"
        case .system: return "System"
        case .fan: return "Fan"
        case .significantEnergy: return "Using Significant Energy"
        case .devices: return "Devices"
        }
    }

    /// What the block shows, for choosing it.
    var contents: String {
        switch self {
        case .ring: return "Charge and the time left"
        case .charge: return "Charge percentage and bar"
        case .health: return "Maximum capacity and bar"
        case .doubleBar: return "Charge and health in one wide bar"
        case .circles: return "Four readings of your choice"
        case .battery: return "Cycles, temperature, charge limit"
        case .system: return "Power draw, charging or discharging"
        case .fan: return "Fan speed and CPU temperature"
        case .significantEnergy: return "Apps macOS flags for energy use"
        case .devices: return "Keyboard, mouse and headphone charge"
        }
    }

    var tint: Color {
        switch self {
        case .ring, .charge, .doubleBar: return .green
        case .health: return .pink
        case .circles: return .indigo
        case .battery: return .gray
        case .system: return .orange
        case .fan: return .teal
        case .significantEnergy: return .red
        case .devices: return .blue
        }
    }

    var symbol: String {
        switch self {
        case .ring: return "circle.dashed"
        case .charge: return "battery.75percent"
        case .health: return "heart.fill"
        case .doubleBar: return "rectangle.split.2x1.fill"
        case .circles: return "circle.grid.2x2.fill"
        case .battery: return "arrow.triangle.2.circlepath"
        case .system: return "bolt.fill"
        case .fan: return "fan.fill"
        case .significantEnergy: return "flame.fill"
        case .devices: return "keyboard.fill"
        }
    }
}

/// Which blocks show, in what order. Saved as one string, as in Pulse: a
/// leading `-` marks a hidden block.
struct PulsePowerLayout: Equatable {
    static let key = "pulse.powerLayout"
    static let standard = PulsePowerLayout(order: PulsePowerBlock.allCases,
                                           hidden: PulsePowerBlock.hiddenByDefault)

    var order: [PulsePowerBlock]
    var hidden: Set<PulsePowerBlock>

    init(order: [PulsePowerBlock], hidden: Set<PulsePowerBlock>) {
        self.order = order
        self.hidden = hidden
    }

    /// Unknown or repeated names are skipped; blocks the string doesn't mention
    /// go at their default place, shown unless they're hidden by default.
    init(stored: String?) {
        var order: [PulsePowerBlock] = []
        var hidden = Set<PulsePowerBlock>()
        for part in (stored ?? "").split(separator: ",") {
            let isHidden = part.hasPrefix("-")
            guard let block = PulsePowerBlock(rawValue: String(isHidden ? part.dropFirst() : part)),
                  !order.contains(block) else { continue }
            order.append(block)
            if isHidden { hidden.insert(block) }
        }
        for (index, block) in PulsePowerBlock.allCases.enumerated() where !order.contains(block) {
            let before = PulsePowerBlock.allCases[..<index].last { order.contains($0) }
            let position = before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            order.insert(block, at: position)
            if PulsePowerBlock.hiddenByDefault.contains(block) { hidden.insert(block) }
        }
        self.init(order: order, hidden: hidden)
    }

    var stored: String {
        order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",")
    }

    static var current: PulsePowerLayout {
        PulsePowerLayout(stored: UserDefaults.standard.string(forKey: key))
    }

    func shows(_ block: PulsePowerBlock) -> Bool { block.isAvailable && !hidden.contains(block) }

    /// Puts `block` where `target` is, pushing the rest along.
    mutating func move(_ block: PulsePowerBlock, to target: PulsePowerBlock) {
        guard block != target, let from = order.firstIndex(of: block),
              let to = order.firstIndex(of: target) else { return }
        order.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
    }

    private var showsTemperatureCircle: Bool {
        shows(.circles) && PulsePanelCircles.current.readings.contains(.temperature)
    }

    /// What the monitor must read while the tab is open.
    var monitorNeeds: SystemMonitorPanelNeeds {
        SystemMonitorPanelNeeds(power: true, peripheralBattery: shows(.devices),
                                cpuTemperature: shows(.fan), batteryTemperature: shows(.battery) || showsTemperatureCircle,
                                fanSpeed: shows(.fan))
    }
}

/// The panel's Power tab, drawn as Pulse's panel. Its edit button lists the
/// same blocks as Settings → Menu bar.
struct PulsePowerSection: View {
    var collapsible = true
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(PulsePowerLayout.key) private var stored = PulsePowerLayout.standard.stored

    var body: some View {
        PanelSection(.power, title: l10n.s.powerSection, collapsible: collapsible, supportsEditing: true,
                     resetAction: { stored = PulsePowerLayout.standard.stored }) { editing in
            if editing {
                PulsePowerBlockList()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .panelCard(interactive: false, padded: false)
            } else {
                PulsePowerContent()
                    .panelCard(interactive: false, padded: false)
            }
        }
    }
}

/// The blocks themselves, also used by the preview in Settings.
struct PulsePowerContent: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @AppStorage(PulsePowerLayout.key) private var stored = PulsePowerLayout.standard.stored
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius.rawValue
    @StateObject private var energy = PulseSignificantEnergyMonitor()
    @State private var windowVisible = false

    var body: some View {
        let layout = PulsePowerLayout(stored: stored)
        let blocks = layout.order.filter { layout.shows($0) && hasContent($0) }
        VStack(alignment: .leading, spacing: 0) {
            header(showsTime: !blocks.contains(.ring))
            ForEach(Array(blocks.enumerated()), id: \.element) { index, block in
                if separatorBefore(index, in: blocks) { PulseSeparator() }
                content(of: block)
            }
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
        .background(WindowVisibilityReader { windowVisible = $0 })
        .onAppear { energy.setActive(windowVisible && layout.shows(.significantEnergy)) }
        .onChange(of: windowVisible && layout.shows(.significantEnergy)) { _, active in energy.setActive(active) }
        .onDisappear { energy.setActive(false) }
    }

    private var power: PowerReading? { monitor.snapshot.power }

    /// One goes between blocks, except inside the ring and bars, and
    /// before the first block unless that's a bar, as in macOS's battery menu.
    private func separatorBefore(_ index: Int, in blocks: [PulsePowerBlock]) -> Bool {
        guard index > 0 else { return !blocks[index].isMeter }
        return !(blocks[index - 1].isMeter && blocks[index].isMeter)
    }

    private func hasContent(_ block: PulsePowerBlock) -> Bool {
        switch block {
        case .ring, .charge, .doubleBar: return power?.chargePercent != nil
        case .circles: return power?.hasBattery == true
        case .health: return power?.healthPercent != nil
        case .battery: return power?.hasBattery == true
        case .system: return power?.systemWatts != nil || power?.batteryWatts != nil
        case .fan: return !monitor.snapshot.fanSpeeds.isEmpty
        case .significantEnergy: return !energy.apps.isEmpty
        case .devices: return !monitor.snapshot.peripheralBatteries.isEmpty
        }
    }

    /// The time left goes under the Mac's name unless the ring shows it.
    private func header(showsTime: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(PulseMacName.current)
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
            Text(statusLine(showsTime: showsTime))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .pulseRow(vertical: 6)
    }

    private func statusLine(showsTime: Bool) -> String {
        guard let power else { return "Reading…" }
        guard power.hasBattery else { return "Power Source: Power Adapter" }
        var parts = ["Power Source: \(power.externalConnected ? "Power Adapter" : "Battery")"]
        if power.externalConnected && !power.isCharging {
            let charge = Double(power.chargePercent ?? 0) / 100
            if charge >= 0.995 {
                parts.append("Fully Charged")
            } else if ChargeLimit.current.isHolding(fraction: charge) {
                parts.append("Charging On Hold")
            }
        } else if showsTime, let time = PulseBatteryTimeKeeper.shared.current {
            parts.append(time.summary)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func content(of block: PulsePowerBlock) -> some View {
        switch block {
        case .ring:
            if let power { PulseChargeRing(power: power, time: PulseBatteryTimeKeeper.shared.current) }
        case .doubleBar:
            if let power { PulseDoubleBar(power: power) }
        case .circles:
            if let power {
                PulseCircles(power: power, time: PulseBatteryTimeKeeper.shared.current,
                             temperature: batteryTemperature)
            }
        case .charge:
            let charge = Double(power?.chargePercent ?? 0) / 100
            PulseMeter(title: "Charge", value: "\(power?.chargePercent ?? 0)%", fraction: charge,
                       tint: power?.externalConnected == false && charge <= SystemBatteryIcon.lowLevel ? .red : .green)
        case .health:
            let health = (power?.healthPercent ?? 0) / 100
            PulseMeter(title: "Health", value: "\(Int((health * 100).rounded()))%", fraction: health,
                       tint: health >= 0.8 ? .green : health >= 0.6 ? .orange : .red)
        case .battery:
            PulseHeader(title: "Battery")
            PulseValueRow(title: "Cycles", value: power?.cycleCount.map(String.init))
            PulseValueRow(title: "Temperature", value: batteryTemperature)
            if let limit = ChargeLimit.current.limitPercent {
                PulseValueRow(title: "Charge Limit", value: "\(limit)%")
            }
            if ProcessInfo.processInfo.isLowPowerModeEnabled {
                PulseValueRow(title: "Low Power Mode", value: "On")
            }
        case .system:
            PulseHeader(title: "System")
            PulseValueRow(title: "Power", value: power?.systemWatts.map(watts))
            if power?.externalConnected == true, let adapter = power?.adapterWatts {
                PulseValueRow(title: "Power Adapter", value: watts(adapter))
            }
            if power?.hasBattery == true, let flow = power?.batteryWatts {
                if abs(flow) < 0.05 {
                    PulseValueRow(title: "Battery", value: power?.externalConnected == true ? "Not charging" : "Idle")
                } else {
                    PulseValueRow(title: flow > 0 ? "Charging with" : "Discharging with", value: watts(abs(flow)))
                }
            }
        case .fan:
            PulseFanRow(speeds: monitor.snapshot.fanSpeeds,
                        cpu: monitor.snapshot.cpuTemperature.map(temperature))
        case .significantEnergy:
            PulseHeader(title: "Using Significant Energy")
            ForEach(energy.apps) { PulseEnergyAppRow(app: $0) }
        case .devices:
            PulseHeader(title: "Devices")
            ForEach(PeripheralBatterySupport.sorted(monitor.snapshot.peripheralBatteries)) { device in
                HStack(spacing: 8) {
                    Image(systemName: symbol(for: device.kind))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(device.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text("\(device.percent)%")
                        .monospacedDigit()
                        .foregroundStyle(device.percent <= 20 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
                .pulseRow()
            }
        }
    }

    private var batteryTemperature: String? {
        (monitor.snapshot.batteryTemperature ?? BatteryReadings.temperatureCelsius()).map(temperature)
    }

    private func watts(_ value: Double) -> String { String(format: "%.1f W", locale: .current, value) }

    private func temperature(_ celsius: Double) -> String {
        temperatureUnit == TemperatureUnit.fahrenheit.rawValue
            ? String(format: "%.1f°F", locale: .current, celsius * 9 / 5 + 32) : String(format: "%.1f°C", locale: .current, celsius)
    }

    private func symbol(for kind: PeripheralBatteryKind) -> String {
        switch kind {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .audio: return "headphones"
        case .device: return "battery.100percent"
        }
    }
}

/// Every block with its icon, a switch and a handle to drag it, as in Pulse's
/// Panel settings.
struct PulsePowerBlockList: View {
    @AppStorage(PulsePowerLayout.key) private var stored = PulsePowerLayout.standard.stored
    @State private var dragging: PulsePowerBlock?

    var body: some View {
        let layout = PulsePowerLayout(stored: stored)
        let blocks = layout.order.filter(\.isAvailable)
        VStack(spacing: 0) {
            ForEach(blocks) { block in
                row(block, shown: !layout.hidden.contains(block))
                    .contentShape(Rectangle())
                    .onDrag {
                        dragging = block
                        return NSItemProvider(object: block.rawValue as NSString)
                    }
                    .onDrop(of: [.text], delegate: PulseBlockDrop(target: block, dragging: $dragging) { moving in
                        update { $0.move(moving, to: block) }
                    })
                    .contextMenu {
                        Button("Move Up") { move(block, by: -1, in: blocks) }.disabled(blocks.first == block)
                        Button("Move Down") { move(block, by: 1, in: blocks) }.disabled(blocks.last == block)
                    }
                if block != blocks.last { Divider() }
            }
        }
        // The open panel samples only what its blocks show.
        .onChange(of: stored) { _, _ in NotificationCenter.default.post(name: .pulsePowerLayoutChanged, object: nil) }
    }

    private func row(_ block: PulsePowerBlock, shown: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: block.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(block.tint.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(block.title).font(.system(size: 13))
                Text(block.contents)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .opacity(shown ? 1 : 0.5)
            Spacer(minLength: 8)
            Toggle(block.title, isOn: Binding(get: { shown }, set: { on in
                update { if on { $0.hidden.remove(block) } else { $0.hidden.insert(block) } }
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .help("Drag to reorder")
        }
        .padding(.vertical, 7)
    }

    private func update(_ change: (inout PulsePowerLayout) -> Void) {
        var layout = PulsePowerLayout(stored: stored)
        change(&layout)
        withAnimation(.snappy(duration: 0.2)) { stored = layout.stored }
    }

    private func move(_ block: PulsePowerBlock, by step: Int, in blocks: [PulsePowerBlock]) {
        guard let index = blocks.firstIndex(of: block), blocks.indices.contains(index + step) else { return }
        update { $0.move(block, to: blocks[index + step]) }
    }
}

extension Notification.Name {
    static let pulsePowerLayoutChanged = Notification.Name("pulsePowerLayoutChanged")
}

/// Moves the dragged row as it enters another.
private struct PulseBlockDrop: DropDelegate {
    let target: PulsePowerBlock
    @Binding var dragging: PulsePowerBlock?
    let move: (PulsePowerBlock) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - Rows

extension View {
    /// The insets of a macOS menu item.
    func pulseRow(vertical: CGFloat = 4) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, vertical)
    }
}

/// A percentage with a slim bar under it.
private struct PulseMeter: View {
    let title: String
    let value: String
    let fraction: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
            PulseBar(fraction: fraction, tint: tint)
        }
        .pulseRow(vertical: 5)
        .accessibilityElement(children: .combine)
    }
}

private struct PulseBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        Gauge(value: min(max(fraction, 0), 1)) { EmptyView() }
            .gaugeStyle(.accessoryLinearCapacity)
            .labelsHidden()
            .tint(tint)
            .accessibilityHidden(true)
    }
}

/// A label with its value right-aligned in grey, as in macOS's status menus.
private struct PulseValueRow: View {
    let title: String
    let value: String?

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value ?? "—").monospacedDigit().foregroundStyle(.secondary)
        }
        .pulseRow()
    }
}

private struct PulseHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .pulseRow()
    }
}

private struct PulseSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.1))
            .frame(height: 1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
    }
}

/// The fastest fan on a bar from its minimum to its maximum, beside the CPU
/// temperature that drives it.
private struct PulseFanRow: View {
    let speeds: [Double]
    let cpu: String?

    var body: some View {
        let index = speeds.indices.max { speeds[$0] < speeds[$1] } ?? 0
        let rpm = speeds.indices.contains(index) ? speeds[index] : 0
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Fan")
                Spacer(minLength: 12)
                Text([rpm < 1 ? "Off" : "\(Self.text(rpm)) rpm", cpu.map { "CPU \($0)" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            if let range = PulseFanGraph.ranges.indices.contains(index) ? PulseFanGraph.ranges[index] : nil {
                let fraction = (rpm - range.lowerBound) / (range.upperBound - range.lowerBound)
                PulseBar(fraction: fraction, tint: fraction < 0.4 ? .green : fraction < 0.75 ? .orange : .red)
                HStack {
                    Text(Self.text(range.lowerBound))
                    Spacer()
                    Text(Self.text(range.upperBound))
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.tertiary)
            }
        }
        .pulseRow(vertical: 5)
    }

    private static func text(_ rpm: Double) -> String { Int(rpm.rounded()).formatted() }
}

private struct PulseEnergyAppRow: View {
    let app: PulseSignificantEnergyApp

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 18, height: 18)
            Text(app.name).lineLimit(1)
        }
        .pulseRow()
    }
}

// MARK: - Readings

/// "MacBook Pro", as System Settings names this Mac.
enum PulseMacName {
    static let current: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("product"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            if let data = IORegistryEntryCreateCFProperty(service, "product-name" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Data,
               let name = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters),
               !name.isEmpty {
                return name
            }
        }
        return "This Mac"
    }()
}

struct PulseSignificantEnergyApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
}

/// The apps macOS's own battery menu lists, read while they are on screen from
/// the private call it makes: the last 120 seconds, at most 5 apps, and an
/// energy impact above 500 per second.
final class PulseSignificantEnergyMonitor: ObservableObject {
    @Published private(set) var apps: [PulseSignificantEnergyApp] = []
    private var timer: Timer?

    deinit { timer?.invalidate() }

    func setActive(_ active: Bool) {
        guard active != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard active else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.read()
            DispatchQueue.main.async {
                guard let self, self.timer != nil, found.map(\.id) != self.apps.map(\.id) else { return }
                self.apps = found.map { id, name in
                    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    let fileName = url.map { FileManager.default.displayName(atPath: $0.path) }
                        .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
                    return PulseSignificantEnergyApp(
                        id: id, name: name ?? fileName ?? id,
                        icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                            ?? NSWorkspace.shared.icon(for: .applicationBundle))
                }
            }
        }
    }

    private static func read() -> [(id: String, name: String?)] {
        typealias TopCoalitions = @convention(c) (UInt64, UInt64, Double) -> Unmanaged<AnyObject>?
        guard let handle = dlopen("/usr/lib/libsystemstats.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "systemstats_get_top_coalitions") else { return [] }
        let topCoalitions = unsafeBitCast(symbol, to: TopCoalitions.self)
        guard let report = topCoalitions(120, 5, 120 * 500)?.takeUnretainedValue() as? [String: Any] else { return [] }
        let bundles = report["bundle_identifiers"] as? [String] ?? []
        let responsible = report["responsible_bundle_identifiers"] as? [String] ?? []
        let names = report["display_names"] as? [String] ?? []
        var apps: [(id: String, name: String?)] = []
        for (index, bundle) in bundles.enumerated() {
            // The app responsible for the work, e.g. a browser for its helpers.
            let owner = responsible.indices.contains(index) && !responsible[index].isEmpty ? responsible[index] : bundle
            guard !owner.isEmpty, !apps.contains(where: { $0.id == owner }) else { continue }
            apps.append((owner, names.indices.contains(index) && !names[index].isEmpty ? names[index] : nil))
        }
        return apps
    }
}
