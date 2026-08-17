import SwiftUI

struct PortsTab: View {
    @Environment(Store.self) private var store
    @State private var search = ""
    @State private var localhostOnly = false
    @State private var tcpOnly = true
    @State private var pendingKill: ProcessRow?

    private var rows: [PortEntry] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return store.snapshot.ports.compactMap { port -> PortEntry? in
            if tcpOnly && port.proto != .tcp { return nil }
            if localhostOnly && !port.loopback { return nil }

            let owner = store.snapshot.process(at: port.processIndex)
            if !query.isEmpty {
                // Tested field by field rather than joined into one haystack:
                // the join allocated three strings and lowercased the result
                // for every port on every redraw.
                let matches =
                    String(port.port).contains(query)
                    || owner?.name.lowercased().contains(query) == true
                    || owner?.displayCommand.lowercased().contains(query) == true
                if !matches { return nil }
            }
            return PortEntry(port: port, owner: owner)
        }
    }

    var body: some View {
        let rows = rows
        return VStack(spacing: 0) {
            filterBar

            if rows.isEmpty {
                // Same as on the Processes tab: without a filling frame the
                // whole VStack, filter bar included, gets centred vertically.
                ContentUnavailableView(
                    "No Open Ports",
                    systemImage: "network.slash",
                    description: Text(
                        "No program is listening on a port that matches the current filters. "
                            + "Uncheck \"TCP Only\" to include UDP, or clear the search."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows) {
                    TableColumn("Port") { entry in
                        Text(String(entry.port.port))
                            .monospacedDigit()
                            .bold()
                    }
                    .width(60)

                    TableColumn("Proto") { entry in
                        Text(entry.port.proto.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .width(48)

                    TableColumn("Scope") { entry in
                        Label(
                            entry.port.scopeLabel,
                            systemImage: entry.port.loopback ? "lock" : "globe"
                        )
                        .font(.callout)
                        .foregroundStyle(entry.port.loopback ? .secondary : .primary)
                    }
                    .width(130)

                    TableColumn("Process") { entry in
                        Text(entry.owner?.name ?? "—")
                    }
                    .width(min: 120, ideal: 160)

                    TableColumn("PID") { entry in
                        Text(String(entry.port.pid))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(60)

                    TableColumn("CPU") { entry in
                        Text(entry.owner?.cpuText ?? "—")
                            .monospacedDigit()
                            .foregroundStyle(
                                loadColor(forPercent: entry.owner?.cpuPercent ?? 0))
                    }
                    .width(64)

                    TableColumn("Memory") { entry in
                        Text(entry.owner?.memText ?? "—")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(80)

                    TableColumn("Command") { entry in
                        Text(entry.owner?.displayCommand ?? "")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(entry.owner?.displayCommand ?? "")
                    }
                    .width(min: 140, ideal: 260)

                    TableColumn("") { entry in
                        Button("Free") {
                            pendingKill = entry.owner
                        }
                        .disabled(entry.owner?.killable != true)
                        .help("Terminates the process holding the port")
                    }
                    .width(74)
                }
            }
        }
        .confirmationDialog(
            "Free the port by terminating \(pendingKill?.name ?? "")?",
            isPresented: Binding(
                get: { pendingKill != nil },
                set: { if !$0 { pendingKill = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Terminate Process", role: .destructive) {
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

    private var filterBar: some View {
        HStack(spacing: 12) {
            TextField("Search port, process, or command", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            Toggle("TCP Only", isOn: $tcpOnly)
            Toggle("Localhost Only", isOn: $localhostOnly)
            Spacer()
        }
        .toggleStyle(.checkbox)
        .padding(10)
    }
}

/// A port joined with its owning process, so the table has one row type.
private struct PortEntry: Identifiable {
    var id: String { port.id }
    let port: PortRow
    let owner: ProcessRow?
}
