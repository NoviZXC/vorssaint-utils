// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse 1.1 (https://github.com/NoviZXC/pulse). Personal build,
// not part of upstream Vorssaint.

import AppKit
import SwiftUI

/// Pulse 1.1's menu bar options for Vorssaint's battery block: the text beside
/// the icon (battery readings and the date), and how the icon looks.
struct PulseMenuBarSettingsCard: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @AppStorage(DefaultsKey.menuBarBattery) private var batteryInMenuBar = false
    @AppStorage(DefaultsKey.menuBarHideIconWithMetrics) private var hideIconWithMetrics = false
    @AppStorage(DefaultsKey.menuBarBatteryTemperature) private var batteryTemperatureInMenuBar = false
    @AppStorage(DefaultsKey.menuBarCombineTemperatures) private var combineTemperatures = true
    @AppStorage(PulseMenuBarKey.format) private var format = PulseMenuBarToken.defaultFormat
    @AppStorage(PulseMenuBarKey.batterySymbol) private var symbolPosition = PulseSymbolPosition.left
    @AppStorage(PulseMenuBarKey.percentInIcon) private var percentInIcon = false
    @AppStorage(PulseMenuBarKey.chargeVisibility) private var chargeVisibility = PulseChargeVisibility.always
    @AppStorage(PulseMenuBarKey.lowPowerIndicator) private var lowPowerIndicator = PulseLowPowerIndicator.yellow
    @AppStorage(PulseMenuBarKey.colouring) private var colouring = PulseBatteryColouring.macOS
    @AppStorage(PulseMenuBarKey.leafUsesColour) private var leafUsesColour = false
    @AppStorage(PulseMenuBarKey.leafColour) private var leafColour = PulseColour.defaultLeaf
    @AppStorage(PulseMenuBarKey.relativeToLimit) private var relativeToLimit = false
    @AppStorage(PulseMenuBarKey.dateIcon) private var dateIcon = true
    /// The side to restore when the icon is turned back on.
    @State private var lastIconSide = PulseSymbolPosition.left
    @State private var draggingToken: PulseMenuBarToken?

    var body: some View {
        SettingsCard(title: "Battery and menu bar icon") {
            SettingsRow(symbol: "battery.75percent", title: "Show the battery in the menu bar") {
                Toggle("Show the battery in the menu bar", isOn: $batteryInMenuBar).labelsHidden()
            }
            SettingsRow(symbol: nil, title: "Hide Vorssaint's icon",
                        caption: "Only the battery stays, and clicking it opens the panel. The icon comes back "
                            + "by itself when there's an update or the microphone is muted.") {
                Toggle("Hide Vorssaint's icon", isOn: $hideIconWithMetrics)
                    .labelsHidden()
            }
            Divider()
            if batteryTemperatureInMenuBar && combineTemperatures {
                note("Battery temperature is on with combined temperatures, so the menu bar shows "
                    + "\"BAT\" text instead of this. Turn one of them off, or add Temperature here.")
            }
            HStack(spacing: 10) {
                Text("Preview")
                preview
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                Spacer()
                Button("Use Default") { format = PulseMenuBarToken.defaultFormat }
                    .disabled(format == PulseMenuBarToken.defaultFormat)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Shown in the menu bar").font(.subheadline.weight(.semibold))
                if shownTokens.isEmpty {
                    Text("Nothing: only the battery icon")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    FlowLayoutLite(spacing: 4) {
                        ForEach(shownTokens) { token in
                            Button(token.title) { setShown(shownTokens.filter { $0 != token }) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .help("Click to remove from the menu bar, drag to change the order")
                                .onDrag {
                                    draggingToken = token
                                    return NSItemProvider(object: token.rawValue as NSString)
                                }
                                .onDrop(of: [.text], delegate: PulseTokenDrop(target: token, dragging: $draggingToken) {
                                    moveToken($0, to: $1)
                                })
                                .contextMenu {
                                    Button("Move Left") { moveToken(token, by: -1) }
                                        .disabled(shownTokens.first == token)
                                    Button("Move Right") { moveToken(token, by: 1) }
                                        .disabled(shownTokens.last == token)
                                    Divider()
                                    Button("Remove") { setShown(shownTokens.filter { $0 != token }) }
                                }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Available").font(.subheadline.weight(.semibold))
                if availableTokens.isEmpty {
                    Text("Everything is shown")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    FlowLayoutLite(spacing: 4) {
                        ForEach(availableTokens) { token in
                            Button(token.title) { setShown(shownTokens + [token]) }
                                .controlSize(.small)
                                .help("Add to the menu bar")
                        }
                    }
                }
            }
            if shownTokens.contains(where: \.isDate) {
                optionToggle("Show a calendar icon", isOn: $dateIcon)
                    .help("With Day shown, the day goes inside the calendar; otherwise a small calendar goes before the date.")
            }
            note("Click an item to add it to the menu bar or remove it. Drag a shown item to change "
                + "the order, or Control-click it to move it left or right.")

            Divider()

            optionToggle("Show battery icon", isOn: showIcon)
                .disabled(shownTokens.isEmpty)
            option("Show charge %") {
                Picker("Show charge %", selection: $chargeVisibility) {
                    Text("Always").tag(PulseChargeVisibility.always)
                    Text("Only when plugged in").tag(PulseChargeVisibility.pluggedIn)
                    Text("Only on battery").tag(PulseChargeVisibility.onBattery)
                }
                .labelsHidden()
                .fixedSize()
            }
            .help("Applies to Charge % in the menu bar text and to the percentage inside the icon.")
            if showsIcon {
                if SystemBatteryIcon.isAvailable {
                    optionToggle("Show percentage inside the icon", isOn: $percentInIcon)
                        .help("Writes the charge inside the icon, as macOS does. "
                            + "Remove Charge % from the menu bar text to show it only there.")
                }
                if !shownTokens.isEmpty {
                    option("Position") {
                        Picker("Position", selection: iconSide) {
                            Text("Left of the text").tag(PulseSymbolPosition.left)
                            Text("Right of the text").tag(PulseSymbolPosition.right)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                if SystemBatteryIcon.isAvailable {
                    option("Colour") {
                        Picker("Colour", selection: $colouring) {
                            Text("Match macOS").tag(PulseBatteryColouring.macOS)
                            Text("By charge level").tag(PulseBatteryColouring.chargeLevel)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .help("Match macOS turns the battery red when nearly empty. By charge level also "
                        + "turns it yellow at \(Int(PulseMenuBar.lowLevel * 100))% or less, on battery.")
                }
            }
            option("Low Power Mode") {
                Picker("Low Power Mode", selection: $lowPowerIndicator) {
                    Text("Yellow battery (like macOS)").tag(PulseLowPowerIndicator.yellow)
                    Text("Leaf beside the battery").tag(PulseLowPowerIndicator.leaf)
                    Text("Leaf on the battery").tag(PulseLowPowerIndicator.leafOnBattery)
                    Text("Nothing").tag(PulseLowPowerIndicator.none)
                }
                .labelsHidden()
                .fixedSize()
            }
            .help("How the menu bar shows that Low Power Mode is on.")
            if lowPowerIndicator == .leaf || lowPowerIndicator == .leafOnBattery {
                option("Colour the leaf") {
                    ColorPicker("Leaf colour", selection: leafColourBinding, supportsOpacity: false)
                        .labelsHidden()
                        .disabled(!leafUsesColour)
                    Toggle("Colour the leaf", isOn: $leafUsesColour).labelsHidden()
                }
                .help("Off, the leaf matches the menu bar's text.")
            }
            note("While Keep Awake runs, the battery takes the colour chosen for Keep Awake's icon "
                + "(Keep Awake settings), and Vorssaint's own icon stays hidden. With no colour chosen, "
                + "Vorssaint's icon shows the session instead.")
            optionToggle("Show charge relative to the charge limit", isOn: $relativeToLimit)
                .help("With an 80% limit, a battery charged to the limit shows 100% and one at 40% shows 50%.")
            if shownTokens.isEmpty {
                note("The icon always shows while there's no menu bar text.")
            }
            if relativeToLimit {
                note(ChargeLimit.current.limitPercent.map {
                    "Charge limit: \($0)%. Applies to the menu bar text and icon; the panel shows the battery's real charge."
                } ?? "No charge limit is set, so the real charge is shown.")
            }
        }
        .toggleStyle(.switch)
        .onAppear {
            if symbolPosition != .none { lastIconSide = symbolPosition }
        }
    }

    @ViewBuilder
    private var preview: some View {
        let _ = monitor.snapshot
        let power = monitor.snapshot.power
        if let percent = power?.chargePercent,
           let image = PulseMenuBar.image(percent: percent, isCharging: power?.isCharging ?? false,
                                          externalConnected: power?.externalConnected ?? false, height: 22,
                                          preferences: preferences) {
            Image(nsImage: image)
        } else {
            Text("No battery reading yet").font(.callout).foregroundStyle(.secondary)
        }
    }

    /// Read from the bindings so the preview redraws as soon as anything changes.
    private var preferences: PulseMenuBarPreferences {
        PulseMenuBarPreferences(format: format, symbolPosition: symbolPosition, percentInIcon: percentInIcon,
                                chargeVisibility: chargeVisibility, lowPowerIndicator: lowPowerIndicator,
                                colouring: colouring, leafUsesColour: leafUsesColour, leafColour: leafColour,
                                relativeToLimit: relativeToLimit, dateIcon: dateIcon)
    }

    /// The name on the left and its control on the right, as in the other cards.
    private func option<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 12)
            control()
        }
    }

    private func optionToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        option(title) { Toggle(title, isOn: isOn).labelsHidden() }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var shownTokens: [PulseMenuBarToken] { PulseMenuBarToken.tokens(in: format) }

    private var availableTokens: [PulseMenuBarToken] {
        PulseMenuBarToken.allCases.filter { !shownTokens.contains($0) }
    }

    /// With no text the menu bar shows the icon whatever the setting says.
    private var showsIcon: Bool { symbolPosition != .none || shownTokens.isEmpty }

    private var showIcon: Binding<Bool> {
        Binding(get: { showsIcon }, set: { on in
            if on {
                symbolPosition = lastIconSide
            } else {
                if symbolPosition != .none { lastIconSide = symbolPosition }
                symbolPosition = .none
            }
        })
    }

    private var iconSide: Binding<PulseSymbolPosition> {
        Binding(get: { symbolPosition == .none ? lastIconSide : symbolPosition },
                set: { symbolPosition = $0; lastIconSide = $0 })
    }

    private var leafColourBinding: Binding<Color> {
        Binding(get: { Color(nsColor: PulseColour.nsColor(leafColour) ?? PulseColour.nsColor(PulseColour.defaultLeaf)!) },
                set: { if let hex = PulseColour.hex(NSColor($0)) { leafColour = hex } })
    }

    private func setShown(_ tokens: [PulseMenuBarToken]) {
        withAnimation(.easeInOut(duration: 0.15)) { format = PulseMenuBarToken.format(tokens) }
    }

    /// Puts `token` where `target` is, as while dragging.
    private func moveToken(_ token: PulseMenuBarToken, to target: PulseMenuBarToken) {
        var tokens = shownTokens
        guard let from = tokens.firstIndex(of: token), let to = tokens.firstIndex(of: target) else { return }
        tokens.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        format = PulseMenuBarToken.format(tokens)
    }

    private func moveToken(_ token: PulseMenuBarToken, by offset: Int) {
        let tokens = shownTokens
        guard let index = tokens.firstIndex(of: token), tokens.indices.contains(index + offset) else { return }
        moveToken(token, to: tokens[index + offset])
    }
}

/// Reorders the shown items while one is dragged over another.
private struct PulseTokenDrop: DropDelegate {
    let target: PulseMenuBarToken
    @Binding var dragging: PulseMenuBarToken?
    let move: (PulseMenuBarToken, PulseMenuBarToken) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        withAnimation(.easeInOut(duration: 0.15)) { move(dragging, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
