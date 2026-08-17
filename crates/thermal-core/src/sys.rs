//! Rust view of the C shim in `csrc/thermal_shim.c`.
//!
//! These structs mirror `thermal_shim.h` field for field. They are made of
//! fixed-width scalars and `char` arrays only, so the mirroring is mechanical —
//! everything with a fragile layout (kernel structs, unions) stays on the C side.

pub const NAME_MAX: usize = 64;
pub const ADDR_MAX: usize = 46;
pub const VOLNAME_MAX: usize = 64;
pub const FAN_MAX: usize = 4;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct ProcInfo {
    pub pid: i32,
    pub ppid: i32,
    pub uid: u32,
    pub rss_bytes: u64,
    pub footprint_bytes: u64,
    pub vsz_bytes: u64,
    pub cpu_ns: u64,
    pub start_sec: u64,
    pub thread_count: i32,
    pub status: u32,
    pub restricted: u8,
    pub name: [libc::c_char; NAME_MAX],
}

// `[c_char; 64]` has no blanket `Default`, so both of these are written out.
impl Default for ProcInfo {
    fn default() -> Self {
        Self {
            pid: 0,
            ppid: 0,
            uid: 0,
            rss_bytes: 0,
            footprint_bytes: 0,
            vsz_bytes: 0,
            cpu_ns: 0,
            start_sec: 0,
            thread_count: 0,
            status: 0,
            restricted: 0,
            name: [0; NAME_MAX],
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct SocketInfo {
    pub port: u16,
    pub proto: u8,
    pub family: u8,
    pub loopback: u8,
    pub wildcard: u8,
    pub addr: [libc::c_char; ADDR_MAX],
}

impl Default for SocketInfo {
    fn default() -> Self {
        Self {
            port: 0,
            proto: 0,
            family: 0,
            loopback: 0,
            wildcard: 0,
            addr: [0; ADDR_MAX],
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SysInfo {
    pub mem_total: u64,
    pub mem_free: u64,
    pub mem_active: u64,
    pub mem_inactive: u64,
    pub mem_wired: u64,
    pub mem_compressed: u64,
    pub swap_total: u64,
    pub swap_used: u64,
    pub cpu_ticks_user: u64,
    pub cpu_ticks_system: u64,
    pub cpu_ticks_idle: u64,
    pub cpu_ticks_nice: u64,
    pub cpu_count: u32,
    pub load_avg: [f64; 3],
    pub uptime_sec: u64,
    pub boot_sec: u64,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct BatteryInfo {
    pub present: u8,
    pub charging: u8,
    pub external_connected: u8,
    pub fully_charged: u8,
    pub service_recommended: u8,
    pub cycle_count: u32,
    pub design_capacity_mah: u32,
    pub full_charge_capacity_mah: u32,
    pub current_capacity_mah: u32,
    pub charge_percent: f64,
    pub health_percent: f64,
    pub temperature_c: f64,
    pub minutes_remaining: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct ThermalsInfo {
    pub available: u8,
    pub gpu_present: u8,
    pub cpu_sensor_count: u32,
    pub cpu_c: f64,
    pub cpu_max_c: f64,
    pub gpu_sensor_count: u32,
    pub gpu_c: f64,
    pub fan_count: u32,
    pub fan_rpm: [f64; FAN_MAX],
    pub fan_max_rpm: [f64; FAN_MAX],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct DiskInfo {
    pub total_bytes: u64,
    pub free_bytes: u64,
    pub available_bytes: u64,
    pub name: [libc::c_char; VOLNAME_MAX],
}

impl Default for DiskInfo {
    fn default() -> Self {
        Self {
            total_bytes: 0,
            free_bytes: 0,
            available_bytes: 0,
            name: [0; VOLNAME_MAX],
        }
    }
}

extern "C" {
    pub fn thermal_list_procs(out: *mut ProcInfo, max_count: libc::c_int) -> libc::c_int;
    pub fn thermal_proc_info(pid: i32, out: *mut ProcInfo) -> libc::c_int;
    pub fn thermal_proc_path(
        pid: i32,
        out: *mut libc::c_char,
        out_len: libc::c_int,
    ) -> libc::c_int;
    pub fn thermal_list_listening_sockets(
        pid: i32,
        out: *mut SocketInfo,
        max_count: libc::c_int,
    ) -> libc::c_int;
    pub fn thermal_system_info(out: *mut SysInfo) -> libc::c_int;
    pub fn thermal_disk_info(out: *mut DiskInfo) -> libc::c_int;
    pub fn thermal_battery_info(out: *mut BatteryInfo) -> libc::c_int;
    pub fn thermal_thermals(out: *mut ThermalsInfo) -> libc::c_int;
}

/// Reads a NUL-terminated C string out of a fixed-size buffer.
pub fn cstr_to_string(buf: &[libc::c_char]) -> String {
    let bytes: Vec<u8> = buf
        .iter()
        .take_while(|&&c| c != 0)
        .map(|&c| c as u8)
        .collect();
    String::from_utf8_lossy(&bytes).into_owned()
}
