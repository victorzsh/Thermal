import SwiftUI

struct SimulatorsTab: View {
    @Environment(Store.self) private var store
    @State private var expanded: Set<String> = []
    @State private var pendingShutdown: SimulatorRow?
    @State private var pendingKill: ProcessRow?

    private var simulators: [SimulatorRow] { store.snapshot.simulators }

    var body: some View {
        let children = childrenByDevice()
        return Group {
            if simulators.isEmpty {
                ContentUnavailableView(
                    "No Simulators Running",
                    systemImage: "iphone.slash",
                    description: Text(
                        "Simulators appear here as soon as they're booted by Xcode or simctl."
                    )
                )
            } else {
                List {
                    ForEach(Array(simulators.enumerated()), id: \.element.udid) { index, simulator in
                        deviceSection(simulator, children: children[index] ?? [])
                    }
                }
                .listStyle(.inset)
            }
        }
        .confirmationDialog(
            "Shut down \(pendingShutdown?.name ?? "")?",
            isPresented: Binding(
                get: { pendingShutdown != nil },
                set: { if !$0 { pendingShutdown = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Shut Down", role: .destructive) {
                if let simulator = pendingShutdown {
                    pendingShutdown = nil
                    Task { await store.shutdown(simulator) }
                }
            }
            Button("Cancel", role: .cancel) { pendingShutdown = nil }
        } message: {
            if let simulator = pendingShutdown {
                Text(
                    "Terminates the device's \(simulator.processCount) processes and frees \(Format.bytes(simulator.memBytes))."
                )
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
                Text("Sends SIGTERM to PID \(process.pid).")
            }
        }
    }

    @ViewBuilder
    private func deviceSection(_ simulator: SimulatorRow, children: [ProcessRow]) -> some View {
        let isExpanded = expanded.contains(simulator.udid)

        SwiftUI.Section {
            if isExpanded {
                // Sorted here rather than while grouping: a collapsed device
                // draws none of these rows, and the runtime boots ~270 of them.
                ForEach(children.sorted { $0.cpuPercent > $1.cpuPercent }) { process in
                    HStack {
                        Text(process.name)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        Text("PID \(process.pid)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(process.cpuText)
                            .monospacedDigit()
                            .frame(width: 60, alignment: .trailing)
                            .foregroundStyle(loadColor(forPercent: process.cpuPercent))
                        Text(process.memText)
                            .monospacedDigit()
                            .frame(width: 80, alignment: .trailing)
                            .foregroundStyle(.secondary)
                        Button {
                            pendingKill = process
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .disabled(!process.killable)
                        .help(
                            process.killable
                                ? "Terminate process" : "Process belongs to another user")
                    }
                    .font(.callout)
                }
            }
        } header: {
            deviceHeader(simulator, isExpanded: isExpanded, childCount: children.count)
        }
    }

    private func deviceHeader(_ simulator: SimulatorRow, isExpanded: Bool, childCount: Int)
        -> some View
    {
        HStack(spacing: 8) {
            Button {
                if isExpanded {
                    expanded.remove(simulator.udid)
                } else {
                    expanded.insert(simulator.udid)
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .frame(width: 12)
            }
            .buttonStyle(.borderless)
            .disabled(childCount == 0)

            VStack(alignment: .leading, spacing: 1) {
                Text(simulator.name).font(.headline)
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

            Button("Shut Down") {
                pendingShutdown = simulator
            }
            .disabled(!store.hasSimctl)
            .help(
                store.hasSimctl
                    ? "Runs simctl shutdown"
                    : "simctl not found — install Xcode")
        }
        .padding(.vertical, 4)
    }

    /// Every device's process tree, keyed by its index in `simulators`.
    ///
    /// One pass over the process list for all devices together. Filtering per
    /// device walked all ~1000 processes once per simulator, and looked the
    /// device's own index up by scanning for its UUID each time.
    private func childrenByDevice() -> [Int: [ProcessRow]] {
        var groups: [Int: [ProcessRow]] = [:]
        for process in store.snapshot.processes {
            guard let index = process.simIndex else { continue }
            groups[index, default: []].append(process)
        }
        return groups
    }
}
