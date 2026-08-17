//! Checks the temperature collector against the machine running the tests.
//!
//! There is nothing to mock here: the whole collector is an agreement with a
//! real SMC about which of its keys mean what, and the failure mode worth
//! catching is a plausible-looking wrong number — a fixed-point type decoded as
//! the wrong one, or a sensor family that means something else on this chip.
//! Both show up as figures outside the range a working Mac can be in.

use thermal_core::sys::{thermal_thermals, ThermalsInfo};

fn read() -> ThermalsInfo {
    let mut info = ThermalsInfo::default();
    assert_eq!(
        unsafe { thermal_thermals(&mut info) },
        0,
        "the collector always reports success, sensors or not"
    );
    info
}

#[test]
fn reads_a_plausible_cpu_temperature() {
    let info = read();
    if info.available == 0 {
        return; // a Mac whose sensor names we do not know; nothing to assert
    }

    assert!(info.cpu_sensor_count > 0);
    // A machine executing this test is somewhere between a cold room and the
    // point its own firmware shuts it down.
    assert!(
        info.cpu_c > 10.0 && info.cpu_c < 120.0,
        "cpu mean out of range: {} °C over {} sensors",
        info.cpu_c,
        info.cpu_sensor_count
    );
    // The mean cannot exceed the hottest reading that went into it.
    assert!(
        info.cpu_max_c >= info.cpu_c,
        "hottest sensor {} °C is below the mean {} °C",
        info.cpu_max_c,
        info.cpu_c
    );
    assert!(info.cpu_max_c < 120.0);
}

#[test]
fn reports_gpu_and_fans_only_when_they_read() {
    let info = read();
    if info.available == 0 {
        return;
    }

    // An idle GPU parks its cores and stops reporting, so a count of zero is a
    // valid outcome — but a count above zero has to carry a real temperature.
    if info.gpu_sensor_count > 0 {
        assert!(info.gpu_present != 0);
        assert!(
            info.gpu_c > 10.0 && info.gpu_c < 120.0,
            "gpu mean out of range: {} °C",
            info.gpu_c
        );
    }

    assert!(info.fan_count <= 4);
    for index in 0..info.fan_count as usize {
        let rpm = info.fan_rpm[index];
        assert!(rpm >= 0.0 && rpm < 20000.0, "fan {index} at {rpm} rpm");
        let max = info.fan_max_rpm[index];
        // The ceiling is optional, but when it is there the fan has to be
        // under it — a fraction above 1 would draw a bar off the end of its
        // track in the UI.
        if max > 0.0 {
            assert!(rpm <= max * 1.1, "fan {index} at {rpm} rpm, ceiling {max}");
        }
    }
}

#[test]
fn repeated_reads_stay_consistent() {
    let first = read();
    if first.available == 0 {
        return;
    }
    let second = read();

    assert_eq!(
        first.cpu_sensor_count, second.cpu_sensor_count,
        "the sensor set is discovered once and must not change between reads"
    );
    // Back-to-back reads are milliseconds apart; silicon cannot move far in
    // that time, and a large jump would mean keys being read at wrong offsets.
    assert!(
        (first.cpu_c - second.cpu_c).abs() < 15.0,
        "two readings a moment apart disagree: {} °C then {} °C",
        first.cpu_c,
        second.cpu_c
    );
}
