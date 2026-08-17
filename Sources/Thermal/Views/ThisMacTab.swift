import SwiftUI

/// How long the machine has been up, how the battery is holding out, and what
/// is using it most — right now and cumulatively.
struct ThisMacTab: View {
    @Environment(Store.self) private var store
    @State private var pendingQuit: AppUsage?

    var body: some View {
        let apps = AppUsage.group(store.snapshot.processes)
        let ownPid = getpid()
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // First on the page: it is the one figure here that can call
                // for something to be done right now, and the advice it carries
                // is built out of the same processes the boards below rank.
                TemperatureCard(
                    thermals: store.snapshot.thermals,
                    history: store.tempHistory,
                    apps: apps,
                    onQuit: { pendingQuit = $0 }
                )

                HStack(alignment: .top, spacing: 12) {
                    UptimeCard(system: store.snapshot.system)
                    BatteryCard(battery: store.snapshot.battery)
                }

                // A grid, not a row: at three columns these boards were down to
                // a hundred points each on a narrow window, which turned
                // "OpenCode" into "O…ode" and wrapped every figure. Below the
                // minimum they reflow to two columns, then one.
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230), spacing: 12, alignment: .top)],
                    spacing: 12
                ) {
                    Leaderboard(
                        title: "Using CPU Now",
                        subtitle: "share of one core",
                        symbol: "bolt.fill",
                        tint: .orange,
                        help: Explain.topCPU,
                        entries: AppUsage.top(apps, limit: 6, by: \.cpuPercent).map {
                            Leaderboard.Entry(
                                app: $0,
                                value: $0.cpuPercent,
                                text: Format.percent($0.cpuPercent)
                            )
                        },
                        onQuit: { pendingQuit = $0 },
                        ownPid: ownPid
                    )
                    Leaderboard(
                        title: "Using Memory Now",
                        subtitle: "physical footprint",
                        symbol: "memorychip.fill",
                        tint: .blue,
                        help: Explain.topMemory,
                        entries: AppUsage.top(apps, limit: 6, by: { Double($0.memBytes) }).map {
                            Leaderboard.Entry(
                                app: $0,
                                value: Double($0.memBytes),
                                text: Format.bytes($0.memBytes)
                            )
                        },
                        onQuit: { pendingQuit = $0 },
                        ownPid: ownPid
                    )
                    Leaderboard(
                        title: "Most CPU Time Used",
                        subtitle: "total, since each app started",
                        symbol: "clock.fill",
                        tint: .purple,
                        help: Explain.topCPUTime,
                        entries: AppUsage.top(apps, limit: 6, by: \.cpuTotalSeconds).map {
                            Leaderboard.Entry(
                                app: $0,
                                value: $0.cpuTotalSeconds,
                                text: Format.duration(seconds: $0.cpuTotalSeconds)
                            )
                        },
                        onQuit: { pendingQuit = $0 },
                        ownPid: ownPid
                    )
                }

                // Said plainly rather than left for the reader to discover: the
                // kernel only keeps this counter for processes that still
                // exist, so anything that has already quit is not in there.
                Label(Explain.cpuTimeCaveat, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, -6)
            }
            .padding(20)
        }
        .confirmationDialog(
            "Quit \(pendingQuit?.name ?? "")?",
            isPresented: Binding(
                get: { pendingQuit != nil },
                set: { if !$0 { pendingQuit = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Quit", role: .destructive) {
                if let app = pendingQuit {
                    pendingQuit = nil
                    Task { await store.quit(app) }
                }
            }
            Button("Cancel", role: .cancel) { pendingQuit = nil }
        } message: {
            if let app = pendingQuit {
                Text(
                    "Sends SIGTERM to "
                        + (app.killablePids.count == 1
                            ? "its process" : "its \(app.killablePids.count) processes")
                        + ", asking it to close and save. Nothing is force quit."
                )
            }
        }
    }
}

// MARK: - Leaderboard

private struct Leaderboard: View {
    struct Entry: Identifiable {
        var id: String { app.id }
        let app: AppUsage
        /// Used for the bar's length, so all three boards share one shape.
        let value: Double
        let text: String
    }

    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let help: String
    let entries: [Entry]
    let onQuit: (AppUsage) -> Void
    /// Thermal's own pid, so the app never offers to close itself.
    let ownPid: Int32

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .help(help)

