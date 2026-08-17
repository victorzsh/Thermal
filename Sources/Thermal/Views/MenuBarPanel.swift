import SwiftUI

/// The popover behind the menu bar item: enough to answer "is anything eating
/// my machine right now?" without opening the window.
struct MenuBarPanel: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var confirmShutdownAll = false

    /// The five heaviest processes, picked by insertion into a five-slot list.
    /// Sorting the whole list to throw away 99.5% of it was the most expensive
    /// thing the popover did, and it did it every second.
    private var topProcesses: [ProcessRow] {
        var top: [ProcessRow] = []
        top.reserveCapacity(6)
        for process in store.snapshot.processes {
            if top.count == 5, process.cpuPercent <= top[4].cpuPercent { continue }
            let slot = top.firstIndex { process.cpuPercent > $0.cpuPercent } ?? top.count
            top.insert(process, at: slot)
            if top.count > 5 { top.removeLast() }
        }
        return top
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            Divider()

            HStack(spacing: 16) {
                Meter(
                    title: "CPU",
                    value: store.snapshot.system.cpuBusy,
                    caption: Format.percent(store.snapshot.system.cpuBusy),
                    history: store.cpuHistory
                )
                Meter(
                    title: "Memory",
                    value: store.snapshot.system.memoryFraction * 100,
                    caption: Format.bytes(store.snapshot.system.memUsed),
                    history: store.memHistory
                )
            }

            Divider()

            summaryRow

            if !topProcesses.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Top Usage")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(topProcesses) { process in
                        HStack {
                            Text(process.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(process.cpuText)
                                .monospacedDigit()
                                .foregroundStyle(loadColor(forPercent: process.cpuPercent))
                        }
                        .font(.callout)
                    }
                }
            }

            Divider()
            actions
        }
        .padding(14)
        .frame(width: 300)
    }

    private var header: some View {
        let thermals = store.snapshot.thermals
        return HStack(spacing: 8) {
            Text("Thermal")
                .font(.headline)
            Spacer()
            // The one figure the popover cannot derive from the meters below
            // it, and the one the app is named after.
            if thermals.available {
                HStack(spacing: 3) {
                    Image(systemName: "thermometer.medium")
                    Text(Format.decimal(thermals.cpuC, places: 0) + " °C")
                        .monospacedDigit()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(thermals.zone.color)
                .help("\(thermals.zone.label) — \(thermals.zone.summary)")
            }
            Text("\(store.snapshot.system.cpuCount) cores")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var summaryRow: some View {
        let booted = store.bootedSimulators.count
        let tcpPorts = store.snapshot.ports.reduce(into: 0) { $0 += $1.proto == .tcp ? 1 : 0 }
        return HStack(spacing: 0) {
            Stat(value: "\(booted)", label: booted == 1 ? "simulator" : "simulators")
            Divider().frame(height: 28)
            Stat(value: "\(tcpPorts)", label: "TCP ports")
            Divider().frame(height: 28)
            Stat(
                value: Format.bytes(store.snapshot.disk.available),
                label: "disk free"
            )
        }
    }

    private var actions: some View {
        VStack(spacing: 6) {
            Button {
                openWindow(id: WindowID.main)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Open Window", systemImage: "macwindow")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                Task { await store.freeUpMemory() }
            } label: {
                Label(
                    store.reclaiming ? "Freeing Memory…" : "Free Up Memory",
                    systemImage: "wand.and.sparkles"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(store.reclaiming || !store.canReclaimMemory)

            Button(role: .destructive) {
                confirmShutdownAll = true
            } label: {
                Label("Shut Down All Simulators", systemImage: "iphone.slash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(store.bootedSimulators.isEmpty || !store.hasSimctl)

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit Thermal", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .confirmationDialog(
            "Shut down \(store.bootedSimulators.count) simulator(s)?",
            isPresented: $confirmShutdownAll,
            titleVisibility: .visible
        ) {
            Button("Shut Down All", role: .destructive) {
                Task { await store.shutdownAllSimulators() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(store.bootedSimulators.map(\.name).joined(separator: ", "))
        }
    }
}

private struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
