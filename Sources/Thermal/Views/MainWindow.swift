import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case thisMac = "This Mac"
    case simulators = "Simulators"
    case ports = "Ports"
    case processes = "Processes"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "chart.bar.xaxis"
        case .thisMac: "laptopcomputer"
        case .simulators: "iphone.gen3"
        case .ports: "network"
        case .processes: "list.bullet.rectangle"
        }
    }
}

struct MainWindow: View {
    @Environment(Store.self) private var store
    @State private var selection: Section = .overview

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .badge(badge(for: section))
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            Group {
                switch selection {
                case .overview: OverviewTab()
                case .thisMac: ThisMacTab()
                case .simulators: SimulatorsTab()
                case .ports: PortsTab()
                case .processes: ProcessesTab()
                }
            }
            .frame(minWidth: 620, minHeight: 400)
            .toolbar {
                ToolbarItem(placement: .status) {
                    Text(
                        "\(store.snapshot.processes.count) processes · sampled in "
                            + Format.decimal(store.snapshot.sampleMs, places: 1) + " ms"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // The toolbar draws its own capsule tight around whatever
                    // it is given, so the inset has to come from the content.
                    .padding(.horizontal, 6)
                }
            }
        }
        .alert(
            "Couldn't complete",
            isPresented: Binding(
                get: { store.lastError != nil },
                set: { if !$0 { store.clearError() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearError() }
        } message: {
            Text(store.lastError ?? "")
        }
        .alert(
            "The process is still running",
            isPresented: Binding(
                get: { store.pendingKill != nil },
                set: { if !$0 { store.pendingKill = nil } }
            )
        ) {
            // Escalating to SIGKILL is always the user's call, never automatic.
            Button("Force Quit", role: .destructive) {
                if let pending = store.pendingKill {
                    store.pendingKill = nil
                    Task { await store.forceKill(pid: pending.pid, name: pending.name) }
                }
            }
            Button("Leave It", role: .cancel) { store.pendingKill = nil }
        } message: {
            Text(
                (store.pendingKill?.message ?? "")
                    + "\n\nForce quitting sends SIGKILL, which gives no chance to save state."
            )
        }
    }

    private func badge(for section: Section) -> Int {
        switch section {
        case .overview, .thisMac: 0
        case .simulators: store.bootedSimulators.count
        case .ports: store.snapshot.ports.count
        case .processes: 0
        }
    }
}
