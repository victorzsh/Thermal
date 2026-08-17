//! CoreSimulator devices.
//!
//! The device inventory comes from each device's `device.plist` — no `simctl`
//! subprocess is involved in sampling. Attributing running processes to a
//! device relies on the fact that a booted device's `launchd_sim` is invoked
//! with the path to that device's `launchd_bootstrap.plist`, e.g.
//!
//! ```text
//! launchd_sim /Users/me/Library/Developer/CoreSimulator/Devices/<UUID>/data/var/run/launchd_bootstrap.plist
//! ```
//!
//! Every descendant of that `launchd_sim` belongs to the device. The device's
//! own daemons live under the shared runtime root, so their paths carry no
//! UUID — the process tree is the only reliable link.

use std::collections::HashMap;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use crate::model::{Process, ProcessKind, Simulator};

/// `device.plist` state value for a booted device.
const STATE_BOOTED: i64 = 3;

const UUID_LEN: usize = 36;

pub struct SimCatalog {
    devices: Vec<DeviceMeta>,
    last_scan: Option<Instant>,
}

#[derive(Clone)]
struct DeviceMeta {
    udid: String,
    name: String,
    runtime: String,
    device_type: String,
    booted: bool,
}

impl Default for SimCatalog {
    fn default() -> Self {
        Self::new()
    }
}

impl SimCatalog {
    pub fn new() -> Self {
        Self {
            devices: Vec::new(),
            last_scan: None,
        }
    }

    /// Devices are re-read at most this often. Booting or shutting a device
    /// rewrites its plist, so this bounds how stale the `booted` flag can be.
    const RESCAN_AFTER: Duration = Duration::from_secs(2);

    fn refresh(&mut self) {
        let due = match self.last_scan {
            Some(at) => at.elapsed() >= Self::RESCAN_AFTER,
            None => true,
        };
        if !due {
            return;
        }
        self.last_scan = Some(Instant::now());
        self.devices = scan_devices();
        // Sorted here, not after `collect` has built the list: `sim_index` is
        // stamped onto each process as its device is walked, so reordering the
        // devices afterwards would leave every process pointing at the wrong
        // one. Skipping devices preserves relative order, so the simulators
        // come out name-sorted for the UI either way.
        self.devices.sort_by(|a, b| a.name.cmp(&b.name));
    }

    /// Builds the simulator list and stamps `sim_index` / `kind` onto the
    /// processes that belong to each device.
    pub fn collect(&mut self, processes: &mut [Process]) -> Vec<Simulator> {
        self.refresh();

        // launchd_sim pid -> device udid, read straight off its argv.
        let mut launchd_by_udid: HashMap<String, i32> = HashMap::new();
        for proc in processes.iter() {
            if proc.name != "launchd_sim" {
                continue;
            }
            if let Some(udid) = extract_udid(&proc.command).or_else(|| extract_udid(&proc.path)) {
                launchd_by_udid.insert(udid, proc.pid);
            }
        }

        let mut children: HashMap<i32, Vec<usize>> = HashMap::with_capacity(processes.len());
        let mut index_by_pid: HashMap<i32, usize> = HashMap::with_capacity(processes.len());
        for (index, proc) in processes.iter().enumerate() {
            children.entry(proc.ppid).or_default().push(index);
            index_by_pid.insert(proc.pid, index);
        }

        let mut sims = Vec::new();
        for meta in &self.devices {
            let launchd_pid = launchd_by_udid.get(&meta.udid).copied();
            // A device whose plist says booted but whose launchd_sim is gone is
            // mid-shutdown; show it, just with no tree attached.
            if !meta.booted && launchd_pid.is_none() {
                continue;
            }

            let sim_index = sims.len() as i32;
            let mut cpu = 0.0f32;
            let mut mem = 0u64;
            let mut count = 0u32;

            if let Some(root) = launchd_pid {
                let mut attribute = |i: usize, processes: &mut [Process]| {
                    processes[i].sim_index = sim_index;
                    processes[i].kind = ProcessKind::Simulator;
                    cpu += processes[i].cpu_percent;
                    mem += processes[i].mem_bytes;
                    count += 1;
                };

                let mut stack = Vec::new();
                if let Some(&i) = index_by_pid.get(&root) {
                    if processes[i].sim_index == -1 {
                        attribute(i, processes);
                        stack.push(root);
                    }
                }

                while let Some(pid) = stack.pop() {
                    let Some(indices) = children.get(&pid) else {
                        continue;
                    };
                    for &i in indices {
                        // Already-claimed entries also guard against a cycle
                        // formed by a recycled ppid.
                        if processes[i].sim_index != -1 {
                            continue;
                        }
                        stack.push(processes[i].pid);
                        attribute(i, processes);
                    }
                }
            }

            sims.push(Simulator {
                udid: meta.udid.clone(),
                name: meta.name.clone(),
                runtime: pretty_runtime(&meta.runtime),
                device_type: pretty_device_type(&meta.device_type),
                booted: meta.booted || launchd_pid.is_some(),
                launchd_pid: launchd_pid.unwrap_or(-1),
                cpu_percent: cpu,
                mem_bytes: mem,
                process_count: count,
            });
        }

        sims
    }

