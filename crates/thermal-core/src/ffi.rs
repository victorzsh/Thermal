//! C-compatible view of a [`Snapshot`], plus the ownership dance that lets
//! Swift hold borrowed pointers into Rust-allocated memory.
//!
//! A snapshot is handed over as a single `ThermalSnapshot`. Its array and
//! string pointers stay valid until `thermal_snapshot_free` is called; the
//! backing `Owner` box (reachable only through the opaque `_owner` field)
//! keeps every allocation alive until then.

use std::ffi::{c_char, c_void, CString};

use crate::model::Snapshot;

#[repr(C)]
pub struct CSystemStats {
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
    pub load_avg_1: f64,
    pub load_avg_5: f64,
    pub load_avg_15: f64,
    pub uptime_sec: u64,
    pub boot_sec: u64,
}

#[repr(C)]
pub struct CBattery {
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
pub struct CThermals {
    pub available: u8,
    pub gpu_present: u8,
    pub cpu_sensor_count: u32,
    pub cpu_c: f64,
    pub cpu_max_c: f64,
    pub gpu_sensor_count: u32,
    pub gpu_c: f64,
    pub fan_count: u32,
    pub fan_rpm: [f64; 4],
    pub fan_max_rpm: [f64; 4],
}

#[repr(C)]
pub struct CDisk {
    pub name: *const c_char,
    pub total: u64,
    pub available: u64,
    pub used: u64,
}

#[repr(C)]
pub struct CProcess {
    pub pid: i32,
    pub ppid: i32,
    pub uid: u32,
    pub name: *const c_char,
    pub path: *const c_char,
    pub command: *const c_char,
    pub cpu_percent: f32,
    pub cpu_total_ns: u64,
    pub mem_bytes: u64,
    pub thread_count: i32,
    pub start_sec: u64,
    pub kind: u8,
    pub killable: u8,
    pub restricted: u8,
    pub sim_index: i32,
}

#[repr(C)]
pub struct CPort {
    pub port: u16,
    pub proto: u8,
    pub family: u8,
    pub loopback: u8,
    pub wildcard: u8,
    pub pid: i32,
    pub process_index: i32,
    pub addr: *const c_char,
}

#[repr(C)]
pub struct CSimulator {
    pub udid: *const c_char,
    pub name: *const c_char,
    pub runtime: *const c_char,
    pub device_type: *const c_char,
    pub booted: u8,
    pub launchd_pid: i32,
    pub cpu_percent: f32,
    pub mem_bytes: u64,
    pub process_count: u32,
}

#[repr(C)]
pub struct ThermalSnapshot {
    pub system: CSystemStats,
    pub disk: CDisk,
    pub battery: CBattery,
    pub thermals: CThermals,
    pub processes: *const CProcess,
    pub process_count: usize,
    pub ports: *const CPort,
    pub port_count: usize,
    pub simulators: *const CSimulator,
    pub simulator_count: usize,
    pub sample_ms: f64,
    pub taken_at: u64,
    /// Opaque to callers. Freeing the snapshot goes through this.
    _owner: *mut c_void,
}

/// Owns every allocation the snapshot's pointers refer to.
struct Owner {
    processes: Vec<CProcess>,
    ports: Vec<CPort>,
    simulators: Vec<CSimulator>,
    strings: Vec<CString>,
}

impl Owner {
    /// Interns a string and returns a pointer that stays valid for the
    /// lifetime of this owner. Interior NULs (which cannot appear in a real
    /// path or argv) degrade to an empty string rather than failing the sweep.
    fn intern(&mut self, value: &str) -> *const c_char {
        let owned = CString::new(value).unwrap_or_else(|_| CString::default());
        let ptr = owned.as_ptr();
        self.strings.push(owned);
        ptr
    }
}

pub fn into_c(snapshot: Snapshot) -> *mut ThermalSnapshot {
    let total_strings =
        snapshot.processes.len() * 3 + snapshot.ports.len() + snapshot.simulators.len() * 4 + 1;
    let mut owner = Box::new(Owner {
        processes: Vec::with_capacity(snapshot.processes.len()),
        ports: Vec::with_capacity(snapshot.ports.len()),
        simulators: Vec::with_capacity(snapshot.simulators.len()),
        // Reserving up front matters: a reallocation of `strings` would not
        // invalidate the CString buffers (they are separately heap-allocated),
        // but it keeps the sweep free of incremental growth.
        strings: Vec::with_capacity(total_strings),
    });

    for p in &snapshot.processes {
        let name = owner.intern(&p.name);
        let path = owner.intern(&p.path);
        let command = owner.intern(&p.command);
        owner.processes.push(CProcess {
            pid: p.pid,
            ppid: p.ppid,
            uid: p.uid,
            name,
            path,
            command,
            cpu_percent: p.cpu_percent,
            cpu_total_ns: p.cpu_total_ns,
            mem_bytes: p.mem_bytes,
            thread_count: p.thread_count,
            start_sec: p.start_sec,
            kind: p.kind as u8,
            killable: p.killable as u8,
            restricted: p.restricted as u8,
            sim_index: p.sim_index,
        });
    }

    for p in &snapshot.ports {
        let addr = owner.intern(&p.addr);
        owner.ports.push(CPort {
            port: p.port,
            proto: p.proto as u8,
            family: p.family,
            loopback: p.loopback as u8,
            wildcard: p.wildcard as u8,
            pid: p.pid,
            process_index: p.process_index,
            addr,
        });
    }

    for s in &snapshot.simulators {
        let udid = owner.intern(&s.udid);
        let name = owner.intern(&s.name);
        let runtime = owner.intern(&s.runtime);
        let device_type = owner.intern(&s.device_type);
        owner.simulators.push(CSimulator {
            udid,
            name,
            runtime,
            device_type,
            booted: s.booted as u8,
            launchd_pid: s.launchd_pid,
            cpu_percent: s.cpu_percent,
            mem_bytes: s.mem_bytes,
            process_count: s.process_count,
        });
    }

    let disk_name = owner.intern(&snapshot.disk.name);

    let out = Box::new(ThermalSnapshot {
        system: CSystemStats {
            cpu_user: snapshot.system.cpu_user,
            cpu_system: snapshot.system.cpu_system,
            cpu_idle: snapshot.system.cpu_idle,
            mem_total: snapshot.system.mem_total,
            mem_used: snapshot.system.mem_used,
            mem_wired: snapshot.system.mem_wired,
            mem_compressed: snapshot.system.mem_compressed,
            mem_cached: snapshot.system.mem_cached,
            swap_total: snapshot.system.swap_total,
            swap_used: snapshot.system.swap_used,
            cpu_count: snapshot.system.cpu_count,
            load_avg_1: snapshot.system.load_avg[0],
            load_avg_5: snapshot.system.load_avg[1],
            load_avg_15: snapshot.system.load_avg[2],
            uptime_sec: snapshot.system.uptime_sec,
            boot_sec: snapshot.system.boot_sec,
        },
        battery: CBattery {
            present: snapshot.battery.present as u8,
            charging: snapshot.battery.charging as u8,
            external_connected: snapshot.battery.external_connected as u8,
            fully_charged: snapshot.battery.fully_charged as u8,
            service_recommended: snapshot.battery.service_recommended as u8,
            cycle_count: snapshot.battery.cycle_count,
            design_capacity_mah: snapshot.battery.design_capacity_mah,
            full_charge_capacity_mah: snapshot.battery.full_charge_capacity_mah,
            current_capacity_mah: snapshot.battery.current_capacity_mah,
            charge_percent: snapshot.battery.charge_percent,
            health_percent: snapshot.battery.health_percent,
            temperature_c: snapshot.battery.temperature_c,
            minutes_remaining: snapshot.battery.minutes_remaining,
        },
        thermals: CThermals {
            available: snapshot.thermals.available as u8,
            gpu_present: snapshot.thermals.gpu_present as u8,
            cpu_sensor_count: snapshot.thermals.cpu_sensor_count,
            cpu_c: snapshot.thermals.cpu_c,
            cpu_max_c: snapshot.thermals.cpu_max_c,
            gpu_sensor_count: snapshot.thermals.gpu_sensor_count,
            gpu_c: snapshot.thermals.gpu_c,
            fan_count: snapshot.thermals.fan_count,
            fan_rpm: [
                snapshot.thermals.fans[0].rpm,
                snapshot.thermals.fans[1].rpm,
                snapshot.thermals.fans[2].rpm,
                snapshot.thermals.fans[3].rpm,
            ],
            fan_max_rpm: [
                snapshot.thermals.fans[0].max_rpm,
                snapshot.thermals.fans[1].max_rpm,
                snapshot.thermals.fans[2].max_rpm,
                snapshot.thermals.fans[3].max_rpm,
            ],
        },
        disk: CDisk {
            name: disk_name,
            total: snapshot.disk.total,
            available: snapshot.disk.available,
            used: snapshot.disk.used,
        },
        processes: owner.processes.as_ptr(),
        process_count: owner.processes.len(),
        ports: owner.ports.as_ptr(),
        port_count: owner.ports.len(),
        simulators: owner.simulators.as_ptr(),
        simulator_count: owner.simulators.len(),
        sample_ms: snapshot.sample_ms,
        taken_at: snapshot.taken_at,
        _owner: Box::into_raw(owner) as *mut c_void,
    });

    Box::into_raw(out)
}

/// # Safety
/// `ptr` must have come from [`into_c`] and must not have been freed already.
pub unsafe fn free_c(ptr: *mut ThermalSnapshot) {
    if ptr.is_null() {
        return;
    }
    let snapshot = Box::from_raw(ptr);
    if !snapshot._owner.is_null() {
        drop(Box::from_raw(snapshot._owner as *mut Owner));
    }
}