            if entries.isEmpty {
                Text("Nothing to rank yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Bars are relative to the leader, not to the machine: the
                // question a ranking answers is "how much more than the next
                // one", and against a whole-machine scale the tail is a row of
                // invisible slivers.
                let peak = entries.first.map { max($0.value, .leastNonzeroMagnitude) } ?? 1
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    Row(
                        index: index, entry: entry, fraction: entry.value / peak, tint: tint,
                        isSelf: entry.app.killablePids.contains(ownPid),
                        quit: { onQuit(entry.app) }
                    )
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        // Filling the row's height keeps the three boards level with each
        // other: they hold different numbers of explained rows, so left to
        // their own sizes they end at three different heights.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private struct Row: View {
        let index: Int
        let entry: Entry
        let fraction: Double
        let tint: Color
        let isSelf: Bool
        let quit: () -> Void

        @State private var hovering = false

        private var quittable: Bool { entry.app.canQuit && !isSelf }

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(index + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 12, alignment: .trailing)
                    Text(entry.app.name)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(entry.text)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)

                    // Always drawn, never hidden behind a hover or a
                    // right-click: an action nobody can see is an action
                    // nobody has. It sits in a fixed slot so the figures above
                    // it stay in one column whether or not a row can be quit.
                    quitButton
                        .frame(width: 16)
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(tint.opacity(0.55))
                            .frame(width: max(2, geometry.size.width * fraction))
                    }
                }
                .frame(height: 4)
                .padding(.leading, 18)
                .padding(.trailing, 22)

                // The whole point of the caption: `cloudd` at the top of the
                // list means nothing to most people, and searching the name
                // leads straight to pages calling it malware.
                if let explanation = entry.app.explanation {
                    Text(explanation)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        // Three lines rather than two: at the width three
                        // boards leave, most of these need a third line, and a
                        // sentence cut off mid-word explains nothing.
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 18)
                        .padding(.trailing, 22)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .help(tooltip)
            .contextMenu {
                Button("Quit \(entry.app.name)", role: .destructive, action: quit)
                    .disabled(!quittable)
                if !quittable {
                    Text(
                        isSelf
                            ? "This is Thermal."
                            : "Belongs to another user or to macOS — Thermal cannot signal it.")
                }
            }
        }

        @ViewBuilder
        private var quitButton: some View {
            if quittable {
                Button(action: quit) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        // Present but quiet until pointed at, so 18 of them do
                        // not turn three ranked lists into a wall of buttons.
                        .foregroundStyle(hovering ? Color.red : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.plain)
                .help("Quit \(entry.app.name)")
            } else {
                Color.clear.frame(width: 16, height: 1)
            }
        }

        private var tooltip: String {
            var parts: [String] = []
            if let explanation = entry.app.explanation { parts.append(explanation) }
            parts.append(
                entry.app.processCount == 1 ? "1 process" : "\(entry.app.processCount) processes")
            if !entry.app.samplePath.isEmpty { parts.append(entry.app.samplePath) }
            parts.append(
                entry.app.canQuit
                    ? "Right-click to quit it." : "Owned by macOS — Thermal cannot signal it.")
            return parts.joined(separator: "\n\n")
        }
    }
}

// MARK: - Cards

private struct UptimeCard: View {
    let system: SystemStats

    var body: some View {
        StatCard(
            title: "Uptime",
            symbol: "power",
            tint: .green,
            value: Format.uptimeSpan(seconds: system.uptimeSeconds),
            help: Explain.uptimeCard
        ) {
            if let boot = system.bootDate {
                Text("Booted \(boot.formatted(date: .abbreviated, time: .shortened))")
            } else {
                Text("Boot time unavailable")
            }
        }
    }
}

private struct BatteryCard: View {
    let battery: BatteryStats

    var body: some View {
        StatCard(
            title: "Battery",
            symbol: symbol,
            tint: tint,
            value: battery.present ? Format.decimal(battery.chargePercent, places: 0) + "%" : "—",
            help: Explain.batteryCard
        ) {
            if battery.present {
                FlowLayout(spacing: 16, lineSpacing: 8) {
                    Detail(label: "Cycles", value: "\(battery.cycleCount)")
                    Detail(
                        label: "Health",
                        value: battery.healthPercent > 0
                            ? Format.decimal(battery.healthPercent, places: 0) + "%" : "—"
                    )
                    Detail(label: "State", value: battery.stateLabel)
                    if let minutes = battery.minutesRemaining, !battery.fullyCharged {
                        Detail(
                            label: battery.charging ? "To full" : "Remaining",
                            value: Format.minutes(minutes)
                        )
                    }
                    if battery.temperatureC > 0 {
                        Detail(
                            label: "Temp",
                            value: Format.decimal(battery.temperatureC, places: 1) + " °C"
                        )
                    }
                    if battery.designCapacityMah > 0 {
                        Detail(
                            label: "Capacity",
                            value:
                                "\(battery.fullChargeCapacityMah) / \(battery.designCapacityMah) mAh"
                        )
                    }
                    if battery.serviceRecommended {
                        Label("Service recommended", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            } else {
                Text("This Mac has no battery.")
            }
        }
    }

    private var symbol: String {
        guard battery.present else { return "powerplug" }
        if battery.charging { return "battery.100percent.bolt" }
        switch battery.chargePercent {
        case ..<15: return "battery.0percent"
        case ..<60: return "battery.50percent"
        default: return "battery.100percent"
        }
    }

    private var tint: Color {
        guard battery.present else { return .secondary }
        if battery.charging || battery.externalConnected { return .green }
        return battery.chargePercent < 20 ? .red : .primary
    }
}

/// A small labelled figure. Shared by the cards on this tab, which all carry a
/// handful of these under a headline number.
struct Detail: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.medium))
                .monospacedDigit()
        }
        // Without this the layout is free to squeeze a column until "Remaining"
        // hyphenates. Each one keeps the width it asked for; the wrapping
        // happens between them.
        .fixedSize()
    }
}

private struct StatCard<Footer: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let value: String
    let help: String
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()

            // Pushes the footer to the bottom edge. The two cards carry
            // different amounts of detail, so without this their footers sit at
            // different heights and the pair reads as misaligned.
            Spacer(minLength: 4)

            footer
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .help(help)
    }
}
