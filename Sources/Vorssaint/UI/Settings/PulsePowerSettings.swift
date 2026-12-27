// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 NoviZXC
// Adapted from Pulse (https://github.com/NoviZXC/pulse). Personal build,
// not part of upstream Vorssaint.

import SwiftUI

/// The Power tab's blocks beside a live preview, as in Pulse's Panel settings.
struct PulsePowerSettingsCard: View {
    @AppStorage(PulsePowerLayout.key) private var stored = PulsePowerLayout.standard.stored
    @AppStorage(PulseDoubleBarStyle.key) private var doubleBarStyle = PulseDoubleBarStyle.split
    @AppStorage(PulsePanelCircles.key) private var storedCircles = PulsePanelCircles.standard.stored
    @AppStorage(PulsePhoneBattery.enabledKey) private var showPhone = true
    @AppStorage(DefaultsKey.monitorShowPower) private var showPower = true
    @State private var windowVisible = false
    @State private var monitoring = false

    var body: some View {
        if AppFeature.monitorPower.isAvailable {
            SettingsCard(title: "Power tab") {
                if !showPower {
                    Text("Turn on Power above to show this tab in the panel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        blocks.frame(minWidth: 330, idealWidth: 330, maxWidth: .infinity)
                        preview
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        blocks
                        preview
                    }
                }
            }
            // Closing Settings keeps its views, so the window decides too.
            .background(WindowVisibilityReader { windowVisible = $0 })
            .onAppear { monitor(windowVisible) }
            .onChange(of: windowVisible) { _, visible in monitor(visible) }
            .onDisappear { monitor(false) }
        }
    }

    /// The preview reads live metrics, which sample only while something shows them.
    private func monitor(_ wanted: Bool) {
        guard wanted != monitoring else { return }
        monitoring = wanted
        if wanted { SystemMonitor.shared.panelDidAppear() } else { SystemMonitor.shared.panelDidDisappear() }
    }

    private var blocks: some View {
        VStack(alignment: .leading, spacing: 10) {
            PulsePowerBlockList()
            Text("Drag a row to change the order, or Control-click it to move it up or down. "
                + "A block with nothing to show stays hidden, such as Devices with none connected.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Restore Default") { stored = PulsePowerLayout.standard.stored }
                .disabled(PulsePowerLayout(stored: stored) == .standard)
            choices
            Divider()
            Toggle("Show iPhone battery at the bottom of the panel", isOn: $showPhone)
                .onChange(of: showPhone) { _, on in if on { PulsePhoneBattery.shared.start() } }
            Text("For an iPhone that trusts this Mac, by cable or over Wi-Fi. For Wi-Fi, turn on "
                + "\u{201C}Show this iPhone when on Wi-Fi\u{201D} for it in Finder, and allow Vorssaint in "
                + "System Settings → Privacy & Security → Local Network.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Choices for a block show once it does.
    @ViewBuilder
    private var choices: some View {
        let layout = PulsePowerLayout(stored: stored)
        if layout.shows(.doubleBar) {
            Picker("Double bar", selection: $doubleBarStyle) {
                Text("Two halves").tag(PulseDoubleBarStyle.split)
                Text("One scale").tag(PulseDoubleBarStyle.single)
            }
        }
        if layout.shows(.circles) {
            let circles = PulsePanelCircles(stored: storedCircles)
            ForEach(circles.readings.indices, id: \.self) { index in
                Picker("Circle \(index + 1)", selection: Binding(
                    get: { circles.readings[index] },
                    set: { reading in
                        var changed = circles
                        changed.set(reading, at: index)
                        storedCircles = changed.stored
                        NotificationCenter.default.post(name: .pulsePowerLayoutChanged, object: nil)
                    }
                )) {
                    ForEach(PulseCircleReading.allCases) { Text($0.title).tag($0) }
                }
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preview").font(.subheadline.weight(.semibold))
            // The real tab, with this Mac's data; looking only.
            PulsePowerContent()
                .allowsHitTesting(false)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
        }
        .frame(width: 280)
    }
}