    /// Every known device, booted or not — used by the UI's device picker.
    pub fn all_device_names(&self) -> Vec<(String, String)> {
        self.devices
            .iter()
            .map(|d| (d.udid.clone(), d.name.clone()))
            .collect()
    }
}

fn devices_root() -> Option<PathBuf> {
    let home = std::env::var_os("HOME")?;
    Some(PathBuf::from(home).join("Library/Developer/CoreSimulator/Devices"))
}

fn scan_devices() -> Vec<DeviceMeta> {
    let Some(root) = devices_root() else {
        return Vec::new();
    };
    let Ok(entries) = std::fs::read_dir(&root) else {
        return Vec::new();
    };

    let mut out = Vec::new();
    for entry in entries.flatten() {
        let plist_path = entry.path().join("device.plist");
        let Ok(value) = plist::Value::from_file(&plist_path) else {
            continue;
        };
        let Some(dict) = value.as_dictionary() else {
            continue;
        };

        // Deleted devices linger on disk until CoreSimulator reaps them.
        if dict
            .get("isDeleted")
            .and_then(|v| v.as_boolean())
            .unwrap_or(false)
        {
            continue;
        }

        let udid = dict
            .get("UDID")
            .and_then(|v| v.as_string())
            .map(str::to_owned)
            .or_else(|| entry.file_name().to_str().map(str::to_owned));
        let Some(udid) = udid else { continue };

        out.push(DeviceMeta {
            udid,
            name: dict
                .get("name")
                .and_then(|v| v.as_string())
                .unwrap_or("Unknown")
                .to_owned(),
            runtime: dict
                .get("runtime")
                .and_then(|v| v.as_string())
                .unwrap_or("")
                .to_owned(),
            device_type: dict
                .get("deviceType")
                .and_then(|v| v.as_string())
                .unwrap_or("")
                .to_owned(),
            booted: dict.get("state").and_then(|v| v.as_signed_integer()) == Some(STATE_BOOTED),
        });
    }
    out
}

/// Pulls the device UUID out of a path like `.../Devices/<UUID>/data/...`.
fn extract_udid(text: &str) -> Option<String> {
    let marker = "/Devices/";
    let start = text.find(marker)? + marker.len();
    let candidate = text.get(start..start + UUID_LEN)?;
    let valid = candidate
        .chars()
        .enumerate()
        .all(|(i, c)| match i {
            8 | 13 | 18 | 23 => c == '-',
            _ => c.is_ascii_hexdigit(),
        });
    valid.then(|| candidate.to_ascii_uppercase())
}

/// `com.apple.CoreSimulator.SimRuntime.iOS-26-5` -> `iOS 26.5`
fn pretty_runtime(identifier: &str) -> String {
    let Some(tail) = identifier.rsplit('.').next() else {
        return identifier.to_owned();
    };
    let mut parts = tail.splitn(2, '-');
    let os = parts.next().unwrap_or(tail);
    match parts.next() {
        Some(version) => format!("{} {}", os, version.replace('-', ".")),
        None => os.to_owned(),
    }
}

/// `com.apple.CoreSimulator.SimDeviceType.iPhone-17` -> `iPhone 17`
fn pretty_device_type(identifier: &str) -> String {
    identifier
        .rsplit('.')
        .next()
        .unwrap_or(identifier)
        .replace('-', " ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_udid_from_launchd_argv() {
        let argv = "launchd_sim /Users/me/Library/Developer/CoreSimulator/Devices/\
                    04D753CE-262F-4B7F-A87A-0EEFB1CA28A0/data/var/run/launchd_bootstrap.plist";
        assert_eq!(
            extract_udid(argv).as_deref(),
            Some("04D753CE-262F-4B7F-A87A-0EEFB1CA28A0")
        );
    }

    #[test]
    fn rejects_non_uuid_path_segments() {
        assert_eq!(extract_udid("/Devices/not-a-uuid/data"), None);
        assert_eq!(extract_udid("/no/marker/here"), None);
    }

    #[test]
    fn formats_identifiers() {
        assert_eq!(
            pretty_runtime("com.apple.CoreSimulator.SimRuntime.iOS-26-5"),
            "iOS 26.5"
        );
        assert_eq!(
            pretty_device_type("com.apple.CoreSimulator.SimDeviceType.iPhone-17"),
            "iPhone 17"
        );
    }
}
