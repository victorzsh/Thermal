//! Orchestrates one sweep and holds the state that only makes sense across
//! sweeps (CPU counters are cumulative, so every rate is a delta).

use std::collections::HashMap;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::model::{Battery, DiskStats, Fan, Port, SampleMode, Snapshot, SystemStats, Thermals};
use crate::procs::ProcSampler;
use crate::sim::SimCatalog;
use crate::{ports, sys};

/// Scanning every process's file-descriptor table is the most expensive part of
/// a full sweep — two syscalls per process, ~800 processes. Listening sockets
/// change far more slowly than CPU does, so they are refreshed on their own,
/// slower cadence and reused in between.
const PORT_RESCAN_AFTER: Duration = Duration::from_secs(2);

/// Charge moves in minutes and cycle count in days, so the IOKit registry is
/// read on its own slow cadence. Every sweep still carries the cached copy, so
/// the battery figures are live in the UI without being re-read 60x a minute.
const BATTERY_RESCAN_AFTER: Duration = Duration::from_secs(15);

/// Free space moves in minutes, not seconds, and `getattrlist` on the volume is
/// the one call in a sweep that can touch the disk. Sampling it every tick would
/// add more cost than the number it produces is worth.
const DISK_RESCAN_AFTER: Duration = Duration::from_secs(10);

/// Every SMC key is a round trip to a real microcontroller, at ~0.2 ms each,
/// and a chip carries a die sensor per core — so a full reading costs more than
/// the rest of a sweep put together. The die's own thermal mass is what makes
/// that affordable: it takes seconds to move a degree, so reading it on every
/// tick would spend the most expensive part of a sweep redrawing one figure.
const THERMALS_RESCAN_AFTER: Duration = Duration::from_secs(3);

pub struct Sampler {
    procs: ProcSampler,
    sims: SimCatalog,
    prev_cpu: Option<CpuTicks>,
    cached_ports: Vec<Port>,
    ports_scanned_at: Option<Instant>,
    cached_disk: DiskStats,
    disk_scanned_at: Option<Instant>,
    cached_battery: Battery,
    battery_scanned_at: Option<Instant>,
    cached_thermals: Thermals,
    thermals_scanned_at: Option<Instant>,
}

#[derive(Clone, Copy)]
struct CpuTicks {
    user: u64,
    system: u64,
    idle: u64,
    nice: u64,
}

impl CpuTicks {
    fn total(&self) -> u64 {
        self.user + self.system + self.idle + self.nice
    }
}

impl Default for Sampler {
    fn default() -> Self {
        Self::new()
    }
}

impl Sampler {
    pub fn new() -> Self {
        Self {
            procs: ProcSampler::new(),
            sims: SimCatalog::new(),
            prev_cpu: None,
            cached_ports: Vec::new(),
            ports_scanned_at: None,
            cached_disk: DiskStats::default(),
            disk_scanned_at: None,
            cached_battery: Battery::default(),
            battery_scanned_at: None,
            cached_thermals: Thermals::default(),
            thermals_scanned_at: None,
        }
    }

    pub fn sample(&mut self, mode: SampleMode) -> Snapshot {
        let started = Instant::now();
        let system = self.system_stats();

        let mut snapshot = Snapshot {
            system,
            disk: self.disk_stats(),
            battery: self.battery(),
            // Only in Full mode: nothing is on screen otherwise to show a
            // temperature — the menu bar carries CPU and memory alone — and the
            // first reading has to enumerate the SMC's key table, which is the
            // one thing in a sweep that costs tens of milliseconds. Leaving it
            // to a Full sweep keeps it off the launch path, which warms the
            // sampler up on the main thread.
            thermals: if mode == SampleMode::Full {
                self.thermals()
            } else {
                self.cached_thermals
            },
            taken_at: SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|d| d.as_secs())
                .unwrap_or(0),
            ..Snapshot::default()
        };

        if mode != SampleMode::Idle {
            // argv resolution is cached per pid, but the first sweep after a
            // process appears is the expensive one, so skip it in Light mode.
            let want_command = mode == SampleMode::Full;
            snapshot.processes = self.procs.sample(want_command);
        }

        if mode == SampleMode::Full {
            snapshot.simulators = self.sims.collect(&mut snapshot.processes);
            snapshot.ports = self.ports(&snapshot.processes);
        }

