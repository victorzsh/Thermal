import CThermal
import Foundation
import Observation

/// Runs sweeps off the main thread. The Rust sampler serialises internally, so
/// the only requirement here is that we never block the UI on one.
private actor SamplingEngine {
    func sample(mode: SampleMode) -> Snapshot? {
        SnapshotBridge.take(mode: mode)
    }

    func kill(pid: Int32, signal: Int32) -> Int32 {
        thermal_kill(pid, signal)
    }

    func isAlive(pid: Int32) -> Bool {
        thermal_pid_alive(pid) != 0
    }

    func shutdownSimulator(udid: String) -> Int32 {
        udid.withCString { thermal_shutdown_simulator($0) }
    }
}

/// What the user can currently see. This is the whole basis for how often — and
/// how thoroughly — we sample, and it is the main reason Thermal stays cheap
/// when it is just sitting in the menu bar.
enum Visibility: Equatable {
    /// Main window is open and the app is frontmost.
    case windowFocused
    /// Main window is open but another app is in front.
    case windowBackground
    /// Only the menu bar popover is showing.
    case menuOpen
    /// Nothing of ours is on screen.
    case hidden

    var interval: Duration {
        switch self {
        case .windowFocused, .menuOpen: .seconds(1)
        case .windowBackground: .seconds(3)
        case .hidden: .seconds(5)
        }
    }

    var mode: SampleMode {
        switch self {
        // Nothing is on screen to show a process list, so skip the per-process
        // sweep entirely and keep only the menu bar's CPU/RAM figures live.
        case .hidden: .idle
        default: .full
        }
    }
}

struct KillOutcome: Identifiable, Equatable {
    let id = UUID()
    let pid: Int32
    let name: String
    let message: String
    /// The process survived SIGTERM, so the UI can offer SIGKILL.
    let canForce: Bool
}

@MainActor
@Observable
final class Store {
    private(set) var snapshot = Snapshot()
    /// Booted devices, derived once per sweep. `Snapshot.bootedSimulators`
    /// filters on every access, and the views ask for it several times per
    /// redraw — badge, section header, confirmation dialog.
    private(set) var bootedSimulators: [SimulatorRow] = []
    /// The menu bar title, pre-rendered. It is stored rather than derived in
    /// the view so that a tick which does not move either rounded figure —
    /// the common case when the machine is idle — invalidates nothing. With
    /// everything else closed, that redraw is the app's whole cost.
    private(set) var menuBarText = "0% · 0%"
    /// Rolling window for the sparklines, newest last.
    private(set) var cpuHistory: [Double] = []
    private(set) var memHistory: [Double] = []
    private(set) var diskHistory: [Double] = []
    /// Only fed by sweeps that actually read the sensors, so the line is a
    /// record of readings rather than of ticks — it pauses while the window is
    /// closed instead of drawing a flat run of the last known figure.
    private(set) var tempHistory: [Double] = []
    /// macOS's own verdict on the machine's heat, which is a different thing
    /// from the temperature: it is the state the system acts on when it decides
    /// to slow the chip down.
    private(set) var thermalPressure: ProcessInfo.ThermalState = .nominal
    private(set) var lastError: String?
    var pendingKill: KillOutcome?

    /// A purge is running, so the button is disabled and the UI says so.
    private(set) var reclaiming = false
    /// Outcome of the last purge, shown next to the memory meter until the next
    /// one replaces it.
    private(set) var lastReclaim: String?

    /// The same pair for "Free Up CPU".
    private(set) var releasingCPU = false
    private(set) var lastCPURelease: String?

    let hasSimctl: Bool = thermal_has_simctl() != 0
    let canReclaimMemory: Bool = MemoryReclaim.isAvailable

    static let historyLength = 90

    var windowOpen = false { didSet { if oldValue != windowOpen { visibilityChanged() } } }
    var appActive = true { didSet { if oldValue != appActive { visibilityChanged() } } }
    var menuOpen = false { didSet { if oldValue != menuOpen { visibilityChanged() } } }

    private let engine = SamplingEngine()
    private var loop: Task<Void, Never>?

