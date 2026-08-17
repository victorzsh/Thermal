import SwiftUI

struct OverviewTab: View {
    @Environment(Store.self) private var store
    @State private var confirmReclaim = false
    @State private var confirmFreeCPU = false

    private var stats: SystemStats { store.snapshot.system }
    private var disk: DiskStats { store.snapshot.disk }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 20) {
                    Meter(
                        title: "CPU",
                        value: stats.cpuBusy,
                        caption: Format.percent(stats.cpuBusy),
                        history: store.cpuHistory,
                        help: Explain.cpuMeter
                    )
                    Meter(
                        title: "Memory",
                        value: stats.memoryFraction * 100,
                        caption:
                            "\(Format.bytes(stats.memUsed)) of \(Format.bytes(stats.memTotal))",
                        history: store.memHistory,
                        help: Explain.memoryMeter
                    )
                    Meter(
                        title: disk.label,
                        value: disk.fraction * 100,
                        caption: "\(Format.bytes(disk.used)) of \(Format.bytes(disk.total))",
                        history: store.diskHistory,
                        help: Explain.diskMeter
                    )
                }

                actions

                sectionTitle("System")
                cards

                if !store.bootedSimulators.isEmpty {
                    sectionTitle("Booted Simulators")
                    ForEach(store.bootedSimulators) { simulator in
                        SimulatorCard(simulator: simulator)
                    }
                }

                sectionTitle("Development Processes")
                    .help(Explain.devProcesses)
                let devProcesses = store.snapshot.processes
                    .filter { $0.kind == .dev }
                    .sorted { $0.cpuPercent > $1.cpuPercent }
                if devProcesses.isEmpty {
                    Text("No development processes recognized right now.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.primary.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .help(Explain.devProcesses)
                } else {
                    ForEach(devProcesses.prefix(8)) { process in
                        HStack {
                            Text(process.name).bold()
                            Text(process.displayCommand)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 12)
                            Text(process.cpuText)
                                .monospacedDigit()
                                .foregroundStyle(loadColor(forPercent: process.cpuPercent))
                            Text(process.memText)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 80, alignment: .trailing)
                        }
                        .font(.callout)
                    }
                }
            }
            .padding(20)
        }
    }

    /// The two actions, side by side and equally weighted.
    ///
    /// They used to be two loose rows stacked between the meters and the
    /// cards, each trailed by a sentence of grey text — the busiest part of a
    /// page whose subject is elsewhere. Paired in one panel they read as what
    /// they are: the two things this screen lets you *do*.
    private var actions: some View {
        HStack(alignment: .top, spacing: 0) {
            reclaimAction
            Divider().frame(height: 40).padding(.horizontal, 14)
            freeCPUAction(hogs: cpuHogs)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var reclaimAction: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                confirmReclaim = true
            } label: {
                Label("Free Up Memory", systemImage: "wand.and.sparkles")
            }
            .disabled(store.reclaiming || !store.canReclaimMemory)
            .help(Explain.freeUpMemory)

            HStack(spacing: 6) {
                if store.reclaiming {
                    ProgressView().controlSize(.small)
                    Text("Purging the cache…")
                } else if let note = store.lastReclaim {
                    Text(note)
                    Button("Dismiss") { store.clearReclaimNote() }
                        .buttonStyle(.link)
                } else {
                    Text("Drops the file cache. No app is closed or interrupted.")
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog(
            "Free up memory?",
            isPresented: $confirmReclaim,
            titleVisibility: .visible
        ) {
            Button("Free Up Memory") {
                Task { await store.freeUpMemory() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            // Being specific here is the point: the user is about to be asked
            // for their password, and they should know what for before the
            // dialog appears rather than after.
            Text(
                "Thermal will run /usr/sbin/purge, the system's own tool for returning cached "
                    + "and compressed pages to the free pool. Running apps keep running and "
                    + "nothing is quit.\n\nIt needs administrator rights, so macOS will ask for "
                    + "your password. Reads that were being served from the cache will hit the "
                    + "disk again for a while afterwards."
            )
        }
    }

    /// The apps "Free Up CPU" would close: ours to signal, busy enough to be
    /// worth closing, and never Thermal itself.
    private var cpuHogs: [AppUsage] {
        let apps = AppUsage.group(store.snapshot.processes)
        let ownPid = getpid()
        return AppUsage.top(apps, limit: 3, by: \.cpuPercent)
            .filter { $0.canQuit && $0.staysClosed && $0.cpuPercent >= Self.hogThreshold }
            .filter { !$0.killablePids.contains(ownPid) }
    }

    /// Below this an app is not what is slowing the machine down, and offering
    /// to close it would be noise dressed up as a fix.
    private static let hogThreshold: Double = 20

    private func freeCPUAction(hogs: [AppUsage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                confirmFreeCPU = true
            } label: {
                Label("Free Up CPU", systemImage: "bolt.slash")
            }
            .disabled(hogs.isEmpty || store.releasingCPU)
            .help(Explain.freeUpCPU)

            HStack(spacing: 6) {
                if store.releasingCPU {
                    ProgressView().controlSize(.small)
                    Text("Asking them to quit…")
                } else if let note = store.lastCPURelease {
                    Text(note)
                    Button("Dismiss") { store.clearCPUNote() }
                        .buttonStyle(.link)
                } else if hogs.isEmpty {
                    // A disabled button with no reason next to it reads as
                    // something being broken. This one is idle because there is
                    // genuinely nothing worth closing, which is good news.
                    Text("Nothing is heavy enough right now to be worth closing.")
                } else {
                    Text("Asks \(listed(hogs)) to quit — the only way CPU is ever freed.")
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog(
            hogs.count == 1 ? "Quit \(hogs[0].name)?" : "Quit \(hogs.count) apps?",
            isPresented: $confirmFreeCPU,
            titleVisibility: .visible
        ) {
            Button(hogs.count == 1 ? "Quit It" : "Quit Them", role: .destructive) {
                Task { await store.freeUpCPU(hogs) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            // Naming them, with their figures, is the point: the user is about
            // to close running apps, and a button that just says "free up CPU"
            // would be asking them to trust a number they cannot see.
            Text(
                hogs.map { "\($0.name) — \(Format.percent($0.cpuPercent)) of a core" }
                    .joined(separator: "\n")
                    + "\n\n\(Explain.freeUpCPU)"
            )
        }
    }

    private func listed(_ hogs: [AppUsage]) -> String {
        switch hogs.count {
        case 1: hogs[0].name
        case 2: "\(hogs[0].name) and \(hogs[1].name)"
        default: "\(hogs[0].name) and \(hogs.count - 1) others"
        }
    }

    /// Six figures of the same kind, laid out as a grid rather than as a row.
    ///
    /// A plain `HStack` gave them two problems at once: each card took the
    /// height its own text happened to need, so the bars along the bottom sat at
    /// six different heights, and narrowing the window squeezed all six until
    /// "796.22 GB" broke across two lines. The grid fixes both — the cards in a
    /// row share the tallest one's height, and once they cannot hold their
    /// minimum width the row wraps instead of compressing.
    private var cards: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 108), spacing: 12, alignment: .top)],
            alignment: .leading,
            spacing: 12
        ) {
            let thermals = store.snapshot.thermals
            InfoCard(
                title: "CPU Temp",
                value: thermals.available
                    ? Format.decimal(thermals.cpuC, places: 1) + " °C" : "—",
                detail: thermals.available
                    ? "\(thermals.zone.label.lowercased()) · peak "
                        + Format.decimal(thermals.cpuMaxC, places: 0) + "°"
                    : "no sensor",
                help: "\(Explain.temperature)\n\n\(Explain.temperatureScale)",
                // Against the same span the gauge on "This Mac" uses, so the
                // bar and that scale agree about what "nearly full" means.
                fraction: thermals.available
                    ? TemperatureCard.onScale(thermals.cpuC) / 100 : nil,
                tint: thermals.zone.color
            )
            InfoCard(
                title: "Load",
                value: Format.decimal(stats.loadAverage.0, places: 2),
                detail: stats.cpuCount > 0
                    ? "of \(stats.cpuCount) cores · 15 min "
                        + Format.decimal(stats.loadAverage.2, places: 2)
                    : "5 min \(Format.decimal(stats.loadAverage.1, places: 2))",
                help: Explain.load(cores: stats.cpuCount),
                fraction: stats.cpuCount > 0
                    ? stats.loadAverage.0 / Double(stats.cpuCount) : nil
            )
            InfoCard(
                title: "Compressed",
                value: Format.bytes(stats.memCompressed),
                detail: "cache \(Format.bytes(stats.memCached))",
                help: "\(Explain.compressed)\n\n\(Explain.cache)",
                fraction: stats.memTotal > 0
                    ? Double(stats.memCompressed) / Double(stats.memTotal) : nil
            )
            InfoCard(
                title: "Swap",
                value: Format.bytes(stats.swapUsed),
                detail: "of \(Format.bytes(stats.swapTotal))",
                help: Explain.swap,
                fraction: stats.swapTotal > 0
                    ? Double(stats.swapUsed) / Double(stats.swapTotal) : nil
            )
            InfoCard(
                title: "Disk Free",
                value: Format.bytes(disk.available),
                detail: "of \(Format.bytes(disk.total))",
                help: Explain.diskFree,
                // The bar tracks how full the disk is, not how free: the ramp
                // has to run the same direction as alarm does everywhere else.
                fraction: disk.fraction
            )
            InfoCard(
                title: "Listening Ports",
                value: "\(store.snapshot.ports.count)",
                // Counted in place: `filter { }.count` built and threw away an
                // array of every loopback port on each redraw.
                detail: "\(store.snapshot.ports.reduce(into: 0) { $0 += $1.loopback ? 1 : 0 })"
                    + " on localhost",
                help: Explain.listeningPorts
            )
        }
    }

    /// Quiet structural label. The page is a stack of unrelated groups, and
    /// without them it reads as one long undifferentiated column.
    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .tracking(0.6)
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InfoCard: View {
    let title: String
    let value: String
    let detail: String
    /// What the figure means, in plain language, on hover.
    var help: String = ""
    /// This figure's share of whatever it is a share of, 0-1, when it has a
    /// natural denominator.
    ///
    /// "Swap 1.14 GB" answers nothing on its own — a number is only alarming
    /// or reassuring against the thing it is measured out of, and knowing that
    /// denominator is exactly what a non-expert does not have. The bar carries
    /// it, in the same colour ramp every other load in the app uses.
    var fraction: Double?
    /// Overrides the shared load ramp for a figure that has its own bands —
    /// temperature, where "hot" starts at a point of its own rather than at the
    /// three-quarter mark of whatever it is a share of.
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            // The figure shrinks rather than wraps: "796.22 GB" broken across
            // two lines stops reading as one number, and a card whose height
            // depends on how many digits today's value has cannot line up with
            // the ones beside it.
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            // Holds the bar against the bottom of the card, so the bars across a
            // row read as one scale rather than as six loose marks.
            Spacer(minLength: 3)

            if let fraction {
                let clamped = min(max(fraction, 0), 1)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill((tint ?? loadColor(forPercent: clamped * 100)).opacity(0.75))
                            .frame(width: max(2, geometry.size.width * clamped))
                    }
                }
                .frame(height: 3)
            } else {
                // Keeps a card with no denominator the same height as its
                // neighbours instead of ending one line short.
                Color.clear.frame(height: 3)
            }
        }
        // Filling the row's height is what levels the cards: each one otherwise
        // takes the height its own wrapped text needs.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        // On the shape, not the stack: the tooltip should follow the whole
        // card, including the padding around the text.
        .contentShape(Rectangle())
        .help(help)
    }
}

private struct SimulatorCard: View {
    @Environment(Store.self) private var store
    let simulator: SimulatorRow

    var body: some View {
        HStack {
            Image(systemName: "iphone.gen3")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(simulator.name).bold()
                Text("\(simulator.runtime) · \(simulator.processCount) processes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(Format.percent(simulator.cpuPercent))
                .monospacedDigit()
                .foregroundStyle(loadColor(forPercent: simulator.cpuPercent))
            Text(Format.bytes(simulator.memBytes))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .trailing)
        }
        .font(.callout)
        .padding(10)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