        snapshot.sample_ms = started.elapsed().as_secs_f64() * 1000.0;
        snapshot
    }

    /// Returns the current listening sockets, rescanning only when the cache
    /// has aged out. Reused entries still get their `process_index` re-resolved
    /// against this sweep's process list, and entries whose owner has exited
    /// are dropped — a stale index would point the UI at the wrong process.
    fn ports(&mut self, processes: &[crate::model::Process]) -> Vec<Port> {
        let due = match self.ports_scanned_at {
            Some(at) => at.elapsed() >= PORT_RESCAN_AFTER,
            None => true,
        };

        if due {
            self.cached_ports = ports::collect(processes);
            self.ports_scanned_at = Some(Instant::now());
            return self.cached_ports.clone();
        }

        let index_by_pid: HashMap<i32, usize> = processes
            .iter()
            .enumerate()
            .map(|(index, proc)| (proc.pid, index))
            .collect();

        self.cached_ports
            .iter()
            .filter_map(|port| {
                let index = index_by_pid.get(&port.pid)?;
                let mut port = port.clone();
                port.process_index = *index as i32;
                Some(port)
            })
            .collect()
    }

    /// Boot volume capacity, refreshed on its own slow cadence. The cached copy
    /// is handed out in between, so even an idle sweep carries a disk figure.
    fn disk_stats(&mut self) -> DiskStats {
        let due = match self.disk_scanned_at {
            Some(at) => at.elapsed() >= DISK_RESCAN_AFTER,
            None => true,
        };
        if !due {
            return self.cached_disk.clone();
        }

        let mut raw = sys::DiskInfo::default();
        if unsafe { sys::thermal_disk_info(&mut raw) } == 0 {
            self.cached_disk = DiskStats {
                name: sys::cstr_to_string(&raw.name),
                total: raw.total_bytes,
                available: raw.available_bytes,
                // Against `available`, not `free`: the blocks the kernel holds
                // back for root are not space the user can spend, so counting
                // them as free would overstate what is left by several GB.
                used: raw.total_bytes.saturating_sub(raw.available_bytes),
            };
        }
        self.disk_scanned_at = Some(Instant::now());
        self.cached_disk.clone()
    }

    /// Battery, refreshed on its own slow cadence. Like the disk, the cached
    /// copy is handed out in between so even an idle sweep carries it.
    fn battery(&mut self) -> Battery {
        let due = match self.battery_scanned_at {
            Some(at) => at.elapsed() >= BATTERY_RESCAN_AFTER,
            None => true,
        };
        if !due {
            return self.cached_battery;
        }

        let mut raw = sys::BatteryInfo::default();
        if unsafe { sys::thermal_battery_info(&mut raw) } == 0 {
            self.cached_battery = Battery {
                present: raw.present != 0,
                charging: raw.charging != 0,
                external_connected: raw.external_connected != 0,
                fully_charged: raw.fully_charged != 0,
                service_recommended: raw.service_recommended != 0,
                cycle_count: raw.cycle_count,
                design_capacity_mah: raw.design_capacity_mah,
                full_charge_capacity_mah: raw.full_charge_capacity_mah,
                current_capacity_mah: raw.current_capacity_mah,
                charge_percent: raw.charge_percent,
                health_percent: raw.health_percent,
                temperature_c: raw.temperature_c,
                minutes_remaining: raw.minutes_remaining,
            };
        }
        self.battery_scanned_at = Some(Instant::now());
        self.cached_battery
    }

    /// Die temperatures and fans, on their own cadence like the battery.
    fn thermals(&mut self) -> Thermals {
        let due = match self.thermals_scanned_at {
            Some(at) => at.elapsed() >= THERMALS_RESCAN_AFTER,
            None => true,
        };
        if !due {
            return self.cached_thermals;
        }

        let mut raw = sys::ThermalsInfo::default();
        if unsafe { sys::thermal_thermals(&mut raw) } == 0 {
            let mut fans = [Fan::default(); 4];
            for (index, fan) in fans.iter_mut().enumerate() {
                *fan = Fan {
                    rpm: raw.fan_rpm[index],
                    max_rpm: raw.fan_max_rpm[index],
                };
            }
            self.cached_thermals = Thermals {
                available: raw.available != 0,
                gpu_present: raw.gpu_present != 0,
                cpu_sensor_count: raw.cpu_sensor_count,
                cpu_c: raw.cpu_c,
                cpu_max_c: raw.cpu_max_c,
                gpu_sensor_count: raw.gpu_sensor_count,
                gpu_c: raw.gpu_c,
                fan_count: raw.fan_count.min(4),
                fans,
            };
        }
        self.thermals_scanned_at = Some(Instant::now());
        self.cached_thermals
    }

    fn system_stats(&mut self) -> SystemStats {
        let mut raw = sys::SysInfo::default();
        if unsafe { sys::thermal_system_info(&mut raw) } != 0 {
            return SystemStats::default();
        }

        let ticks = CpuTicks {
            user: raw.cpu_ticks_user,
            system: raw.cpu_ticks_system,
            idle: raw.cpu_ticks_idle,
            nice: raw.cpu_ticks_nice,
        };

        // The first sweep has no baseline, so CPU reads as idle rather than as
        // an average since boot (which is what the raw counters would give).
        let (cpu_user, cpu_system, cpu_idle) = match self.prev_cpu {
            Some(prev) if ticks.total() > prev.total() => {
                let span = (ticks.total() - prev.total()) as f32;
                (
                    ((ticks.user - prev.user) + (ticks.nice - prev.nice)) as f32 / span * 100.0,
                    (ticks.system - prev.system) as f32 / span * 100.0,
                    (ticks.idle - prev.idle) as f32 / span * 100.0,
                )
            }
            _ => (0.0, 0.0, 100.0),
        };
        self.prev_cpu = Some(ticks);

        // Matches Activity Monitor's "Memory Used": everything except the
        // reclaimable file cache.
        let cached = raw.mem_inactive;
        let used = raw
            .mem_total
            .saturating_sub(raw.mem_free)
            .saturating_sub(cached);

        SystemStats {
            cpu_user,
            cpu_system,
            cpu_idle,
            mem_total: raw.mem_total,
            mem_used: used,
            mem_wired: raw.mem_wired,
            mem_compressed: raw.mem_compressed,
            mem_cached: cached,
            swap_total: raw.swap_total,
            swap_used: raw.swap_used,
            cpu_count: raw.cpu_count,
            load_avg: raw.load_avg,
            uptime_sec: raw.uptime_sec,
            boot_sec: raw.boot_sec,
        }
    }

    pub fn simulator_names(&self) -> Vec<(String, String)> {
        self.sims.all_device_names()
    }
}