    var visibility: Visibility {
        if windowOpen { return appActive ? .windowFocused : .windowBackground }
        if menuOpen { return .menuOpen }
        return .hidden
    }

    func start() {
        guard loop == nil else { return }
        restartLoop()
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func visibilityChanged() {
        // Re-arm immediately so becoming visible does not wait out the tail of
        // a 5 second idle sleep before the first fresh reading.
        guard loop != nil else { return }
        restartLoop()
    }

    private func restartLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let visibility = self.visibility
                if let fresh = await self.engine.sample(mode: visibility.mode) {
                    if Task.isCancelled { return }
                    Trace.measure("apply+render") {
                        self.apply(fresh, mode: visibility.mode)
                    }
                }
                do {
                    try await Task.sleep(for: visibility.interval)
                } catch {
                    return // cancelled while sleeping
                }
            }
        }
    }

    private func apply(_ fresh: Snapshot, mode: SampleMode) {
        if mode == .idle {
            // An idle sweep carries no process/port/simulator data. Keeping the
            // previous lists avoids the UI flashing empty when the window opens.
            snapshot.system = fresh.system
            snapshot.sampleMs = fresh.sampleMs
            snapshot.takenAt = fresh.takenAt
        } else {
            snapshot = fresh
            bootedSimulators = fresh.simulators.filter(\.booted)
        }

        let title =
            "\(Int(snapshot.system.cpuBusy.rounded()))%"
            + " · \(Int((snapshot.system.memoryFraction * 100).rounded()))%"
        if title != menuBarText { menuBarText = title }

        cpuHistory.append(snapshot.system.cpuBusy)
        memHistory.append(snapshot.system.memoryFraction * 100)
        diskHistory.append(snapshot.disk.fraction * 100)
        trim(&cpuHistory)
        trim(&memHistory)
        trim(&diskHistory)

        if mode != .idle, fresh.thermals.available {
            tempHistory.append(fresh.thermals.cpuC)
            trim(&tempHistory)
        }

        // Cheap — it reads a state the kernel keeps for the purpose — but
        // assigned only on a change, so a steady machine invalidates nothing.
        let pressure = ProcessInfo.processInfo.thermalState
        if pressure != thermalPressure { thermalPressure = pressure }
    }

    private func trim(_ history: inout [Double]) {
        if history.count > Self.historyLength {
            history.removeFirst(history.count - Self.historyLength)
        }
    }

    /// Forces a sweep now, without waiting for the next tick — used after an
    /// action so the list reflects it immediately.
    func refreshNow() async {
        let visibility = visibility
        if let fresh = await engine.sample(mode: visibility.mode) {
            apply(fresh, mode: visibility.mode)
        }
    }

    // MARK: - Actions

    /// Asks a process to exit, then checks back. Anything still alive after the
    /// grace period is reported so the user can decide about SIGKILL — we never
    /// escalate on our own.
    func terminate(_ process: ProcessRow) async {
        let result = await engine.kill(pid: process.pid, signal: SIGTERM)
        guard result == THERMAL_OK else {
            lastError = describe(result, name: process.name)
            return
        }

        try? await Task.sleep(for: .seconds(3))
        await refreshNow()

        if await engine.isAlive(pid: process.pid) {
            pendingKill = KillOutcome(
                pid: process.pid,
                name: process.name,
                message: "\(process.name) ignored the request to quit.",
                canForce: true
            )
        }
    }

    /// Asks every process behind one app to quit.
    ///
    /// An app is rarely one process, so signalling only the busiest one leaves
    /// its helpers running and the CPU still spoken for. As everywhere else,
    /// this is SIGTERM: the app gets to prompt about unsaved work, and nothing
    /// escalates to SIGKILL without the user asking.
    func quit(_ app: AppUsage) async {
        var failure: String?
        for pid in app.killablePids {
            let result = await engine.kill(pid: pid, signal: SIGTERM)
            // A process that exited between the sweep and now is not an error;
            // it is the outcome we wanted.
            if result != THERMAL_OK, result != THERMAL_ERR_INVALID_PID, failure == nil {
                failure = describe(result, name: app.name)
            }
        }
        lastError = failure
        await refreshNow()
    }

    /// Asks each of the given apps to quit, and reports what it did.
    ///
    /// This is the whole of "Free Up CPU". There is no system call that hands
    /// cycles back the way `purge` hands back pages — CPU is only free when
    /// something stops asking for it. Pretending otherwise is the trick the
    /// "cleaner" apps play, so the button does the one honest thing and says
    /// exactly which apps it is about to close.
    func freeUpCPU(_ apps: [AppUsage]) async {
        guard !apps.isEmpty else { return }
        guard !releasingCPU else { return }
        releasingCPU = true
        defer { releasingCPU = false }

        let before = apps.reduce(0.0) { $0 + $1.cpuPercent }
        for app in apps {
            await quit(app)
        }

        // Quitting is not instant: an app given SIGTERM may flush state, and
        // its CPU keeps counting until it is gone.
        try? await Task.sleep(for: .milliseconds(800))
        await refreshNow()

        let names = apps.map(\.name).joined(separator: ", ")
        lastCPURelease = "Asked \(names) to quit — \(Format.percent(before)) of a core was going to "
            + "\(apps.count == 1 ? "it" : "them")."
    }

    func clearCPUNote() {
        lastCPURelease = nil
    }

    func forceKill(pid: Int32, name: String) async {
        let result = await engine.kill(pid: pid, signal: SIGKILL)
        if result != THERMAL_OK {
            lastError = describe(result, name: name)
        }
        await refreshNow()
    }

    func shutdown(_ simulator: SimulatorRow) async {
        let result = await engine.shutdownSimulator(udid: simulator.udid)
        if result != THERMAL_OK {
            lastError = describeSimulator(result, name: simulator.name)
        }
        await refreshNow()
    }

    func shutdownAllSimulators() async {
        for simulator in bootedSimulators {
            let result = await engine.shutdownSimulator(udid: simulator.udid)
            if result != THERMAL_OK {
                lastError = describeSimulator(result, name: simulator.name)
            }
        }
        await refreshNow()
    }

    /// Runs a purge and reports what it actually moved.
    ///
    /// The figure quoted is the change in *free* memory, not in "memory used".
    /// A purge turns cached and compressed pages back into free ones, and this
    /// app's "used" already excludes the reclaimable cache — so quoting "used"
    /// would show a rounding error after a run that genuinely freed gigabytes.
    func freeUpMemory() async {
        guard !reclaiming else { return }
        reclaiming = true
        defer { reclaiming = false }

        await refreshNow()
        let before = snapshot.system.memFree

        do {
            try await MemoryReclaim.purge()
        } catch MemoryReclaim.Failure.cancelled {
            return // the password dialog was dismissed; nothing to report
        } catch let failure as MemoryReclaim.Failure {
            lastError = failure.message
            return
        } catch {
            lastError = error.localizedDescription
            return
        }

        // The VM counters trail the purge slightly; sampling immediately reports
        // a number the next tick then contradicts.
        try? await Task.sleep(for: .milliseconds(600))
        await refreshNow()
        let after = snapshot.system.memFree

        lastReclaim =
            after > before
            ? "Freed \(Format.bytes(after - before)) — free memory is now \(Format.bytes(after))."
            : "Nothing left to reclaim — free memory is \(Format.bytes(after))."
    }

    func clearError() {
        lastError = nil
    }

    func clearReclaimNote() {
        lastReclaim = nil
    }

    private func describe(_ code: Int32, name: String) -> String {
        switch code {
        case THERMAL_ERR_INVALID_PID: "\(name) is no longer running."
        case THERMAL_ERR_NOT_OURS: "\(name) belongs to another user — Thermal does not terminate system processes."
        case THERMAL_ERR_SIGNAL_FAILED: "The system refused the signal sent to \(name)."
        default: "Failed to terminate \(name) (code \(code))."
        }
    }

    private func describeSimulator(_ code: Int32, name: String) -> String {
        switch code {
        case THERMAL_ERR_NO_SIMCTL: "simctl was not found. Install Xcode to shut down simulators from Thermal."
        case THERMAL_ERR_SIMCTL_FAILED: "simctl failed to shut down \(name)."
        default: "Failed to shut down \(name) (code \(code))."
        }
    }
}
