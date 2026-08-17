//! Per-process sampling via `libproc`, with CPU computed as a delta between
//! sweeps. No child processes are ever spawned here.

use std::collections::HashMap;
use std::time::Instant;

use crate::model::{Process, ProcessKind};
use crate::sys;

const MAX_PIDS: usize = 8192;

/// Enough to hold `MAXPATHLEN`.
const PATH_BUF: usize = 4096;

/// Executable basenames that identify a development tool. Matched against the
/// process name first, then against argv when the binary itself is a runtime
/// (`node`, `python3`, `java`) whose name says nothing about the workload.
const DEV_BINARIES: &[&str] = &[
    "node", "deno", "bun", "esbuild", "rollup", "turbo", "watchman", "nodemon", "tsserver",
    "tsc", "ruby", "rails", "puma", "unicorn", "php", "php-fpm", "python", "python3",
    "gunicorn", "uvicorn", "flask", "django", "java", "gradle", "kotlin", "mvn", "maven",
    "dotnet", "go", "air", "cargo", "rustc", "rust-analyzer", "swift-frontend", "sourcekit-lsp",
    "docker", "dockerd", "com.docker.backend", "containerd", "colima", "qemu-system-aarch64",
    "postgres", "mysqld", "mariadbd", "redis-server", "mongod", "memcached", "elasticsearch",
    "ngrok", "caddy", "nginx", "httpd", "webpack", "vite", "next-server", "metro",
    "react-native", "flutter", "dart", "expo", "ng", "storybook", "jest", "vitest",
];

/// argv fragments that mark a generic runtime as a dev server. These are
/// matched as substrings, so each one has to be specific enough that it cannot
/// appear inside an unrelated framework path — `serve` would match
/// `SpeechSynthesisServer`, for instance, so the marker is `dev-server`.
const DEV_ARG_MARKERS: &[&str] = &[
    "vite", "next dev", "next-server", "webpack", "nodemon", "react-scripts", "nuxt",
    "remix", "astro", "sveltekit", "metro", "expo", "storybook", "jest", "vitest",
    "gradle", "spring-boot", "manage.py runserver", "rails server", "dev-server",
    "npm run", "pnpm run", "yarn dev", "bun run", "--watch",
];

/// Directory prefixes that hold Apple's own binaries. A process living here is
/// part of macOS, never the user's dev stack, no matter what its argv says.
const SYSTEM_PREFIXES: &[&str] = &[
    "/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/",
];

#[derive(Clone, Copy)]
struct CpuSample {
    cpu_ns: u64,
    at: Instant,
    start_sec: u64,
}

/// Keyed by pid; `start_sec` guards against a recycled pid inheriting the
/// previous occupant's CPU counter (which would show up as a huge spike).
#[derive(Default)]
pub struct ProcSampler {
    cpu_history: HashMap<i32, CpuSample>,
    /// Path and argv are stable for a process's lifetime, so they are fetched
    /// once. `KERN_PROCARGS2` in particular is the most expensive call here.
    meta_cache: HashMap<i32, ProcMeta>,
    proc_buf: Vec<sys::ProcInfo>,
    /// `KERN_PROCARGS2` wants a `KERN_ARGMAX`-sized buffer (1 MB on macOS).
    /// Allocating that per process would dominate a cold sweep, so one buffer
    /// is reused for every call.
    arg_buf: Vec<u8>,
}

#[derive(Clone)]
struct ProcMeta {
    start_sec: u64,
    path: String,
    command: String,
    /// Whether argv was attempted. Processes we cannot read (another user's,
    /// or a system binary) stay unresolved, and retrying every sweep would
    /// burn a syscall per process forever.
    command_resolved: bool,
}

impl ProcMeta {
    fn unavailable(start_sec: u64) -> Self {
        Self {
            start_sec,
            path: String::new(),
            command: String::new(),
            command_resolved: true,
        }
    }
}

impl ProcSampler {
    pub fn new() -> Self {
        Self {
            cpu_history: HashMap::with_capacity(1024),
            meta_cache: HashMap::with_capacity(1024),
            proc_buf: vec![sys::ProcInfo::default(); MAX_PIDS],
            arg_buf: vec![0u8; argmax()],
        }
    }

