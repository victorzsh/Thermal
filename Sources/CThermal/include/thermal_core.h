// C ABI exposed by the Rust core (crates/thermal-core).
//
// These declarations must stay in lockstep with `src/ffi.rs` and `src/lib.rs`.
// Field order and types are load-bearing: Swift reads the structs directly.
#ifndef THERMAL_CORE_H
#define THERMAL_CORE_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    float    cpu_user;
    float    cpu_system;
    float    cpu_idle;
    uint64_t mem_total;
    uint64_t mem_used;
    uint64_t mem_wired;
    uint64_t mem_compressed;
    uint64_t mem_cached;
    uint64_t swap_total;
    uint64_t swap_used;
    uint32_t cpu_count;
    double   load_avg_1;
    double   load_avg_5;
    double   load_avg_15;
    uint64_t uptime_sec; // wall-clock seconds since boot, sleep included
    uint64_t boot_sec;   // unix seconds of the boot itself
} ThermalSystemStats;

// Every field is zero when `present` is 0 — a desktop Mac has no battery.
typedef struct {
    uint8_t  present;
    uint8_t  charging;
    uint8_t  external_connected;
    uint8_t  fully_charged;
    uint8_t  service_recommended;
    uint32_t cycle_count;
    uint32_t design_capacity_mah;
    uint32_t full_charge_capacity_mah;
    uint32_t current_capacity_mah;
    double   charge_percent;
    double   health_percent;
    double   temperature_c;
    int32_t  minutes_remaining; // -1 when the estimate is not available yet
} ThermalBattery;

// Die temperatures and fans, read from the SMC. `available` is 0 when this Mac
// exposes no sensor the core recognises; every other field is then zero, which
// is never a real reading.
typedef struct {
    uint8_t  available;
    // This Mac has GPU sensors, whether or not they read anything: an idle GPU
    // parks its cores and they stop reporting a temperature.
    uint8_t  gpu_present;
    uint32_t cpu_sensor_count; // how many die sensors went into cpu_c
    double   cpu_c;            // mean over them
    double   cpu_max_c;        // the hottest single one; throttling follows this
    uint32_t gpu_sensor_count;
    double   gpu_c;
    uint32_t fan_count;
    double   fan_rpm[4];
    double   fan_max_rpm[4]; // 0 when the SMC does not publish a ceiling
} ThermalThermals;

// Boot volume capacity. `used` is measured against what is actually available
// to an unprivileged process, so it is slightly larger than "total - free".
typedef struct {
    const char *name;
    uint64_t    total;
    uint64_t    available;
    uint64_t    used;
} ThermalDisk;

// kind: 0 = other, 1 = dev tool, 2 = inside a simulator, 3 = simulator host.
typedef struct {
    int32_t     pid;
    int32_t     ppid;
    uint32_t    uid;
    const char *name;
    const char *path;
    const char *command;
    float       cpu_percent;
    uint64_t    cpu_total_ns; // CPU time accumulated over the process's life
    uint64_t    mem_bytes;
    int32_t     thread_count;
    uint64_t    start_sec;
    uint8_t     kind;
    uint8_t     killable;
    uint8_t     restricted;  // only BSD info readable: no CPU/memory figures
    int32_t     sim_index;   // index into simulators[], or -1
} ThermalProcess;

// proto: 0 = TCP, 1 = UDP.
typedef struct {
    uint16_t    port;
    uint8_t     proto;
    uint8_t     family;
    uint8_t     loopback;
    uint8_t     wildcard;
    int32_t     pid;
    int32_t     process_index; // index into processes[], or -1
    const char *addr;
} ThermalPort;

typedef struct {
    const char *udid;
    const char *name;
    const char *runtime;
    const char *device_type;
    uint8_t     booted;
    int32_t     launchd_pid;
    float       cpu_percent;
    uint64_t    mem_bytes;
    uint32_t    process_count;
} ThermalSimulator;

typedef struct {
    ThermalSystemStats      system;
    ThermalDisk             disk;
    ThermalBattery          battery;
    ThermalThermals         thermals;
    const ThermalProcess   *processes;
    size_t                  process_count;
    const ThermalPort      *ports;
    size_t                  port_count;
    const ThermalSimulator *simulators;
    size_t                  simulator_count;
    double                  sample_ms;
    uint64_t                taken_at;
    void                   *_owner; // opaque; do not touch
} ThermalSnapshot;

// Detail level for a sweep.
#define THERMAL_MODE_IDLE  0 // system CPU/memory only
#define THERMAL_MODE_LIGHT 1 // + per-process CPU/memory
#define THERMAL_MODE_FULL  2 // + ports, simulators, argv

// Result codes.
#define THERMAL_OK                  0
#define THERMAL_ERR_INVALID_PID    -1
#define THERMAL_ERR_NOT_OURS       -2
#define THERMAL_ERR_SIGNAL_FAILED  -3
#define THERMAL_ERR_NO_SIMCTL      -4
#define THERMAL_ERR_SIMCTL_FAILED  -5

// Sizes of every struct crossing the ABI, as this library sees them. The Swift
// side compares them against sizeof() on the declarations above, so a header
// that has drifted out of lockstep fails loudly at launch instead of silently
// reading fields at the wrong offsets.
typedef struct {
    size_t snapshot;
    size_t system;
    size_t battery;
    size_t thermals;
    size_t disk;
    size_t process;
    size_t port;
    size_t simulator;
} ThermalAbiSizes;

void thermal_abi_sizes(ThermalAbiSizes *out);

void thermal_init(void);

// Caller owns the result; release it with thermal_snapshot_free.
ThermalSnapshot *thermal_snapshot_take(uint8_t mode);
void thermal_snapshot_free(ThermalSnapshot *snapshot);

int32_t thermal_kill(int32_t pid, int32_t signal);
uint8_t thermal_pid_alive(int32_t pid);

int32_t thermal_shutdown_simulator(const char *udid);
uint8_t thermal_has_simctl(void);

#endif // THERMAL_CORE_H
