import CThermal
import Foundation

// Swift-side value types. The C snapshot is copied into these immediately and
// then freed, so no view ever holds a pointer into Rust-owned memory.

struct SystemStats: Sendable {
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var cpuIdle: Double = 100
    var memTotal: UInt64 = 0
    var memUsed: UInt64 = 0
    var memWired: UInt64 = 0
    var memCompressed: UInt64 = 0
    var memCached: UInt64 = 0
    var swapTotal: UInt64 = 0
    var swapUsed: UInt64 = 0
    var cpuCount: Int = 0
    var loadAverage: (Double, Double, Double) = (0, 0, 0)
    /// Wall-clock seconds since the machine booted, sleep included — the same
    /// figure `uptime` prints.
    var uptimeSeconds: UInt64 = 0
    var bootDate: Date?

    /// Percent of total machine capacity in use, 0-100.
    var cpuBusy: Double { min(max(cpuUser + cpuSystem, 0), 100) }

    var memoryFraction: Double {
        memTotal > 0 ? Double(memUsed) / Double(memTotal) : 0
    }

    /// Pages on the free list. Not carried across the ABI because it falls out
    /// of the others exactly: the core defines used as `total - free - cached`.
    /// This is the figure a purge moves, which is why it is worth naming.
    var memFree: UInt64 {
        memTotal > (memUsed + memCached) ? memTotal - memUsed - memCached : 0
    }
}

struct BatteryStats: Sendable {
    var present = false
    var charging = false
    var externalConnected = false
    var fullyCharged = false
    var serviceRecommended = false
    var cycleCount: Int = 0
    var designCapacityMah: Int = 0
    /// What a full charge holds today. Over the design capacity, this is the
    /// "Maximum Capacity" percentage System Settings shows.
    var fullChargeCapacityMah: Int = 0
    var currentCapacityMah: Int = 0
    var chargePercent: Double = 0
    var healthPercent: Double = 0
    var temperatureC: Double = 0
    /// nil while the controller has no estimate yet.
    var minutesRemaining: Int?

    /// How the state reads in one word, the way the menu bar would put it.
    var stateLabel: String {
        if !externalConnected { return "On battery" }
        if fullyCharged { return "Charged" }
        return charging ? "Charging" : "Plugged in"
    }
}

/// One fan and the ceiling the SMC publishes for it.
struct FanReading: Identifiable, Sendable {
    let index: Int
    var id: Int { index }
    let rpm: Double
    /// 0 on a model that does not report a maximum.
    let maxRpm: Double

    /// How hard this fan is working, as a share of its own ceiling. That is the
    /// only scale on which an rpm figure means anything: 2 400 rpm is idling on
    /// one machine and flat out on another.
    var fraction: Double? {
        maxRpm > 0 ? min(rpm / maxRpm, 1) : nil
    }
}

/// Where a temperature falls on the scale that matters: what the chip is doing,
/// and whether it is about to be slowed down for it.
///
/// The bands are set against the *mean* of the die sensors, which is what
/// `ThermalStats.cpuC` reports. Individual cores run 10-15 °C above it under
/// load, so bands taken from peak-temperature figures would read alarming on a
/// machine that is merely busy.
enum TemperatureZone: Int, CaseIterable, Sendable {
    case cool
    case normal
    case warm
    case hot

    init(celsius: Double) {
        switch celsius {
        case ..<45: self = .cool
        case ..<70: self = .normal
        case ..<85: self = .warm
        default: self = .hot
        }
    }

    /// Where this band starts, in °C. `TemperatureZone.scale` is the range the
    /// whole gauge covers.
    var lowerBound: Double {
        switch self {
        case .cool: 20
        case .normal: 45
        case .warm: 70
        case .hot: 85
        }
    }

    var upperBound: Double {
        switch self {
        case .cool: 45
        case .normal: 70
        case .warm: 85
        case .hot: 105
        }
    }

    /// The gauge's full span. It starts at a cold room rather than at zero: no
    /// running Mac is ever in the bottom half of a 0-105 scale, and a gauge
    /// whose left half can never be reached wastes the width it needs most.
    static let scale: ClosedRange<Double> = 20 ... 105

    var label: String {
        switch self {
        case .cool: "Cool"
        case .normal: "Normal"
        case .warm: "Warm"
        case .hot: "Hot"
        }
    }

    var summary: String {
        switch self {
        case .cool: "Idle, or close to it. Nothing is working the chip."
        case .normal: "The ordinary working range. Nothing to do."
        case .warm: "Working hard. Normal during a build or a video call, worth "
            + "a look if it stays here with nothing running."
        case .hot: "Hot enough that macOS starts slowing the chip down to protect it."
        }
    }
}