    /// Sweeps every visible process. `want_command` controls whether argv is
    /// resolved for processes we have not seen before.
    pub fn sample(&mut self, want_command: bool) -> Vec<Process> {
        let now = Instant::now();
        let our_uid = unsafe { libc::getuid() };

        // Moved out so the rest of the sweep can take `&mut self` freely; it is
        // put back before returning, keeping the allocation across sweeps.
        let mut proc_buf = std::mem::take(&mut self.proc_buf);
        let count = unsafe {
            sys::thermal_list_procs(proc_buf.as_mut_ptr(), proc_buf.len() as libc::c_int)
        };
        if count <= 0 {
            self.proc_buf = proc_buf;
            return Vec::new();
        }
        let entries = &proc_buf[..count as usize];

        let mut out = Vec::with_capacity(entries.len());
        let mut seen: HashMap<i32, CpuSample> = HashMap::with_capacity(entries.len());

        for info in entries {
            let info = *info;
            let pid = info.pid;
            if pid <= 0 {
                continue;
            }

            let name = sys::cstr_to_string(&info.name);
            let cpu_percent = self.cpu_delta(pid, info.start_sec, info.cpu_ns, now);
            seen.insert(
                pid,
                CpuSample {
                    cpu_ns: info.cpu_ns,
                    at: now,
                    start_sec: info.start_sec,
                },
            );

            // `proc_pidpath` and `KERN_PROCARGS2` are both denied for processes
            // we do not own, so there is nothing to gain by asking.
            let restricted = info.restricted != 0;
            let meta = if restricted {
                ProcMeta::unavailable(info.start_sec)
            } else {
                self.meta_for(pid, info.start_sec, want_command)
            };
            let kind = classify(&name, &meta.path, &meta.command);

            out.push(Process {
                pid,
                ppid: info.ppid,
                uid: info.uid,
                name,
                path: meta.path,
                command: meta.command,
                cpu_percent,
                cpu_total_ns: info.cpu_ns,
                mem_bytes: info.footprint_bytes,
                thread_count: info.thread_count,
                start_sec: info.start_sec,
                kind,
                sim_index: -1,
                killable: info.uid == our_uid && pid > 1,
                restricted,
            });
        }

        // Drop bookkeeping for processes that are gone, so neither map grows
        // without bound over a long session.
        let Self {
            cpu_history,
            meta_cache,
            ..
        } = self;
        *cpu_history = seen;
        meta_cache.retain(|pid, _| cpu_history.contains_key(pid));

        self.proc_buf = proc_buf;
        out
    }

    fn cpu_delta(&self, pid: i32, start_sec: u64, cpu_ns: u64, now: Instant) -> f32 {
        let Some(prev) = self.cpu_history.get(&pid) else {
            return 0.0; // first sighting: no interval to divide by yet
        };
        if prev.start_sec != start_sec || cpu_ns < prev.cpu_ns {
            return 0.0; // recycled pid
        }
        let elapsed_ns = now.duration_since(prev.at).as_nanos() as f64;
        if elapsed_ns <= 0.0 {
            return 0.0;
        }
        let used_ns = (cpu_ns - prev.cpu_ns) as f64;
        // Percent of a single core, matching how `top` and Activity Monitor
        // report it: a process using two cores fully reads as 200%.
        ((used_ns / elapsed_ns) * 100.0) as f32
    }

    fn meta_for(&mut self, pid: i32, start_sec: u64, want_command: bool) -> ProcMeta {
        if let Some(cached) = self.meta_cache.get(&pid) {
            if cached.start_sec == start_sec && (!want_command || cached.command_resolved) {
                return cached.clone();
            }
        }

        let path = proc_path(pid);
        let command = if want_command {
            proc_args(pid, &mut self.arg_buf).unwrap_or_else(|| path.clone())
        } else {
            String::new()
        };

        let meta = ProcMeta {
            start_sec,
            path,
            command,
            command_resolved: want_command,
        };
        self.meta_cache.insert(pid, meta.clone());
        meta
    }
}

