import SwiftUI

struct ProcessesTab: View {
    @Environment(Store.self) private var store
    @State private var search = ""
    @State private var scope: Scope = .dev
    @State private var sortOrder = [KeyPathComparator(\ProcessRow.cpuPercent, order: .reverse)]
    @State private var pendingKill: ProcessRow?

    enum Scope: String, CaseIterable, Identifiable {
        case dev = "Development"
        case simulator = "Simulators"
        case mine = "My Processes"
        case all = "All"

        var id: String { rawValue }

        var emptyTitle: String {
            switch self {
            case .dev: "No Development Processes"
            case .simulator: "No Simulator Processes"
            case .mine: "No Processes of Yours"
            case .all: "No Processes"
            }
        }

        var emptyMessage: String {
            switch self {
            case .dev:
                """
                Nothing Thermal recognises as a dev tool or server is running \
                right now — no node, postgres, vite, cargo or the like. Start \
                one, or switch to "All" to see everything on the Mac.
                """
            case .simulator:
                """
                No iOS simulator is booted. Devices booted by Xcode or simctl \
                show up here, along with the processes running inside them.
                """
            case .mine:
                "Nothing is running under your user account."
            case .all:
                "Nothing matches the current search."
            }
        }
    }

    /// One pass over the process list: scope and search are folded into a
    /// single `filter` so the intermediate array is never built, and the whole
    /// thing is computed once per redraw rather than once here and once more
    /// for the count in the filter bar.
    private var rows: [ProcessRow] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let ownUid = getuid()

