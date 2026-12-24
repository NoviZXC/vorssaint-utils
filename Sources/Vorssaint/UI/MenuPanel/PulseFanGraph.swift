// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Personal build: the System card's fan speed against the processor's temperature.
enum PulseFanGraph {
    static let key = "pulse.systemFanGraph"

    static func isShown(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static var isAvailable: Bool {
        AppFeature.fanControl.isAvailable && AppFeature.monitorCPU.isAvailable && SystemMonitor.fanTelemetryAvailable
    }

    static var title: String { FeatureStrings.fanControl(L10n.shared.language).menuBarTitle }

    /// The top of the temperature's scale, a little above where Apple's chips throttle.
    static let maximumTemperature = 110.0

    /// Each fan's limits. They don't change, so they are read once.
    static let ranges: [ClosedRange<Double>?] = {
        guard let client = SMCClient() else { return [] }
        return (0..<SystemMonitor.fanTelemetryCount).map { index in
            guard let low = client.key(named: "F\(index)Mn").flatMap(client.readValue),
                  let high = client.key(named: "F\(index)Mx").flatMap(client.readValue),
                  low >= 0, high > low else { return nil }
            return low...high
        }
    }()

    static let maximumSpeed: Double? = ranges.compactMap { $0?.upperBound }.max()
}

/// Two measures with different units, so each line is drawn as a share of its own
/// fixed limit: whether they rise together means something, where they cross doesn't.
struct PulseFanGraphView<Trailing: View>: View {
    let snapshot: SystemSnapshot
    let unit: TemperatureUnit
    @ViewBuilder let trailing: () -> Trailing
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let speeds = snapshot.fanGraphSpeeds
        let temperatures = snapshot.fanGraphTemperatures
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(PulseFanGraph.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                reading("\(l10n.s.cpuLabel) \(snapshot.cpuTemperature.map { MetricFormat.temperature($0, unit: unit) } ?? "-")",
                        color: temperatureColor)
                reading(snapshot.fanSpeeds.max().map(rpm) ?? "-", color: fanColor)
                trailing()
            }
            if speeds.count >= 2, temperatures.count >= 2 {
                let maximumSpeed = PulseFanGraph.maximumSpeed ?? max(speeds.max() ?? 1, 1)
                ZStack {
                    Sparkline(values: speeds, color: fanColor, maxValue: maximumSpeed, showsZeroBaseline: true)
                    Sparkline(values: temperatures, color: temperatureColor,
                              maxValue: PulseFanGraph.maximumTemperature, fillOpacity: 0)
                }
                .frame(height: 40)
                .graphCeilingLabel(MetricFormat.temperature(PulseFanGraph.maximumTemperature, unit: unit)
                                   + " · " + rpm(maximumSpeed))
            }
        }
    }

    private var temperatureColor: Color { PanelMetricColor.orange(for: colorScheme) }
    private var fanColor: Color { PanelMetricColor.cyan(for: colorScheme) }

    private func rpm(_ speed: Double) -> String {
        String(format: FeatureStrings.fanControl(l10n.language).rpmFormat, Int(speed.rounded()))
    }

    private func reading(_ text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
        }
        .fixedSize()
    }
}