struct ThermalStats: Sendable {
    /// False when this Mac exposes no sensor the core recognises — every figure
    /// below is then zero, which is never a real reading.
    var available = false
    /// Mean over the CPU die sensors: one per core on Apple Silicon, one or two
    /// on Intel.
    var cpuC: Double = 0
    /// The hottest single die sensor. Throttling follows this, not the mean,
    /// which is why it is worth showing next to it.
    var cpuMaxC: Double = 0
    var cpuSensorCount: Int = 0
    /// This Mac has GPU sensors at all. They stop reporting when the GPU parks
    /// its cores, which is most of the time on a machine that is only being
    /// typed at — so this stays true while `gpuSensorCount` drops to zero.
    var gpuPresent = false
    var gpuC: Double = 0
    var gpuSensorCount: Int = 0
    var fans: [FanReading] = []

    var zone: TemperatureZone { TemperatureZone(celsius: cpuC) }

    /// What to show for the GPU: its temperature, or that it is asleep. Both
    /// are worth a line; a row that disappears every time the GPU parks is not.
    var gpuText: String? {
        guard gpuPresent else { return nil }
        return gpuSensorCount > 0 ? Format.decimal(gpuC, places: 1) + " °C" : "Idle"
    }

    /// The busiest fan's share of its own ceiling, which is the one number that
    /// says whether the cooling still has room.
    var fanLoad: Double? {
        fans.compactMap(\.fraction).max()
    }
}

struct DiskStats: Sendable {
    var name: String = ""
    var total: UInt64 = 0
    /// What can still be written without root, which is the number the user
    /// cares about — not the raw free-block count.
    var available: UInt64 = 0
    var used: UInt64 = 0

    var fraction: Double {
        total > 0 ? Double(used) / Double(total) : 0
    }

    var label: String { name.isEmpty ? "Disk" : name }
}

enum ProcessKind: UInt8, Sendable {
    case other = 0
    case dev = 1
    case simulator = 2
    case simulatorHost = 3
}

struct ProcessRow: Identifiable, Sendable {
    /// pid alone is not stable — the kernel recycles them. Pairing it with the
    /// start time keeps SwiftUI from carrying one row's state onto another.
    var id: Int64 { Int64(pid) << 32 | Int64(startSec & 0xFFFF_FFFF) }

    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    let name: String
    let path: String
    let command: String
    let cpuPercent: Double
    /// CPU time accumulated over this process's whole life, in seconds. Not a
    /// rate: it only ever grows while the process runs.
    let cpuTotalSeconds: Double
    let memBytes: UInt64
    let threadCount: Int32
    let startSec: UInt64
    let kind: ProcessKind
    let killable: Bool
    /// The kernel denied us this process's task port, so CPU, memory and
    /// thread count are unknown rather than zero. True for every process owned
    /// by another user, which on a normal Mac is ~200 of them.
    let restricted: Bool
    /// Index into `Snapshot.simulators`, or nil.
    let simIndex: Int?

    /// What to show in a command column: argv when we could read it, then the
    /// executable path, and finally just the name for processes whose argv and
    /// path are both off limits.
    var displayCommand: String {
        if !command.isEmpty { return command }
        if !path.isEmpty { return path }
        return name
    }

    // Restricted processes have no metrics at all, so the UI shows an em dash
    // rather than a zero that would read as "idle".
    var cpuText: String { restricted ? "—" : Format.percent(cpuPercent) }
    var memText: String { restricted ? "—" : Format.bytes(memBytes) }
    var threadsText: String { restricted ? "—" : String(threadCount) }
}

enum PortProtocol: UInt8, Sendable {
    case tcp = 0
    case udp = 1

    var label: String { self == .tcp ? "TCP" : "UDP" }
}

struct PortRow: Identifiable, Sendable {
    var id: String { "\(pid)-\(proto.rawValue)-\(family)-\(port)-\(address)" }

    let port: UInt16
    let proto: PortProtocol
    let family: UInt8
    let address: String
    let loopback: Bool
    let wildcard: Bool
    let pid: Int32
    let processIndex: Int?

    /// How the bind address reads in the UI: a wildcard bind is reachable from
    /// the network, a loopback bind is not, and that distinction matters more
    /// than the raw address.
    var scopeLabel: String {
        if loopback { return "localhost" }
        if wildcard { return "all interfaces" }
        return address
    }
}

struct SimulatorRow: Identifiable, Sendable {
    var id: String { udid }

    let udid: String
    let name: String
    let runtime: String
    let deviceType: String
    let booted: Bool
    let launchdPid: Int32
    let cpuPercent: Double
    let memBytes: UInt64
    let processCount: Int
}

