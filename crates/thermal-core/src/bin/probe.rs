//! Development probe: exercises the sampler from the terminal so the collectors
//! can be validated against `ps`, `lsof` and `simctl` without the UI in the way.
//!
//! Usage: `cargo run --release --bin thermal-probe [-- sleep_ms]`

use std::time::Instant;

use thermal_core::model::{ProcessKind, SampleMode};
use thermal_core::sampler::Sampler;

fn mb(bytes: u64) -> f64 {
    bytes as f64 / 1_048_576.0
}

fn main() {
    let sleep_ms: u64 = std::env::args()
        .nth(1)
        .and_then(|a| a.parse().ok())
        .unwrap_or(1000);

    let mut sampler = Sampler::new();

    // First sweep only establishes the CPU baseline.
    let warm = Instant::now();
    sampler.sample(SampleMode::Full);
    let warm_ms = warm.elapsed().as_secs_f64() * 1000.0;

    std::thread::sleep(std::time::Duration::from_millis(sleep_ms));

    let snap = sampler.sample(SampleMode::Full);

    // Cost of each detail level — the basis for how much the app can afford to
    // do when the window is closed.
    let idle_ms = time_mode(&mut sampler, SampleMode::Idle);
    let light_ms = time_mode(&mut sampler, SampleMode::Light);

    // Measured on its own because it is the one collector with a cadence of its
    // own inside a Full sweep: most sweeps hand out the cached copy, and only
    // every third one pays this.
    let thermals_ms = time_thermals();

    println!("=== timing");
    println!("  cold sweep (full):  {:.2} ms", warm_ms);
    println!("  warm sweep (full):  {:.2} ms", snap.sample_ms);
    println!("  light sweep:        {:.2} ms", light_ms);
    println!("  idle sweep:         {:.2} ms", idle_ms);
    println!("  thermals read:      {:.2} ms  (every 3 s, inside a full sweep)", thermals_ms);

    let s = &snap.system;
    println!("\n=== system");
    println!(
        "  cpu: {:.1}% busy (user {:.1}% / sys {:.1}% / idle {:.1}%) over {} cores",
        s.cpu_busy(),
        s.cpu_user,
        s.cpu_system,
        s.cpu_idle,
        s.cpu_count
    );
    println!(
        "  mem: {:.1} / {:.1} GB used (wired {:.1} GB, compressed {:.1} GB, cached {:.1} GB)",
        mb(s.mem_used) / 1024.0,
        mb(s.mem_total) / 1024.0,
        mb(s.mem_wired) / 1024.0,
        mb(s.mem_compressed) / 1024.0,
        mb(s.mem_cached) / 1024.0
    );
    println!(
        "  swap: {:.0} / {:.0} MB   load: {:.2} {:.2} {:.2}",
        mb(s.swap_used),
        mb(s.swap_total),
        s.load_avg[0],
        s.load_avg[1],
        s.load_avg[2]
    );
    println!(
        "  disk: {:.1} / {:.1} GB used on \"{}\" ({:.1} GB available)",
        mb(snap.disk.used) / 1024.0,
        mb(snap.disk.total) / 1024.0,
        snap.disk.name,
        mb(snap.disk.available) / 1024.0
    );

    let t = &snap.thermals;
    println!("\n=== temperatures");
    if t.available {
        println!(
            "  cpu: {:.1} °C mean over {} sensors, hottest {:.1} °C",
            t.cpu_c, t.cpu_sensor_count, t.cpu_max_c
        );
        if t.gpu_sensor_count > 0 {
            println!("  gpu: {:.1} °C over {} sensors", t.gpu_c, t.gpu_sensor_count);
        } else if t.gpu_present {
            println!("  gpu: idle (cores parked, no reading)");
        }
        for fan in t.fans.iter().take(t.fan_count as usize) {
            println!("  fan: {:.0} rpm of {:.0} max", fan.rpm, fan.max_rpm);
        }
    } else {
        println!("  no readable sensor on this Mac");
    }

    println!("\n=== simulators ({})", snap.simulators.len());
    for sim in &snap.simulators {
        println!(
            "  {:<22} {:<10} booted={} launchd={:<6} procs={:<4} cpu={:>6.1}% rss={:>8.1} MB",
            sim.name,
            sim.runtime,
            sim.booted,
            sim.launchd_pid,
            sim.process_count,
            sim.cpu_percent,
            mb(sim.mem_bytes)
        );
    }

    println!("\n=== listening ports ({})", snap.ports.len());
    for port in &snap.ports {
        let name = snap
            .processes
            .get(port.process_index.max(0) as usize)
            .map(|p| p.name.as_str())
            .unwrap_or("?");
        println!(
            "  {:>5}/{:<3} {:<18} pid {:<7} {}",
            port.port,
            if port.proto as u8 == 0 { "tcp" } else { "udp" },
            port.addr,
            port.pid,
            name
        );
    }

    let mut top = snap.processes.clone();
    top.sort_by(|a, b| b.cpu_percent.total_cmp(&a.cpu_percent));
    println!("\n=== top 12 by cpu (of {} processes)", snap.processes.len());
    for p in top.iter().take(12) {
        println!(
            "  {:>7} {:>6.1}% {:>8.1} MB  {:<28} {}",
            p.pid,
            p.cpu_percent,
            mb(p.mem_bytes),
            truncate(&p.name, 28),
            kind_label(p.kind)
        );
    }

    let dev: Vec<_> = snap
        .processes
        .iter()
        .filter(|p| p.kind == ProcessKind::Dev)
        .collect();
    println!("\n=== dev processes ({})", dev.len());
    for p in dev.iter().take(15) {
        println!(
            "  {:>7} {:>6.1}% {:>8.1} MB  {}",
            p.pid,
            p.cpu_percent,
            mb(p.mem_bytes),
            truncate(&p.command, 90)
        );
    }
}

/// Median of a few sweeps, so a single scheduling hiccup does not set the number.
fn time_mode(sampler: &mut Sampler, mode: SampleMode) -> f64 {
    let mut samples: Vec<f64> = (0..5)
        .map(|_| {
            let start = Instant::now();
            sampler.sample(mode);
            start.elapsed().as_secs_f64() * 1000.0
        })
        .collect();
    samples.sort_by(f64::total_cmp);
    samples[samples.len() / 2]
}

/// Median cost of one SMC reading, past the first — which also pays for
/// finding out which sensors this model has.
fn time_thermals() -> f64 {
    let mut samples: Vec<f64> = (0..6)
        .map(|_| {
            let mut raw = thermal_core::sys::ThermalsInfo::default();
            let start = Instant::now();
            unsafe { thermal_core::sys::thermal_thermals(&mut raw) };
            start.elapsed().as_secs_f64() * 1000.0
        })
        .skip(1)
        .collect();
    samples.sort_by(f64::total_cmp);
    samples[samples.len() / 2]
}

fn kind_label(kind: ProcessKind) -> &'static str {
    match kind {
        ProcessKind::Other => "",
        ProcessKind::Dev => "[dev]",
        ProcessKind::Simulator => "[sim]",
        ProcessKind::SimulatorHost => "[sim-host]",
    }
}

fn truncate(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_owned();
    }
    text.chars().take(max.saturating_sub(1)).collect::<String>() + "…"
}

