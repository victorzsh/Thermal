//! Thermal's sampling core.
//!
//! Everything the UI needs is produced here and handed across the C ABI as a
//! single snapshot per tick. The sampling path never spawns a subprocess and
//! never parses command output — see `csrc/thermal_shim.c` for the syscalls it
//! uses instead. The one exception is [`thermal_shutdown_simulator`], which is
//! a user-initiated action, not part of any sweep.

pub mod ffi;
pub mod model;
pub mod ports;
pub mod procs;
pub mod sampler;
pub mod sim;
pub mod sys;

use std::ffi::{c_char, CStr};
use std::sync::Mutex;

use ffi::ThermalSnapshot;
use model::SampleMode;
use sampler::Sampler;

static SAMPLER: Mutex<Option<Sampler>> = Mutex::new(None);

fn with_sampler<T>(f: impl FnOnce(&mut Sampler) -> T) -> Option<T> {
    // A poisoned lock would mean a panic inside a sweep. Recover rather than
    // taking the whole app down with it.
    let mut guard = match SAMPLER.lock() {
        Ok(guard) => guard,
        Err(poisoned) => poisoned.into_inner(),
    };
    let sampler = guard.get_or_insert_with(Sampler::new);
    Some(f(sampler))
}

/// Sizes of every struct that crosses the ABI, so the Swift side can check
/// that its header still agrees with this crate.
///
/// The two descriptions of these structs are maintained by hand in two places.
/// When they drift — a field added to one and not the other — Swift reads the
/// wrong bytes at the wrong offsets and the failure is silent and arbitrary.
/// Comparing sizes at startup turns that into an immediate, named error.
#[repr(C)]
pub struct ThermalAbiSizes {
    pub snapshot: usize,
    pub system: usize,
    pub battery: usize,
    pub thermals: usize,
    pub disk: usize,
    pub process: usize,
    pub port: usize,
    pub simulator: usize,
}

/// # Safety
/// `out` must point to a writable `ThermalAbiSizes`.
#[no_mangle]
pub unsafe extern "C" fn thermal_abi_sizes(out: *mut ThermalAbiSizes) {
    if out.is_null() {
        return;
    }
    *out = ThermalAbiSizes {
        snapshot: std::mem::size_of::<ThermalSnapshot>(),
        system: std::mem::size_of::<ffi::CSystemStats>(),
        battery: std::mem::size_of::<ffi::CBattery>(),
        thermals: std::mem::size_of::<ffi::CThermals>(),
        disk: std::mem::size_of::<ffi::CDisk>(),
        process: std::mem::size_of::<ffi::CProcess>(),
        port: std::mem::size_of::<ffi::CPort>(),
        simulator: std::mem::size_of::<ffi::CSimulator>(),
    };
}

/// Warms up the sampler so the first visible tick already has a CPU baseline.
#[no_mangle]
pub extern "C" fn thermal_init() {
    with_sampler(|s| {
        s.sample(SampleMode::Light);
    });
}

/// Takes a snapshot at the given detail level (see `model::SampleMode`).
///
/// The caller owns the result and must release it with
/// [`thermal_snapshot_free`]. Returns null only if the sampler is unavailable.
#[no_mangle]
pub extern "C" fn thermal_snapshot_take(mode: u8) -> *mut ThermalSnapshot {
    match with_sampler(|s| s.sample(SampleMode::from_u8(mode))) {
        Some(snapshot) => ffi::into_c(snapshot),
        None => std::ptr::null_mut(),
    }
}

/// # Safety
/// `ptr` must be a snapshot from [`thermal_snapshot_take`], freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn thermal_snapshot_free(ptr: *mut ThermalSnapshot) {
    ffi::free_c(ptr);
}

/// Result codes for the action entry points.
pub const THERMAL_OK: i32 = 0;
pub const THERMAL_ERR_INVALID_PID: i32 = -1;
pub const THERMAL_ERR_NOT_OURS: i32 = -2;
pub const THERMAL_ERR_SIGNAL_FAILED: i32 = -3;
pub const THERMAL_ERR_NO_SIMCTL: i32 = -4;
pub const THERMAL_ERR_SIMCTL_FAILED: i32 = -5;

/// Sends `signal` to `pid`, refusing anything that is not an ordinary process
/// owned by the current user. The UI confirms before calling this; the checks
/// here exist so a UI bug cannot signal launchd or a system daemon.
#[no_mangle]
pub extern "C" fn thermal_kill(pid: i32, signal: i32) -> i32 {
    if pid <= 1 {
        return THERMAL_ERR_INVALID_PID;
    }

    let mut info = sys::ProcInfo::default();
    if unsafe { sys::thermal_proc_info(pid, &mut info) } != 0 {
        return THERMAL_ERR_INVALID_PID; // already gone
    }
    if info.uid != unsafe { libc::getuid() } {
        return THERMAL_ERR_NOT_OURS;
    }

    if unsafe { libc::kill(pid, signal) } != 0 {
        return THERMAL_ERR_SIGNAL_FAILED;
    }
    THERMAL_OK
}

/// True if the pid is still alive. Used by the UI to decide whether to offer
/// a forced kill after a SIGTERM grace period.
#[no_mangle]
pub extern "C" fn thermal_pid_alive(pid: i32) -> u8 {
    let mut info = sys::ProcInfo::default();
    u8::from(unsafe { sys::thermal_proc_info(pid, &mut info) } == 0)
}

fn simctl_path() -> Option<std::path::PathBuf> {
    let mut candidates: Vec<std::path::PathBuf> = Vec::new();
    if let Some(dir) = std::env::var_os("DEVELOPER_DIR") {
        candidates.push(std::path::PathBuf::from(dir).join("usr/bin/simctl"));
    }
    candidates.push("/Applications/Xcode.app/Contents/Developer/usr/bin/simctl".into());

    if let Some(found) = candidates.iter().find(|p| p.exists()) {
        return Some(found.clone());
    }

    // Last resort: ask xcode-select. Only reached when Xcode lives somewhere
    // non-standard, and only on an explicit user action.
    let output = std::process::Command::new("/usr/bin/xcode-select")
        .arg("-p")
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let dir = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    let path = std::path::PathBuf::from(dir).join("usr/bin/simctl");
    path.exists().then_some(path)
}

/// Shuts down a simulator device by UDID.
///
/// # Safety
/// `udid` must be a valid NUL-terminated C string.
#[no_mangle]
pub unsafe extern "C" fn thermal_shutdown_simulator(udid: *const c_char) -> i32 {
    if udid.is_null() {
        return THERMAL_ERR_INVALID_PID;
    }
    let Ok(udid) = CStr::from_ptr(udid).to_str() else {
        return THERMAL_ERR_INVALID_PID;
    };
    // Guard against anything that is not a plain UDID reaching the argv.
    if udid.len() != 36 || !udid.chars().all(|c| c.is_ascii_hexdigit() || c == '-') {
        return THERMAL_ERR_INVALID_PID;
    }

    let Some(simctl) = simctl_path() else {
        return THERMAL_ERR_NO_SIMCTL;
    };

    match std::process::Command::new(simctl)
        .args(["shutdown", udid])
        .output()
    {
        Ok(output) if output.status.success() => THERMAL_OK,
        _ => THERMAL_ERR_SIMCTL_FAILED,
    }
}

/// True when a usable `simctl` was found, so the UI can disable the shutdown
/// action instead of failing on click.
#[no_mangle]
pub extern "C" fn thermal_has_simctl() -> u8 {
    u8::from(simctl_path().is_some())
}
