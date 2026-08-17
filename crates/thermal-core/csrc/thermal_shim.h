// Layout-sensitive kernel introspection lives here, in C, so the system
// headers define the struct layouts instead of us hand-porting them to Rust.
#ifndef THERMAL_SHIM_H
#define THERMAL_SHIM_H

#include <stdint.h>

#define THERMAL_NAME_MAX 64
#define THERMAL_ADDR_MAX 46 // INET6_ADDRSTRLEN
#define THERMAL_VOLNAME_MAX 64
#define THERMAL_FAN_MAX 4

typedef struct {
    int32_t  pid;
    int32_t  ppid;
    uint32_t uid;
    uint64_t rss_bytes;
    uint64_t footprint_bytes; // phys_footprint: what Activity Monitor calls "Memory"
    uint64_t vsz_bytes;
    uint64_t cpu_ns;      // total_user + total_system, in nanoseconds
    uint64_t start_sec;   // wall-clock seconds since epoch
    int32_t  thread_count;
    uint32_t status;
    // 1 when only BSD-level info was readable, so CPU, memory and thread
    // counts are unavailable (a process owned by another user).
    uint8_t  restricted;
    char     name[THERMAL_NAME_MAX];
} thermal_procinfo_t;

// proto: 0 = TCP, 1 = UDP. family: 4 or 6.
typedef struct {
    uint16_t port;
    uint8_t  proto;
    uint8_t  family;
    uint8_t  loopback;   // bound to 127.0.0.1 / ::1
    uint8_t  wildcard;   // bound to 0.0.0.0 / ::
    char     addr[THERMAL_ADDR_MAX];
} thermal_socket_t;

typedef struct {
    uint64_t mem_total;
    uint64_t mem_free;
    uint64_t mem_active;
    uint64_t mem_inactive;
    uint64_t mem_wired;
    uint64_t mem_compressed;
    uint64_t swap_total;
    uint64_t swap_used;
    uint64_t cpu_ticks_user;
    uint64_t cpu_ticks_system;
    uint64_t cpu_ticks_idle;
    uint64_t cpu_ticks_nice;
    uint32_t cpu_count;
    double   load_avg[3];
    uint64_t uptime_sec;  // wall-clock seconds since the machine booted
    uint64_t boot_sec;    // unix seconds of the boot itself
} thermal_sysinfo_t;

// Battery, as reported by the AppleSmartBattery IOKit service. Every field is
// zero when `present` is 0 — a desktop Mac has no such service.
typedef struct {
    uint8_t  present;
    uint8_t  charging;
    uint8_t  external_connected; // plugged in, whether or not it is charging
    uint8_t  fully_charged;
    uint8_t  service_recommended; // the battery reports a permanent failure
    uint32_t cycle_count;
    uint32_t design_capacity_mah;
    // What a full charge holds today. macOS's "Maximum Capacity" percentage is
    // this over the design capacity.
    uint32_t full_charge_capacity_mah;
    uint32_t current_capacity_mah;
    double   charge_percent;
    double   health_percent;
    double   temperature_c;
    int32_t  minutes_remaining; // -1 while the estimate is not yet available
} thermal_battery_t;

typedef struct {
    uint64_t total_bytes;
    uint64_t free_bytes;      // f_bfree: includes blocks reserved for root
    uint64_t available_bytes; // f_bavail: what an ordinary process can still use
    char     name[THERMAL_VOLNAME_MAX];
} thermal_diskinfo_t;

// On-die temperatures and fans, read from the SMC. `available` is 0 on a
// machine whose SMC exposes no sensor we recognise, and every other field is
// then zero — a reading of 0 °C is never a real one.
typedef struct {
    uint8_t  available;
    // This machine has GPU sensors, whether or not they read anything: an idle
    // GPU parks its cores and they stop reporting a temperature.
    uint8_t  gpu_present;
    uint32_t cpu_sensor_count;
    double   cpu_c;     // mean over the CPU die sensors
    double   cpu_max_c; // the hottest single one of them
    uint32_t gpu_sensor_count; // how many of them read a real temperature
    double   gpu_c;
    uint32_t fan_count;
    double   fan_rpm[THERMAL_FAN_MAX];
    double   fan_max_rpm[THERMAL_FAN_MAX]; // 0 when the SMC does not report it
} thermal_thermals_t;

// Enumerates every process on the machine and fills in what is readable.
//
// Identity (pid, ppid, uid, name, start time) comes from sysctl(KERN_PROC_ALL),
// which is unrestricted — the same source `ps` uses. CPU, memory and thread
// counts come from libproc and are only available for processes we own; those
// entries come back with `restricted` set.
//
// Returns the number of entries written, or -1 on failure.
int thermal_list_procs(thermal_procinfo_t *out, int max_count);

// Returns 0 on success, -1 if the process is gone. Used for single-process
// lookups (liveness checks and the kill guardrails).
int thermal_proc_info(int32_t pid, thermal_procinfo_t *out);

// Fills `out` with the executable path. Returns the length, or <= 0 on failure.
int thermal_proc_path(int32_t pid, char *out, int out_len);

// Returns the number of listening sockets written, or -1 on failure (EPERM
// for processes we do not own is reported as -1, not as a partial result).
int thermal_list_listening_sockets(int32_t pid, thermal_socket_t *out, int max_count);

// Returns 0 on success.
int thermal_system_info(thermal_sysinfo_t *out);

// Capacity of the volume backing "/". On an APFS boot drive the system and
// data volumes share one container, so this reports the container's figures —
// which is what "how full is this Mac" actually means. Returns 0 on success.
int thermal_disk_info(thermal_diskinfo_t *out);

// Reads the battery from the IOKit registry. Always returns 0 and always fills
// `out`; a machine with no battery comes back with `present` = 0.
int thermal_battery_info(thermal_battery_t *out);

// Reads the die temperatures and fan speeds out of the SMC.
//
// The first call finds which sensors this model has and caches them; later
// calls only read those. Always returns 0 and always fills `out`; a machine
// with no readable sensor comes back with `available` = 0. Safe to call from
// several threads: the SMC connection and the sensor tables are shared, so the
// whole read is serialised internally.
int thermal_thermals(thermal_thermals_t *out);

#endif // THERMAL_SHIM_H
