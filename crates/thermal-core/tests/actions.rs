//! Exercises the action entry points against real processes.
//!
//! These spawn `/bin/sleep` rather than mocking, because the whole point of the
//! guardrails in `thermal_kill` is how they behave against the live kernel.

use std::process::{Child, Command};
use std::thread::sleep;
use std::time::{Duration, Instant};

use thermal_core::{
    thermal_kill, thermal_pid_alive, THERMAL_ERR_INVALID_PID, THERMAL_ERR_NOT_OURS, THERMAL_OK,
};

fn spawn_sleeper() -> Child {
    Command::new("/bin/sleep")
        .arg("60")
        .spawn()
        .expect("failed to spawn /bin/sleep")
}

/// Polls until the pid is gone, up to `timeout`.
fn wait_until_gone(pid: i32, timeout: Duration) -> bool {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        if thermal_pid_alive(pid) == 0 {
            return true;
        }
        sleep(Duration::from_millis(20));
    }
    false
}

#[test]
fn sigterm_stops_our_own_process() {
    let mut child = spawn_sleeper();
    let pid = child.id() as i32;

    assert_eq!(thermal_pid_alive(pid), 1, "sleeper should be running");
    assert_eq!(thermal_kill(pid, libc::SIGTERM), THERMAL_OK);
    assert!(
        wait_until_gone(pid, Duration::from_secs(3)),
        "sleeper survived SIGTERM"
    );

    let _ = child.wait();
}

#[test]
fn sigkill_stops_a_process_that_ignores_sigterm() {
    // `trap '' TERM` makes the shell ignore SIGTERM outright, which is the case
    // the UI's "force" button exists for. Two details matter:
    //
    //  - the `while` loop: with a single trailing `sleep 60`, sh execs it
    //    directly and the trap dies with the shell, so SIGTERM would work;
    //  - the ready file: signalling before the trap is installed kills the
    //    shell with the default disposition, which made this test flaky.
    let ready = std::env::temp_dir().join(format!("thermal-test-ready-{}", std::process::id()));
    let _ = std::fs::remove_file(&ready);

    let script = format!(
        "trap '' TERM; : > {}; while :; do sleep 1; done",
        ready.display()
    );
    let mut child = Command::new("/bin/sh")
        .args(["-c", &script])
        .spawn()
        .expect("failed to spawn shell");
    let pid = child.id() as i32;

    let deadline = Instant::now() + Duration::from_secs(5);
    while !ready.exists() {
        assert!(Instant::now() < deadline, "shell never installed its trap");
        sleep(Duration::from_millis(20));
    }
    let _ = std::fs::remove_file(&ready);

    assert_eq!(thermal_kill(pid, libc::SIGTERM), THERMAL_OK);
    sleep(Duration::from_millis(400));
    assert_eq!(
        thermal_pid_alive(pid),
        1,
        "shell should have ignored SIGTERM"
    );

    assert_eq!(thermal_kill(pid, libc::SIGKILL), THERMAL_OK);
    assert!(
        wait_until_gone(pid, Duration::from_secs(3)),
        "shell survived SIGKILL"
    );

    let _ = child.wait();
}

#[test]
fn refuses_launchd_and_invalid_pids() {
    assert_eq!(thermal_kill(1, libc::SIGTERM), THERMAL_ERR_INVALID_PID);
    assert_eq!(thermal_kill(0, libc::SIGTERM), THERMAL_ERR_INVALID_PID);
    assert_eq!(thermal_kill(-1, libc::SIGTERM), THERMAL_ERR_INVALID_PID);
}

#[test]
fn refuses_processes_owned_by_another_user() {
    // Find any live root-owned process and confirm we decline to signal it.
    // kernel_task (pid 0) is excluded by the pid check, so look for a real one.
    let output = Command::new("/bin/ps")
        .args(["-Ao", "pid=,uid="])
        .output()
        .expect("ps failed");
    let listing = String::from_utf8_lossy(&output.stdout);

    let root_pid = listing.lines().find_map(|line| {
        let mut parts = line.split_whitespace();
        let pid: i32 = parts.next()?.parse().ok()?;
        let uid: u32 = parts.next()?.parse().ok()?;
        (uid == 0 && pid > 1).then_some(pid)
    });

    let Some(pid) = root_pid else {
        return; // no root processes visible; nothing to assert
    };
    assert_eq!(thermal_kill(pid, libc::SIGTERM), THERMAL_ERR_NOT_OURS);
}

#[test]
fn reports_dead_pids_as_gone() {
    let mut child = spawn_sleeper();
    let pid = child.id() as i32;
    assert_eq!(thermal_kill(pid, libc::SIGKILL), THERMAL_OK);
    let _ = child.wait();

    assert!(wait_until_gone(pid, Duration::from_secs(3)));
    // A second attempt must report "already gone" rather than signalling
    // whatever process inherits the pid later.
    assert_eq!(thermal_kill(pid, libc::SIGTERM), THERMAL_ERR_INVALID_PID);
}
