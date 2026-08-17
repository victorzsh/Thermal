//! Plain Rust model. `ffi.rs` is responsible for turning this into the
//! C-compatible view that Swift consumes.

#[derive(Clone, Copy, Default)]
pub struct SystemStats {
    /// Whole-machine CPU split, in percent of total capacity (0-100).
    pub cpu_user: f32,
    pub cpu_system: f32,
    pub cpu_idle: f32,
    pub mem_total: u64,
    pub mem_used: u64,
    pub mem_wired: u64,
    pub mem_compressed: u64,
    pub mem_cached: u64,
    pub swap_total: u64,
    pub swap_used: u64,
    pub cpu_count: u32,
    pub load_avg: [f64; 3],
    /// Wall-clock seconds since the machine booted, sleep included.
    pub uptime_sec: u64,
    /// Unix seconds of the boot itself.
    pub boot_sec: u64,
}

impl SystemStats {
    pub fn cpu_busy(&self) -> f32 {
        (self.cpu_user + self.cpu_system).clamp(0.0, 100.0)
    }
}

/// Capacity of the boot volume. Kept out of [`SystemStats`] because the volume
/// name makes it non-`Copy`, and because it is sampled on its own slow cadence.
#[derive(Clone, Default)]
pub struct DiskStats {
    pub name: String,
    pub total: u64,
    /// What an unprivileged process can still write, which is the number that
    /// matters to the user — not `f_bfree`.
    pub available: u64,
    pub used: u64,
}

impl DiskStats {
    pub fn fraction(&self) -> f32 {
        if self.total == 0 {
            return 0.0;
        }
        self.used as f32 / self.total as f32
    }
}

/// How a process is categorised for filtering in the UI.
#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum ProcessKind {
    Other = 0,
    /// A recognised development tool (node, vite, gradle, docker, ...).
    Dev = 1,
    /// Belongs to a simulator device's process tree.
    Simulator = 2,
    /// The simulator host machinery itself (Simulator.app, CoreSimulatorService).
    SimulatorHost = 3,
}

#[derive(Clone)]
pub struct Process {
    pub pid: i32,
    pub ppid: i32,
    pub uid: u32,
    pub name: String,
    pub path: String,
    pub command: String,
    pub cpu_percent: f32,
    /// CPU time this process has accumulated over its whole life, in
    /// nanoseconds. Unlike `cpu_percent` this is not a rate: it is the total
    /// the kernel has been counting since the process started.
    pub cpu_total_ns: u64,
    pub mem_bytes: u64,
    pub thread_count: i32,
    pub start_sec: u64,
    pub kind: ProcessKind,
    /// Index into `Snapshot::simulators`, or -1.
    pub sim_index: i32,
    /// We own it, so SIGTERM has a chance of working.
    pub killable: bool,
    /// The kernel only let us read BSD-level info, so `cpu_percent`,
    /// `mem_bytes` and `thread_count` are unknown rather than zero.
    pub restricted: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Protocol {
    Tcp = 0,
    Udp = 1,
}

#[derive(Clone)]
pub struct Port {
    pub port: u16,
    pub proto: Protocol,
    pub family: u8,
    pub addr: String,
    pub loopback: bool,
    pub wildcard: bool,
    pub pid: i32,
    /// Index into `Snapshot::processes`, or -1 if the owner vanished.
    pub process_index: i32,
}

#[derive(Clone)]
pub struct Simulator {
    pub udid: String,
    pub name: String,
    pub runtime: String,
    pub device_type: String,
    pub booted: bool,
    pub launchd_pid: i32,
    /// Summed over the whole device process tree.
    pub cpu_percent: f32,
    pub mem_bytes: u64,
    pub process_count: u32,
}

/// Battery, when the machine has one. `present` is false on a desktop.
#[derive(Clone, Copy, Default)]
pub struct Battery {
    pub present: bool,
    pub charging: bool,
    pub external_connected: bool,
    pub fully_charged: bool,
    pub service_recommended: bool,
    pub cycle_count: u32,
    pub design_capacity_mah: u32,
    pub full_charge_capacity_mah: u32,
    pub current_capacity_mah: u32,
    pub charge_percent: f64,
    pub health_percent: f64,
    pub temperature_c: f64,
    /// -1 while the controller has no estimate yet.
    pub minutes_remaining: i32,
}

/// One fan, and the ceiling the SMC reports for it. `max_rpm` is 0 on models
/// that do not publish one.
#[derive(Clone, Copy, Default)]
pub struct Fan {
    pub rpm: f64,
    pub max_rpm: f64,
}

/// Die temperatures and fans. `available` is false when the SMC exposes no
/// sensor we recognise; every other field is then zero, which is never a real
/// reading.
#[derive(Clone, Copy, Default)]
pub struct Thermals {
    pub available: bool,
    /// The machine has GPU sensors, whether or not they read anything right
    /// now — an idle GPU parks its cores and they stop reporting.
    pub gpu_present: bool,
    /// How many die sensors went into `cpu_c` — a dozen or more per chip on
    /// Apple Silicon, one or two on Intel.
    pub cpu_sensor_count: u32,
    /// Mean over the CPU die sensors.
    pub cpu_c: f64,
    /// The hottest single sensor. Throttling follows this, not the mean.
    pub cpu_max_c: f64,
    pub gpu_sensor_count: u32,
    pub gpu_c: f64,
    pub fan_count: u32,
    pub fans: [Fan; 4],
}

#[derive(Clone, Default)]
pub struct Snapshot {
    pub system: SystemStats,
    pub disk: DiskStats,
    pub battery: Battery,
    pub thermals: Thermals,
    pub processes: Vec<Process>,
    pub ports: Vec<Port>,
    pub simulators: Vec<Simulator>,
    /// How long this snapshot took to collect, in milliseconds.
    pub sample_ms: f64,
    /// Unix seconds when the snapshot was taken.
    pub taken_at: u64,
}

/// Detail level for a sweep. Cheaper modes skip the expensive collectors when
/// nothing is on screen to show them.
#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum SampleMode {
    /// System CPU/memory only. No per-process work at all.
    Idle = 0,
    /// System stats plus per-process CPU/memory, but no fd or simulator sweep.
    Light = 1,
    /// Everything.
    Full = 2,
}

impl SampleMode {
    pub fn from_u8(value: u8) -> Self {
        match value {
            0 => SampleMode::Idle,
            1 => SampleMode::Light,
            _ => SampleMode::Full,
        }
    }
}