fn argmax() -> usize {
    let mut value: libc::c_int = 0;
    let mut size = std::mem::size_of::<libc::c_int>();
    let mut mib = [libc::CTL_KERN, libc::KERN_ARGMAX];
    let rc = unsafe {
        libc::sysctl(
            mib.as_mut_ptr(),
            2,
            &mut value as *mut _ as *mut libc::c_void,
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc == 0 && value > 0 {
        value as usize
    } else {
        1 << 20
    }
}

fn proc_path(pid: i32) -> String {
    let mut buf = vec![0 as libc::c_char; PATH_BUF];
    let n = unsafe { sys::thermal_proc_path(pid, buf.as_mut_ptr(), PATH_BUF as libc::c_int) };
    if n <= 0 {
        return String::new();
    }
    sys::cstr_to_string(&buf)
}

/// Reads the full argument vector via `KERN_PROCARGS2`.
///
/// Layout: `int argc`, the executable path, NUL padding, then `argc`
/// NUL-separated arguments, then the environment (which we stop before).
fn proc_args(pid: i32, buf: &mut [u8]) -> Option<String> {
    let mut len = buf.len();
    let mut mib = [libc::CTL_KERN, libc::KERN_PROCARGS2, pid];
    let rc = unsafe {
        libc::sysctl(
            mib.as_mut_ptr(),
            3,
            buf.as_mut_ptr() as *mut libc::c_void,
            &mut len,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc != 0 || len < std::mem::size_of::<libc::c_int>() {
        return None; // EINVAL for processes we cannot read
    }
    // `len` is how much the kernel actually wrote; the rest of the shared
    // buffer still holds the previous process's argv.
    let buf = &buf[..len];

    let argc = i32::from_ne_bytes(buf[0..4].try_into().ok()?);
    if argc <= 0 {
        return None;
    }

    let mut pos = 4;
    // Skip the executable path and the NUL padding that follows it.
    while pos < buf.len() && buf[pos] != 0 {
        pos += 1;
    }
    while pos < buf.len() && buf[pos] == 0 {
        pos += 1;
    }

    let mut args: Vec<String> = Vec::with_capacity(argc as usize);
    for _ in 0..argc {
        if pos >= buf.len() {
            break;
        }
        let start = pos;
        while pos < buf.len() && buf[pos] != 0 {
            pos += 1;
        }
        args.push(String::from_utf8_lossy(&buf[start..pos]).into_owned());
        pos += 1;
    }

    if args.is_empty() {
        None
    } else {
        Some(args.join(" "))
    }
}

fn basename(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

pub fn classify(name: &str, path: &str, command: &str) -> ProcessKind {
    // Apps installed into a device live under its Devices/<UUID> directory;
    // the runtime's own daemons (SpringBoard and ~270 others) live in the
    // shared runtime root instead, so both paths mean "inside a simulator".
    if path.contains("/CoreSimulator/Devices/")
        || path.contains("/CoreSimulator/Volumes/")
        || path.contains("/CoreSimulator/Profiles/Runtimes/")
    {
        return ProcessKind::Simulator;
    }
    // Host-side machinery that runs simulators without being inside one.
    if path.contains("/CoreSimulator.framework/")
        || name == "Simulator"
        || name == "SimulatorTrampoline"
        || name.starts_with("com.apple.CoreSimulator")
    {
        return ProcessKind::SimulatorHost;
    }

    if SYSTEM_PREFIXES.iter().any(|prefix| path.starts_with(prefix)) {
        return ProcessKind::Other;
    }

    let exe = basename(path);
    let lname = name.to_ascii_lowercase();
    let lexe = exe.to_ascii_lowercase();
    if DEV_BINARIES.iter().any(|b| *b == lname || *b == lexe) {
        return ProcessKind::Dev;
    }

    if !command.is_empty() {
        let lcmd = command.to_ascii_lowercase();
        if DEV_ARG_MARKERS.iter().any(|m| lcmd.contains(m)) {
            return ProcessKind::Dev;
        }
    }

    ProcessKind::Other
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn system_binaries_are_never_dev() {
        // These all tripped the old `serve` / `--watch` markers.
        let cases = [
            ("BTLEServerAgent", "/usr/sbin/BTLEServerAgent", ""),
            (
                "SpeechSynthesisServer",
                "/System/Library/Frameworks/ApplicationServices.framework/SpeechSynthesisServer",
                "",
            ),
            (
                "ContinuityCaptureAgent",
                "/usr/libexec/ContinuityCaptureAgent",
                "/usr/libexec/ContinuityCaptureAgent server",
            ),
        ];
        for (name, path, command) in cases {
            assert!(
                classify(name, path, command) == ProcessKind::Other,
                "{name} should not be classified as a dev process"
            );
        }
    }

    #[test]
    fn recognises_dev_tools() {
        assert!(classify("node", "/opt/homebrew/bin/node", "node server.js") == ProcessKind::Dev);
        assert!(
            classify("node", "/opt/homebrew/bin/node", "node /x/node_modules/.bin/vite")
                == ProcessKind::Dev
        );
        assert!(classify("postgres", "/opt/homebrew/bin/postgres", "") == ProcessKind::Dev);
    }

    #[test]
    fn recognises_simulator_processes() {
        assert!(
            classify(
                "launchd_sim",
                "/Library/Developer/CoreSimulator/Volumes/iOS/RuntimeRoot/sbin/launchd_sim",
                "launchd_sim /Users/me/Library/Developer/CoreSimulator/Devices/X/data/var/run/x.plist",
            ) == ProcessKind::Simulator
        );
        assert!(
            classify(
                "SimulatorTrampoline",
                "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/SimulatorTrampoline.xpc/Contents/MacOS/SimulatorTrampoline",
                "",
            ) == ProcessKind::SimulatorHost
        );
        assert!(
            classify("MyApp", "/Users/me/Library/Developer/CoreSimulator/Devices/X/data/MyApp", "")
                == ProcessKind::Simulator
        );
    }
}
