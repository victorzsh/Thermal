//! Listening-socket discovery. This replaces shelling out to `lsof`, which
//! costs a fork+exec and a full text parse on every refresh.

use std::collections::HashSet;

use crate::model::{Port, Process, Protocol};
use crate::sys;

/// A single process holding more listening sockets than this is pathological;
/// the cap keeps one misbehaving process from stalling a sweep.
const MAX_SOCKETS_PER_PROC: usize = 256;

pub fn collect(processes: &[Process]) -> Vec<Port> {
    let our_uid = unsafe { libc::getuid() };
    let mut buf = vec![sys::SocketInfo::default(); MAX_SOCKETS_PER_PROC];
    let mut out = Vec::new();
    // The same socket is reported once per file descriptor referencing it
    // (after a fork, or with SO_REUSEPORT), so identical rows are collapsed.
    let mut seen: HashSet<(i32, u8, u8, u16, String)> = HashSet::new();

    for (index, proc) in processes.iter().enumerate() {
        // Scanning another user's fd table always returns EPERM. Skipping those
        // up front avoids thousands of pointless syscalls on a busy machine.
        if proc.uid != our_uid {
            continue;
        }

        let n = unsafe {
            sys::thermal_list_listening_sockets(
                proc.pid,
                buf.as_mut_ptr(),
                MAX_SOCKETS_PER_PROC as libc::c_int,
            )
        };
        if n <= 0 {
            continue;
        }

        for slot in buf.iter().take(n as usize) {
            let addr = sys::cstr_to_string(&slot.addr);
            let key = (proc.pid, slot.proto, slot.family, slot.port, addr.clone());
            if !seen.insert(key) {
                continue;
            }

            out.push(Port {
                port: slot.port,
                proto: if slot.proto == 0 {
                    Protocol::Tcp
                } else {
                    Protocol::Udp
                },
                family: slot.family,
                addr,
                loopback: slot.loopback != 0,
                wildcard: slot.wildcard != 0,
                pid: proc.pid,
                process_index: index as i32,
            });
        }
    }

    out.sort_by(|a, b| a.port.cmp(&b.port).then(a.pid.cmp(&b.pid)));
    out
}