struct Snapshot: Sendable {
    var system = SystemStats()
    var disk = DiskStats()
    var battery = BatteryStats()
    var thermals = ThermalStats()
    var processes: [ProcessRow] = []
    var ports: [PortRow] = []
    var simulators: [SimulatorRow] = []
    var sampleMs: Double = 0
    /// Time spent copying the C snapshot into Swift values. Only filled in
    /// under `THERMAL_TRACE=1`.
    var bridgeMs: Double = 0
    var takenAt: Date = .distantPast

    // The booted subset lives on `Store`, derived once per sweep: as a computed
    // property here it allocated a fresh array on every access, and the views
    // ask for it several times per redraw.

    func process(at index: Int?) -> ProcessRow? {
        guard let index, processes.indices.contains(index) else { return nil }
        return processes[index]
    }
}

enum SampleMode: UInt8 {
    case idle = 0
    case light = 1
    case full = 2
}

// MARK: - Bridging

enum SnapshotBridge {
    /// Checks that `thermal_core.h` still describes the structs the Rust core
    /// actually hands over.
    ///
    /// The two descriptions are maintained by hand, in two languages. When they
    /// drift, every field past the first mismatch is read from the wrong offset
    /// and the result is plausible-looking garbage — a battery at 4 billion
    /// percent, or a crash somewhere unrelated. Comparing sizes at launch turns
    /// that into a single loud failure at the one moment it is easy to place.
    static func verifyABI() {
        var sizes = ThermalAbiSizes()
        thermal_abi_sizes(&sizes)

        let checks: [(String, Int, Int)] = [
            ("ThermalSnapshot", sizes.snapshot, MemoryLayout<ThermalSnapshot>.size),
            ("ThermalSystemStats", sizes.system, MemoryLayout<ThermalSystemStats>.size),
            ("ThermalBattery", sizes.battery, MemoryLayout<ThermalBattery>.size),
            ("ThermalThermals", sizes.thermals, MemoryLayout<ThermalThermals>.size),
            ("ThermalDisk", sizes.disk, MemoryLayout<ThermalDisk>.size),
            ("ThermalProcess", sizes.process, MemoryLayout<ThermalProcess>.size),
            ("ThermalPort", sizes.port, MemoryLayout<ThermalPort>.size),
            ("ThermalSimulator", sizes.simulator, MemoryLayout<ThermalSimulator>.size),
        ]

        let mismatches = checks.filter { $0.1 != $0.2 }
        guard mismatches.isEmpty else {
            let detail = mismatches
                .map { "\($0.0): core says \($0.1) bytes, header says \($0.2)" }
                .joined(separator: "; ")
            fatalError("Thermal ABI mismatch — \(detail). Sources/CThermal/include/thermal_core.h "
                + "is out of lockstep with crates/thermal-core/src/ffi.rs.")
        }
    }

    /// Takes one snapshot and copies it into Swift values.
    ///
    /// The C snapshot is always freed, including on the early-return path — it
    /// is the only allocation the sampler hands out, so leaking it here would
    /// grow the process without bound.
    static func take(mode: SampleMode) -> Snapshot? {
        let sampleStart = DispatchTime.now()
        guard let raw = thermal_snapshot_take(mode.rawValue) else { return nil }
        defer { thermal_snapshot_free(raw) }

        let convertStart = DispatchTime.now()
        var snapshot = convert(raw.pointee)
        if Trace.enabled {
            let done = DispatchTime.now()
            snapshot.bridgeMs = Trace.ms(from: convertStart, to: done)
            Trace.log(
                "sweep \(String(format: "%.1f", Trace.ms(from: sampleStart, to: convertStart))) ms"
                    + " | bridge \(String(format: "%.1f", snapshot.bridgeMs)) ms"
                    + " | \(raw.pointee.process_count) procs")
        }
        return snapshot
    }

