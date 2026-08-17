import SwiftUI

/// The temperature panel: what the chip is at, where that sits on a scale of
/// good to bad, and — when it is hot — what to do about it.
///
/// A bare "64.3 °C" is the least useful way to show this. Nobody carries the
/// scale for it the way they do for a percentage, and the honest answer to "is
/// that bad?" is a range, not a number. So the reading is drawn *on* the scale,
/// with the bands named, and the tips underneath are built from what is
/// actually running rather than from a list of generalities.
struct TemperatureCard: View {
    @Environment(Store.self) private var store
    let thermals: ThermalStats
    let history: [Double]
    let apps: [AppUsage]
    let onQuit: (AppUsage) -> Void

    @State private var confirmShutdown = false

    private var zone: TemperatureZone { thermals.zone }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 20) {
                reading
                if thermals.available {
                    // Gauge, then its history, then the figures: the two
                    // pictures of the same number belong together, and the
                    // numbers read as a footnote to them.
                    VStack(alignment: .leading, spacing: 10) {
                        ZoneScale(celsius: thermals.cpuC)
                            .contentShape(Rectangle())
                            .help(Explain.temperatureScale)
                        trend
                        details
                    }
                }
            }

            if thermals.available {
                advice
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .confirmationDialog(
            "Shut down every booted simulator?",
            isPresented: $confirmShutdown,
            titleVisibility: .visible
        ) {
            Button("Shut Down", role: .destructive) {
                Task { await store.shutdownAllSimulators() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Each device is a few hundred processes that keep running whether or not you are "
                    + "looking at them. Shutting them down does not delete anything — the next "
                    + "boot restores the device as it was."
            )
        }
    }

    // MARK: - Reading

    private var reading: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: thermals.available ? symbol : "thermometer.variable.and.figure")
                    .font(.caption)
                    // Grey rather than the "cool" blue when there is no reading:
                    // a zone colour on a machine with no sensors would be
                    // claiming a temperature of zero.
                    .foregroundStyle(thermals.available ? AnyShapeStyle(zone.color)
                        : AnyShapeStyle(.secondary))
                Text("CPU Temperature")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if thermals.available {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Format.decimal(thermals.cpuC, places: 1))
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("°C")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Text(zone.label.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(zone.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(zone.color.opacity(0.15))
                    .clipShape(Capsule())

                Text(zone.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("—")
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                Text(Explain.noSensors)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Wide enough for the longest band summary at a readable measure, and
        // held within a narrow range so the scale beside it neither jumps as
        // the wording changes nor gets squeezed out when the window is narrow.
        .frame(minWidth: 190, idealWidth: 250, maxWidth: 260, alignment: .leading)
        .contentShape(Rectangle())
        .help(Explain.temperature)
    }

    private var symbol: String {
        switch zone {
        case .cool: "thermometer.low"
        case .normal: "thermometer.medium"
        case .warm: "thermometer.high"
        case .hot: "thermometer.sun.fill"
        }
    }

    // MARK: - Details

    /// The recent readings, drawn on the same span as the bands above so the
    /// line and the marker rise and fall together.
    @ViewBuilder
    private var trend: some View {
        if history.count > 1 {
            // The sparkline shape plots 0-100, so the readings are mapped onto
            // the gauge's span first.
            let plotted = history.map(Self.onScale)
            Sparkline(values: plotted)
                .stroke(zone.color.opacity(0.8), lineWidth: 1.5)
                .background(
                    Sparkline(values: plotted, closed: true)
                        .fill(zone.color.opacity(0.15))
                )
                .frame(height: 28)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .help(Explain.temperatureHistory)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout(spacing: 16, lineSpacing: 8) {
                Detail(
                    label: "Hottest core",
                    value: Format.decimal(thermals.cpuMaxC, places: 1) + " °C"
                )
                .help(Explain.hottestCore)
                if let gpu = thermals.gpuText {
                    Detail(label: "GPU", value: gpu)
                        .help(
                            "The graphics side of the same chip, averaged over its own sensors. "
                                + "It runs its own temperature: a build heats the CPU, a video "
                                + "call or a 3D view heats this. An idle GPU parks its cores and "
                                + "stops reporting one at all, which is what \"Idle\" means here.")
                }
                ForEach(thermals.fans) { fan in
                    Detail(
                        label: thermals.fans.count == 1 ? "Fan" : "Fan \(fan.index + 1)",
                        value: Format.decimal(fan.rpm, places: 0) + " rpm"
                            + (fan.fraction.map { " · \(Format.decimal($0 * 100, places: 0))%" }
                                ?? "")
                    )
                }
                Detail(label: "macOS state", value: pressureLabel)
                    .help(Explain.macOSThermalState)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A temperature as a 0-100 position on the gauge's span.
    static func onScale(_ celsius: Double) -> Double {
        let scale = TemperatureZone.scale
        let span = scale.upperBound - scale.lowerBound
        return min(max((celsius - scale.lowerBound) / span, 0), 1) * 100
    }

    private var pressureLabel: String {
        switch store.thermalPressure {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }

    // MARK: - Advice

    @ViewBuilder
    private var advice: some View {
        let pressure = store.thermalPressure
        let worth = zone == .warm || zone == .hot || pressure == .serious || pressure == .critical

        Divider()

        if worth {
            let tips = ThermalAdvice.tips(
                snapshot: store.snapshot,
                apps: apps,
                pressure: pressure,
                ownPid: getpid()
            )
            VStack(alignment: .leading, spacing: 8) {
                Text("What you can do")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.6)
                ForEach(tips) { tip in
                    TipRow(tip: tip, onQuit: onQuit, onShutDownSimulators: { confirmShutdown = true })
                }
            }
        } else {
            // Saying so beats an empty space: the absence of advice is itself
            // the answer to the question the panel exists to ask.
            Label(
                zone == .cool
                    ? "Nothing to do — the chip is idling."
                    : "Nothing to do — this is a normal temperature for the work in progress.",
                systemImage: "checkmark.circle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Scale

/// The band gauge: every zone drawn to its true width, with the current
/// reading marked on it.
private struct ZoneScale: View {
    let celsius: Double

    private static let scale = TemperatureZone.scale
    private static var span: Double { scale.upperBound - scale.lowerBound }

    private func position(_ value: Double) -> Double {
        min(max((value - Self.scale.lowerBound) / Self.span, 0), 1)
    }

    private static let barHeight: CGFloat = 20

    var body: some View {
        // Six points of clearance under the bar: the marker is taller than it
        // on purpose, and without the gap it drew over the boundary numbers.
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    // No spacing between the bands: the marker is placed at an
                    // exact fraction of the full width, and any gap would put it
                    // a few points off the boundary it is meant to sit against.
                    HStack(spacing: 0) {
                        ForEach(TemperatureZone.allCases, id: \.rawValue) { zone in
                            let current = zone == TemperatureZone(celsius: celsius)
                            Rectangle()
                                .fill(zone.color.opacity(current ? 0.85 : 0.18))
                                .frame(width: width * (zone.upperBound - zone.lowerBound) / Self.span)
                                .overlay(
                                    Text(zone.label)
                                        .font(.system(size: 9, weight: .semibold))
                                        // Only the band the reading is in is
                                        // filled strongly enough to carry white
                                        // text; the rest keep their own colour,
                                        // which is legible in both appearances.
                                        .foregroundStyle(current ? AnyShapeStyle(.white)
                                            : AnyShapeStyle(zone.color))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                        .padding(.horizontal, 2)
                                )
                        }
                    }
                    // Pinned rather than left to the stack: the marker beside
                    // it is deliberately taller, and a ZStack sizes to its
                    // tallest child — which stretched the bands past the frame
                    // and over the numbers below.
                    .frame(height: Self.barHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                    // The marker: a needle overhanging the bar rather than a
                    // dot on it, so it reads against the band edges it sits
                    // between.
                    Marker(height: Self.barHeight + 6)
                        .offset(x: width * position(celsius) - 1.5)
                }
                .frame(height: Self.barHeight)
            }
            .frame(height: Self.barHeight)

            // The boundaries themselves, in the unit the reading is in — the
            // bands mean nothing without the numbers they divide.
            GeometryReader { geometry in
                let width = geometry.size.width
                ForEach([TemperatureZone.scale.lowerBound, 45, 70, 85, 105], id: \.self) { mark in
                    Text(Format.decimal(mark, places: 0) + "°")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .frame(width: 26)
                        // Centred on the boundary, then held inside the bar so
                        // the two end labels do not hang off it.
                        .offset(x: min(max(width * position(mark) - 13, 0), max(width - 26, 0)))
                }
            }
            // Tall enough for the digits plus their descender box: at 11 points
            // the row underneath was drawing over them.
            .frame(height: 13)
        }
        .animation(.easeOut(duration: 0.35), value: celsius)
    }

    private struct Marker: View {
        let height: CGFloat

        var body: some View {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.primary)
                .frame(width: 3, height: height)
                .overlay(
                    RoundedRectangle(cornerRadius: 1.5)
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
                )
                .shadow(radius: 1)
        }
    }
}

// MARK: - Tips

private struct TipRow: View {
    let tip: ThermalTip
    let onQuit: (AppUsage) -> Void
    let onShutDownSimulators: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: tip.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(tip.text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
    }

    @ViewBuilder
    private var action: some View {
        switch tip.action {
        case .quit(let app):
            Button("Quit") { onQuit(app) }
                .controlSize(.small)
                .help("Asks \(app.name) to quit, giving it the chance to save.")
        case .shutDownSimulators(let count):
            Button(count == 1 ? "Shut Down" : "Shut Down All", action: onShutDownSimulators)
                .controlSize(.small)
        case nil:
            EmptyView()
        }
    }
}