        let matching = store.snapshot.processes
            .filter { process in
                let inScope: Bool =
                    switch scope {
                    case .dev: process.kind == .dev
                    case .simulator: process.kind == .simulator || process.kind == .simulatorHost
                    case .mine: process.uid == ownUid
                    case .all: true
                    }
                guard inScope else { return false }
                guard !query.isEmpty else { return true }
                return process.name.lowercased().contains(query)
                    || process.displayCommand.lowercased().contains(query)
                    || String(process.pid).contains(query)
            }
        return sorted(matching)
    }

    /// Sorts by the column the user picked, using a concrete comparator.
    ///
    /// The `sortOrder` binding still drives the table's clickable headers, but
    /// running it through `sorted(using:)` costs ~90x more than the equivalent
    /// closure — the comparators are existentials, so every one of the ~7000
    /// comparisons in a 700-row sort goes through dynamic dispatch. On the
    /// "All" scope that was milliseconds of main-thread work on every redraw,
    /// which is what made switching to this tab stutter.
    ///
    /// The orderings are the ones `KeyPathComparator` itself produces: `<` for
    /// the numeric columns, and localized-standard for the text ones, which is
    /// what its `String` overload uses (so "Item2" still sorts before
    /// "Item10", and case does not split the list in two).
    private func sorted(_ rows: [ProcessRow]) -> [ProcessRow] {
        guard let comparator = sortOrder.first else { return rows }
        let keyPath: AnyKeyPath = comparator.keyPath
        let ascending = comparator.order == .forward

        if keyPath == \ProcessRow.name {
            return byText(rows, ascending) { $0.name }
        }
        if keyPath == \ProcessRow.command {
            return byText(rows, ascending) { $0.command }
        }
        if keyPath == \ProcessRow.pid {
            return ascending ? rows.sorted { $0.pid < $1.pid } : rows.sorted { $0.pid > $1.pid }
        }
        if keyPath == \ProcessRow.cpuPercent {
            return ascending
                ? rows.sorted { $0.cpuPercent < $1.cpuPercent }
                : rows.sorted { $0.cpuPercent > $1.cpuPercent }
        }
        if keyPath == \ProcessRow.memBytes {
            return ascending
                ? rows.sorted { $0.memBytes < $1.memBytes }
                : rows.sorted { $0.memBytes > $1.memBytes }
        }
        if keyPath == \ProcessRow.threadCount {
            return ascending
                ? rows.sorted { $0.threadCount < $1.threadCount }
                : rows.sorted { $0.threadCount > $1.threadCount }
        }
        if keyPath == \ProcessRow.startSec {
            return ascending
                ? rows.sorted { $0.startSec < $1.startSec }
                : rows.sorted { $0.startSec > $1.startSec }
        }
        // A column we have no concrete comparator for still sorts correctly.
        return rows.sorted(using: sortOrder)
    }

    private func byText(
        _ rows: [ProcessRow], _ ascending: Bool, _ value: (ProcessRow) -> String
    ) -> [ProcessRow] {
        rows.sorted { first, second in
            let order = value(first).localizedStandardCompare(value(second))
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    var body: some View {
        let rows = rows
        return VStack(spacing: 0) {
            filterBar(matchCount: rows.count)

            if rows.isEmpty {
                // Told to fill what is left over: `ContentUnavailableView` sizes
                // itself to its text, which lets the VStack shrink to fit and be
                // centred as a whole — dragging the filter bar down to the
                // middle of the window with it.
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(rows)
            }
        }
        .confirmationDialog(
            "Terminate \(pendingKill?.name ?? "")?",
            isPresented: Binding(
                get: { pendingKill != nil },
                set: { if !$0 { pendingKill = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Terminate", role: .destructive) {
                if let process = pendingKill {
                    pendingKill = nil
                    Task { await store.terminate(process) }
                }
            }
            Button("Cancel", role: .cancel) { pendingKill = nil }
        } message: {
            if let process = pendingKill {
                Text("Sends SIGTERM to PID \(process.pid).\n\(process.displayCommand)")
            }
        }
    }

    private func table(_ rows: [ProcessRow]) -> some View {
        Table(rows, sortOrder: $sortOrder) {
            TableColumn("Process", value: \.name) { process in
                HStack(spacing: 5) {
                    if !process.killable {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help(Explain.lockIcon)
                    }
                    Text(process.name).lineLimit(1)
                }
                .help(Explain.process)
            }
            .width(min: 140, ideal: 200)

            TableColumn("PID", value: \.pid) { process in
                Text(String(process.pid))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help(Explain.pid)
            }
            .width(64)

            TableColumn("CPU", value: \.cpuPercent) { process in
                Text(process.cpuText)
                    .monospacedDigit()
                    .foregroundStyle(loadColor(forPercent: process.cpuPercent))
                    .help(process.restricted ? Explain.restricted : Explain.cpu)
            }
            .width(66)

            TableColumn("Memory", value: \.memBytes) { process in
                Text(process.memText)
                    .monospacedDigit()
                    .help(process.restricted ? Explain.restricted : Explain.memory)
            }
            .width(84)

            TableColumn("Threads", value: \.threadCount) { process in
                Text(process.threadsText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help(process.restricted ? Explain.restricted : Explain.threads)
            }
            .width(64)

            TableColumn("Running For", value: \.startSec) { process in
                Text(Format.uptime(since: process.startSec))
                    .foregroundStyle(.secondary)
                    .help(Explain.uptime)
            }
            .width(74)

            TableColumn("Command", value: \.command) { process in
                Text(process.displayCommand)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // The command itself is what the user is usually hunting
                    // for, so it stays in the tooltip; the explanation of the
                    // column follows it.
                    .help("\(process.displayCommand)\n\n\(Explain.command)")
            }
            .width(min: 160, ideal: 320)

            TableColumn("") { process in
                Button("Terminate") {
                    pendingKill = process
                }
                .disabled(!process.killable)
                .help(process.killable ? Explain.terminate : Explain.lockIcon)
            }
            .width(80)
        }
    }

    /// A blank striped table says nothing about why it is blank. Each scope
    /// gets its own explanation of what it was looking for.
    @ViewBuilder
    private var emptyState: some View {
        // The first frame is drawn before the first sweep lands, and telling
        // the user their Mac is running no processes at all in that window
        // would be both alarming and wrong.
        if store.snapshot.takenAt == .distantPast {
            ContentUnavailableView {
                Label("Sampling…", systemImage: "list.bullet.rectangle")
            } description: {
                Text("Reading the process list.")
            }
        } else {
            ContentUnavailableView {
                Label(scope.emptyTitle, systemImage: "list.bullet.rectangle")
            } description: {
                Text(search.isEmpty ? scope.emptyMessage : Explain.noSearchMatch)
            } actions: {
                if !search.isEmpty {
                    Button("Clear Search") { search = "" }
                }
                if scope != .all {
                    Button("Show All Processes") { scope = .all }
                }
            }
        }
    }

    private func filterBar(matchCount: Int) -> some View {
        HStack(spacing: 12) {
            TextField("Search by name, command, or PID", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
                .help(Explain.search)

            Picker("", selection: $scope) {
                ForEach(Scope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)
            .help(Explain.scopes)

            Spacer()
            Text("\(matchCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(Explain.matchCount)
        }
        .padding(10)
    }
}