    private static func convert(_ c: ThermalSnapshot) -> Snapshot {
        var snapshot = Snapshot()

        snapshot.system = SystemStats(
            cpuUser: Double(c.system.cpu_user),
            cpuSystem: Double(c.system.cpu_system),
            cpuIdle: Double(c.system.cpu_idle),
            memTotal: c.system.mem_total,
            memUsed: c.system.mem_used,
            memWired: c.system.mem_wired,
            memCompressed: c.system.mem_compressed,
            memCached: c.system.mem_cached,
            swapTotal: c.system.swap_total,
            swapUsed: c.system.swap_used,
            cpuCount: Int(c.system.cpu_count),
            loadAverage: (c.system.load_avg_1, c.system.load_avg_5, c.system.load_avg_15),
            uptimeSeconds: c.system.uptime_sec,
            bootDate: c.system.boot_sec > 0
                ? Date(timeIntervalSince1970: TimeInterval(c.system.boot_sec)) : nil
        )

        snapshot.battery = BatteryStats(
            present: c.battery.present != 0,
            charging: c.battery.charging != 0,
            externalConnected: c.battery.external_connected != 0,
            fullyCharged: c.battery.fully_charged != 0,
            serviceRecommended: c.battery.service_recommended != 0,
            cycleCount: Int(c.battery.cycle_count),
            designCapacityMah: Int(c.battery.design_capacity_mah),
            fullChargeCapacityMah: Int(c.battery.full_charge_capacity_mah),
            currentCapacityMah: Int(c.battery.current_capacity_mah),
            chargePercent: c.battery.charge_percent,
            healthPercent: c.battery.health_percent,
            temperatureC: c.battery.temperature_c,
            minutesRemaining: c.battery.minutes_remaining >= 0
                ? Int(c.battery.minutes_remaining) : nil
        )

        snapshot.thermals = ThermalStats(
            available: c.thermals.available != 0,
            cpuC: c.thermals.cpu_c,
            cpuMaxC: c.thermals.cpu_max_c,
            cpuSensorCount: Int(c.thermals.cpu_sensor_count),
            gpuPresent: c.thermals.gpu_present != 0,
            gpuC: c.thermals.gpu_c,
            gpuSensorCount: Int(c.thermals.gpu_sensor_count),
            fans: fans(c.thermals)
        )

        snapshot.disk = DiskStats(
            name: string(c.disk.name),
            total: c.disk.total,
            available: c.disk.available,
            used: c.disk.used
        )

        snapshot.sampleMs = c.sample_ms
        snapshot.takenAt = Date(timeIntervalSince1970: TimeInterval(c.taken_at))

        if let base = c.processes, c.process_count > 0 {
            snapshot.processes = (0 ..< c.process_count).map { index in
                let p = base[index]
                return ProcessRow(
                    pid: p.pid,
                    ppid: p.ppid,
                    uid: p.uid,
                    name: string(p.name),
                    path: string(p.path),
                    command: string(p.command),
                    cpuPercent: Double(p.cpu_percent),
                    cpuTotalSeconds: Double(p.cpu_total_ns) / 1_000_000_000,
                    memBytes: p.mem_bytes,
                    threadCount: p.thread_count,
                    startSec: p.start_sec,
                    kind: ProcessKind(rawValue: p.kind) ?? .other,
                    killable: p.killable != 0,
                    restricted: p.restricted != 0,
                    simIndex: p.sim_index >= 0 ? Int(p.sim_index) : nil
                )
            }
        }

        if let base = c.ports, c.port_count > 0 {
            snapshot.ports = (0 ..< c.port_count).map { index in
                let p = base[index]
                return PortRow(
                    port: p.port,
                    proto: PortProtocol(rawValue: p.proto) ?? .tcp,
                    family: p.family,
                    address: string(p.addr),
                    loopback: p.loopback != 0,
                    wildcard: p.wildcard != 0,
                    pid: p.pid,
                    processIndex: p.process_index >= 0 ? Int(p.process_index) : nil
                )
            }
        }

        if let base = c.simulators, c.simulator_count > 0 {
            snapshot.simulators = (0 ..< c.simulator_count).map { index in
                let s = base[index]
                return SimulatorRow(
                    udid: string(s.udid),
                    name: string(s.name),
                    runtime: string(s.runtime),
                    deviceType: string(s.device_type),
                    booted: s.booted != 0,
                    launchdPid: s.launchd_pid,
                    cpuPercent: Double(s.cpu_percent),
                    memBytes: s.mem_bytes,
                    processCount: Int(s.process_count)
                )
            }
        }

        return snapshot
    }

    /// The fan arrays cross as fixed-size C arrays, which Swift imports as
    /// tuples — there is no subscript on those, so they are read as memory.
    private static func fans(_ thermals: ThermalThermals) -> [FanReading] {
        let count = min(Int(thermals.fan_count), 4)
        guard count > 0 else { return [] }

        var rpm = thermals.fan_rpm
        var maxRpm = thermals.fan_max_rpm
        return withUnsafeBytes(of: &rpm) { rawRpm in
            withUnsafeBytes(of: &maxRpm) { rawMax in
                let speeds = rawRpm.bindMemory(to: Double.self)
                let ceilings = rawMax.bindMemory(to: Double.self)
                return (0 ..< count).map {
                    FanReading(index: $0, rpm: speeds[$0], maxRpm: ceilings[$0])
                }
            }
        }
    }

    private static func string(_ pointer: UnsafePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        return String(cString: pointer)
    }
}
