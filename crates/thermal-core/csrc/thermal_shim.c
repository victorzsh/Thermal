#include "thermal_shim.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/mount.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

// pti_total_user / pti_total_system are mach absolute time units, not
// nanoseconds. On Apple Silicon one unit is 125/3 ns, so skipping this
// conversion under-reports every process's CPU by ~41x.
static double timebase_ns_per_tick(void)
{
    static double cached = 0.0;
    if (cached == 0.0) {
        mach_timebase_info_data_t tb;
        if (mach_timebase_info(&tb) == KERN_SUCCESS && tb.denom != 0) {
            cached = (double)tb.numer / (double)tb.denom;
        } else {
            cached = 1.0;
        }
    }
    return cached;
}

static void copy_name(thermal_procinfo_t *out, const struct proc_bsdinfo *bsd)
{
    // pbi_name is the (longer) registered name and is empty for most
    // processes; pbi_comm is the truncated argv[0] basename.
    const char *src = bsd->pbi_name[0] ? bsd->pbi_name : bsd->pbi_comm;
    strncpy(out->name, src, THERMAL_NAME_MAX - 1);
    out->name[THERMAL_NAME_MAX - 1] = '\0';
}

// Fills the libproc-only fields. Returns 1 if they were readable.
static int enrich_from_libproc(int32_t pid, thermal_procinfo_t *out);

// Whether libproc is worth asking about a process owned by `uid`.
//
// Unless we are root, the kernel denies the task port for every process owned
// by another user — including the BSD-only flavour of PROC_PIDTASKALLINFO. On
// a normal Mac that is ~200 of the ~1000 processes, so asking anyway costs a
// syscall per process per sweep for an answer that is known in advance. The
// verdict is identical either way: the process is reported as restricted.
static int libproc_may_answer(uint32_t uid)
{
    static uid_t our_uid = (uid_t)-1;
    if (our_uid == (uid_t)-1) {
        our_uid = geteuid();
    }
    return our_uid == 0 || (uid_t)uid == our_uid;
}

int thermal_list_procs(thermal_procinfo_t *out, int max_count)
{
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };

    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) {
        return -1;
    }
    // Processes can appear between sizing and reading, so ask for headroom.
    size += 32 * sizeof(struct kinfo_proc);

    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(size);
    if (procs == NULL) {
        return -1;
    }
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) {
        free(procs);
        return -1;
    }

    int count = (int)(size / sizeof(struct kinfo_proc));
    int written = 0;

    for (int i = 0; i < count && written < max_count; i++) {
        const struct kinfo_proc *kp = &procs[i];
        int32_t pid = kp->kp_proc.p_pid;
        if (pid <= 0) {
            continue;
        }

        thermal_procinfo_t *slot = &out[written];
        memset(slot, 0, sizeof(*slot));
        slot->pid = pid;
        slot->ppid = kp->kp_eproc.e_ppid;
        slot->uid = (uint32_t)kp->kp_eproc.e_ucred.cr_uid;
        slot->status = (uint32_t)kp->kp_proc.p_stat;
        slot->start_sec = (uint64_t)kp->kp_proc.p_un.__p_starttime.tv_sec;
        // p_comm is capped at MAXCOMLEN; for our own processes the libproc
        // pass below replaces it with the longer registered name.
        strncpy(slot->name, kp->kp_proc.p_comm, THERMAL_NAME_MAX - 1);
        slot->name[THERMAL_NAME_MAX - 1] = '\0';
        slot->restricted = (libproc_may_answer(slot->uid) && enrich_from_libproc(pid, slot))
                               ? 0
                               : 1;

        written++;
    }

    free(procs);
    return written;
}

static int enrich_from_libproc(int32_t pid, thermal_procinfo_t *out)
{
    struct proc_taskallinfo info;
    if (proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, sizeof(info)) != (int)sizeof(info)) {
        // Denied for processes we do not own. The kernel refuses even the
        // BSD-only flavour, which is why identity comes from sysctl instead.
        return 0;
    }

    out->rss_bytes = info.ptinfo.pti_resident_size;
    out->vsz_bytes = info.ptinfo.pti_virtual_size;
    out->cpu_ns = (uint64_t)((double)(info.ptinfo.pti_total_user + info.ptinfo.pti_total_system)
                             * timebase_ns_per_tick());
    out->thread_count = info.ptinfo.pti_threadnum;
    copy_name(out, &info.pbsd);

    struct rusage_info_v4 ru;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ru) == 0) {
        out->footprint_bytes = ru.ri_phys_footprint;
    } else {
        out->footprint_bytes = info.ptinfo.pti_resident_size;
    }
    return 1;
}

int thermal_proc_info(int32_t pid, thermal_procinfo_t *out)
{
    // Same unrestricted source as thermal_list_procs, narrowed to one pid, so
    // a process owned by another user reads as "present but restricted" rather
    // than "gone" — which is what lets thermal_kill tell those two apart.
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc kp;
    size_t size = sizeof(kp);

    if (sysctl(mib, 4, &kp, &size, NULL, 0) != 0 || size == 0) {
        return -1;
    }
    // A zombie has been reaped down to nothing; treat it as gone.
    if (kp.kp_proc.p_pid != pid || kp.kp_proc.p_stat == SZOMB) {
        return -1;
    }

    memset(out, 0, sizeof(*out));
    out->pid = pid;
    out->ppid = kp.kp_eproc.e_ppid;
    out->uid = (uint32_t)kp.kp_eproc.e_ucred.cr_uid;
    out->status = (uint32_t)kp.kp_proc.p_stat;
    out->start_sec = (uint64_t)kp.kp_proc.p_un.__p_starttime.tv_sec;
    strncpy(out->name, kp.kp_proc.p_comm, THERMAL_NAME_MAX - 1);
    out->name[THERMAL_NAME_MAX - 1] = '\0';

    out->restricted = enrich_from_libproc(pid, out) ? 0 : 1;
    return 0;
}

int thermal_proc_path(int32_t pid, char *out, int out_len)
{
    int n = proc_pidpath(pid, out, (uint32_t)out_len);
    if (n <= 0) {
        return -1;
    }
    return n;
}

static void fill_addr(const struct in_sockinfo *ini, thermal_socket_t *slot)
{
    slot->addr[0] = '\0';
    if (ini->insi_vflag & INI_IPV4) {
        slot->family = 4;
        struct in_addr a = ini->insi_laddr.ina_46.i46a_addr4;
        inet_ntop(AF_INET, &a, slot->addr, THERMAL_ADDR_MAX);
        uint32_t host = ntohl(a.s_addr);
        slot->wildcard = (host == INADDR_ANY) ? 1 : 0;
        slot->loopback = ((host >> 24) == 127) ? 1 : 0;
    } else {
        slot->family = 6;
        struct in6_addr a = ini->insi_laddr.ina_6;
        inet_ntop(AF_INET6, &a, slot->addr, THERMAL_ADDR_MAX);
        slot->wildcard = IN6_IS_ADDR_UNSPECIFIED(&a) ? 1 : 0;
        slot->loopback = IN6_IS_ADDR_LOOPBACK(&a) ? 1 : 0;
        // An IPv4-mapped wildcard (::ffff:0.0.0.0) is still a wildcard bind.
        if (IN6_IS_ADDR_V4MAPPED(&a)) {
            uint32_t host = ntohl(*(const uint32_t *)&a.s6_addr[12]);
            slot->wildcard = (host == INADDR_ANY) ? 1 : 0;
            slot->loopback = ((host >> 24) == 127) ? 1 : 0;
        }
    }
}

int thermal_list_listening_sockets(int32_t pid, thermal_socket_t *out, int max_count)
{
    int size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (size <= 0) {
        // EPERM for processes we do not own, or the process just exited.
        return -1;
    }
    // The fd table can grow between the sizing call and the read, so ask for
    // some headroom rather than racing.
    size += 32 * (int)PROC_PIDLISTFD_SIZE;
    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)size);
    if (fds == NULL) {
        return -1;
    }

    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, size);
    if (bytes <= 0) {
        free(fds);
        return -1;
    }

    int fd_count = bytes / (int)PROC_PIDLISTFD_SIZE;
    int found = 0;

    for (int i = 0; i < fd_count && found < max_count; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }

        struct socket_fdinfo si;
        int n = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, sizeof(si));
        if (n != (int)sizeof(si)) {
            continue;
        }

        int family = si.psi.soi_family;
        if (family != AF_INET && family != AF_INET6) {
            continue;
        }

        thermal_socket_t *slot = &out[found];
        memset(slot, 0, sizeof(*slot));

        if (si.psi.soi_kind == SOCKINFO_TCP) {
            if (si.psi.soi_proto.pri_tcp.tcpsi_state != TSI_S_LISTEN) {
                continue;
            }
            const struct in_sockinfo *ini = &si.psi.soi_proto.pri_tcp.tcpsi_ini;
            slot->proto = 0;
            slot->port = (uint16_t)ntohs((uint16_t)ini->insi_lport);
            fill_addr(ini, slot);
        } else if (si.psi.soi_kind == SOCKINFO_IN && si.psi.soi_protocol == IPPROTO_UDP) {
            const struct in_sockinfo *ini = &si.psi.soi_proto.pri_in;
            if (ini->insi_lport == 0) {
                continue; // ephemeral / unbound
            }
            slot->proto = 1;
            slot->port = (uint16_t)ntohs((uint16_t)ini->insi_lport);
            fill_addr(ini, slot);
        } else {
            continue;
        }

        if (slot->port == 0) {
            continue;
        }
        found++;
    }

    free(fds);
    return found;
}

int thermal_system_info(thermal_sysinfo_t *out)
{
    memset(out, 0, sizeof(*out));
    mach_port_t host = mach_host_self();

    vm_size_t page_size = 0;
    if (host_page_size(host, &page_size) != KERN_SUCCESS) {
        page_size = 4096;
    }

    vm_statistics64_data_t vm;
    mach_msg_type_number_t vm_count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &vm_count) == KERN_SUCCESS) {
        out->mem_free = (uint64_t)vm.free_count * page_size;
        out->mem_active = (uint64_t)vm.active_count * page_size;
        out->mem_inactive = (uint64_t)vm.inactive_count * page_size;
        out->mem_wired = (uint64_t)vm.wire_count * page_size;
        out->mem_compressed = (uint64_t)vm.compressor_page_count * page_size;
    }

    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t cpu_count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &cpu_count) == KERN_SUCCESS) {
        out->cpu_ticks_user = cpu.cpu_ticks[CPU_STATE_USER];
        out->cpu_ticks_system = cpu.cpu_ticks[CPU_STATE_SYSTEM];
        out->cpu_ticks_idle = cpu.cpu_ticks[CPU_STATE_IDLE];
        out->cpu_ticks_nice = cpu.cpu_ticks[CPU_STATE_NICE];
    }

    uint64_t memsize = 0;
    size_t len = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &len, NULL, 0) == 0) {
        out->mem_total = memsize;
    }

    struct xsw_usage swap;
    len = sizeof(swap);
    if (sysctlbyname("vm.swapusage", &swap, &len, NULL, 0) == 0) {
        out->swap_total = swap.xsu_total;
        out->swap_used = swap.xsu_used;
    }

    int ncpu = 0;
    len = sizeof(ncpu);
    if (sysctlbyname("hw.logicalcpu", &ncpu, &len, NULL, 0) == 0) {
        out->cpu_count = (uint32_t)ncpu;
    }

    double loads[3] = { 0, 0, 0 };
    if (getloadavg(loads, 3) == 3) {
        out->load_avg[0] = loads[0];
        out->load_avg[1] = loads[1];
        out->load_avg[2] = loads[2];
    }

    // Uptime from the boot timestamp rather than from a counter: sleep is
    // wall-clock time the machine was up for, and every "days since boot" the
    // user can check against (`uptime`, System Information) counts it.
    struct timeval boot;
    len = sizeof(boot);
    int mib_boot[2] = { CTL_KERN, KERN_BOOTTIME };
    if (sysctl(mib_boot, 2, &boot, &len, NULL, 0) == 0 && boot.tv_sec > 0) {
        out->boot_sec = (uint64_t)boot.tv_sec;
        time_t now = time(NULL);
        out->uptime_sec = now > boot.tv_sec ? (uint64_t)(now - boot.tv_sec) : 0;
    }

    return 0;
}

// Reads one integer property off an IOKit object. Returns 0 when the key is
// absent, which is how an older or unusual battery controller shows up.
static int64_t io_int(io_registry_entry_t entry, CFStringRef key, int *found)
{
    if (found != NULL) {
        *found = 0;
    }
    CFTypeRef value = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
    if (value == NULL) {
        return 0;
    }
    int64_t result = 0;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        CFNumberGetValue((CFNumberRef)value, kCFNumberSInt64Type, &result);
        if (found != NULL) {
            *found = 1;
        }
    } else if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value) ? 1 : 0;
        if (found != NULL) {
            *found = 1;
        }
    }
    CFRelease(value);
    return result;
}

int thermal_battery_info(thermal_battery_t *out)
{
    memset(out, 0, sizeof(*out));
    out->minutes_remaining = -1;

    io_service_t service =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
    if (service == IO_OBJECT_NULL) {
        return 0; // desktop Mac, or no battery controller
    }

    int found = 0;
    int64_t installed = io_int(service, CFSTR("BatteryInstalled"), &found);
    if (found && installed == 0) {
        IOObjectRelease(service);
        return 0;
    }
    out->present = 1;

    out->charging = io_int(service, CFSTR("IsCharging"), NULL) ? 1 : 0;
    out->external_connected = io_int(service, CFSTR("ExternalConnected"), NULL) ? 1 : 0;
    out->fully_charged = io_int(service, CFSTR("FullyCharged"), NULL) ? 1 : 0;
    out->service_recommended = io_int(service, CFSTR("PermanentFailureStatus"), NULL) ? 1 : 0;
    out->cycle_count = (uint32_t)io_int(service, CFSTR("CycleCount"), NULL);

    int64_t design = io_int(service, CFSTR("DesignCapacity"), NULL);
    // NominalChargeCapacity is what a full charge holds today, and is the
    // figure behind the "Maximum Capacity" percentage in System Settings.
    // AppleRawMaxCapacity is the same quantity on older controllers.
    int64_t full = io_int(service, CFSTR("NominalChargeCapacity"), &found);
    if (!found || full <= 0) {
        full = io_int(service, CFSTR("AppleRawMaxCapacity"), NULL);
    }
    int64_t current = io_int(service, CFSTR("AppleRawCurrentCapacity"), &found);
    if (!found || current <= 0) {
        current = io_int(service, CFSTR("CurrentCapacity"), NULL);
    }

    out->design_capacity_mah = (uint32_t)(design > 0 ? design : 0);
    out->full_charge_capacity_mah = (uint32_t)(full > 0 ? full : 0);
    out->current_capacity_mah = (uint32_t)(current > 0 ? current : 0);

    if (design > 0 && full > 0) {
        out->health_percent = (double)full / (double)design * 100.0;
    }

    // CurrentCapacity/MaxCapacity is a percentage pair on Apple Silicon and a
    // mAh pair on older Macs. Taking the ratio is correct either way.
    int64_t cap_now = io_int(service, CFSTR("CurrentCapacity"), NULL);
    int64_t cap_max = io_int(service, CFSTR("MaxCapacity"), NULL);
    if (cap_max > 0) {
        out->charge_percent = (double)cap_now / (double)cap_max * 100.0;
    } else if (full > 0 && current > 0) {
        out->charge_percent = (double)current / (double)full * 100.0;
    }

    int64_t temp = io_int(service, CFSTR("Temperature"), &found);
    if (found && temp != 0) {
        out->temperature_c = (double)temp / 100.0;
    }

    int64_t remaining = io_int(service, CFSTR("TimeRemaining"), &found);
    // 65535 is the controller's "still calculating" sentinel.
    if (found && remaining > 0 && remaining < 65535) {
        out->minutes_remaining = (int32_t)remaining;
    }

    IOObjectRelease(service);
    return 0;
}

// ---------------------------------------------------------------------------
// SMC
//
// Die temperatures and fan speeds come from the System Management Controller,
// through its IOKit user client. There is no public API for this — IOKit's
// registry carries the battery but not the thermal sensors, and `powermetrics`
// is a root-only tool that would mean a subprocess per sweep. The user client
// itself is readable unprivileged, which is what makes this viable at all.
//
// The protocol is one struct in, one struct out, per key. Keys are four
// characters; which ones exist depends on the chip, so the table is enumerated
// once and the sensors we recognise are cached.
// ---------------------------------------------------------------------------

#define SMC_KERNEL_INDEX     2
#define SMC_CMD_READ_BYTES   5
#define SMC_CMD_READ_INDEX   8
#define SMC_CMD_READ_KEYINFO 9

// A sensor domain never has more than a few dozen keys; an M-series Max chip
// tops out around 40 CPU ones. Anything past this is not a sensor layout we
// understand, and averaging further would not change the figure.
#define SMC_SENSOR_MAX 64

typedef struct {
    uint32_t data_size;
    uint32_t data_type;
    uint8_t  data_attributes;
} smc_key_info_t;

// The user client takes and returns one of these per call. Most of the fields
// are irrelevant here, but the struct has to have exactly the layout and size
// the kernel expects, so it is written out in full.
typedef struct {
    uint32_t key;
    struct {
        uint8_t  major, minor, build, reserved;
        uint16_t release;
    } vers;
    struct {
        uint16_t version, length;
        uint32_t cpu_limit, gpu_limit, mem_limit;
    } p_limit;
    smc_key_info_t key_info;
    uint8_t  result;
    uint8_t  status;
    uint8_t  data8;
    uint32_t data32;
    uint8_t  bytes[32];
} smc_param_t;

// A key we have already looked up, kept with its type so that reading it back
// costs one call instead of two.
typedef struct {
    uint32_t key;
    uint32_t type;
    uint32_t size;
} smc_sensor_t;

static io_connect_t smc_conn = 0;
// 0 = not tried yet, 1 = open and enumerated, -1 = unavailable on this machine.
static int smc_state = 0;

static smc_sensor_t smc_cpu[SMC_SENSOR_MAX];
static uint32_t     smc_cpu_count;
static smc_sensor_t smc_gpu[SMC_SENSOR_MAX];
static uint32_t     smc_gpu_count;
static smc_sensor_t smc_fan[THERMAL_FAN_MAX];
// The ceiling is a constant of the model, so it is read once and kept as a
// number rather than re-read on every sweep.
static double       smc_fan_max_rpm[THERMAL_FAN_MAX];
static uint32_t     smc_fan_count;

static uint32_t smc_key_code(const char *name)
{
    return ((uint32_t)(uint8_t)name[0] << 24) | ((uint32_t)(uint8_t)name[1] << 16)
         | ((uint32_t)(uint8_t)name[2] << 8) | (uint32_t)(uint8_t)name[3];
}

static int smc_call(const smc_param_t *in, smc_param_t *out)
{
    size_t out_size = sizeof(*out);
    memset(out, 0, sizeof(*out));
    return IOConnectCallStructMethod(smc_conn, SMC_KERNEL_INDEX, in, sizeof(*in), out, &out_size)
        == KERN_SUCCESS;
}

// Turns a key's raw bytes into a number. The SMC has its own type tags, and
// which one a sensor uses varies by model — Apple Silicon reports `flt`, Intel
// reports the fixed-point `sp78`, and fan speeds on older machines are `fpe2`.
static int smc_decode(const smc_sensor_t *sensor, const uint8_t *bytes, double *out)
{
    switch (sensor->type) {
    case 0x666C7420: // 'flt '
        if (sensor->size != 4) {
            return 0;
        }
        {
            float value;
            memcpy(&value, bytes, sizeof(value));
            *out = (double)value;
            return 1;
        }
    case 0x696F6674: // 'ioft' — 48.16 fixed point, little-endian
        if (sensor->size != 8) {
            return 0;
        }
        {
            uint64_t raw = 0;
            for (int i = 0; i < 8; i++) {
                raw |= (uint64_t)bytes[i] << (8 * i);
            }
            *out = (double)raw / 65536.0;
            return 1;
        }
    case 0x73703738: // 'sp78' — signed 8.8 fixed point, big-endian
        if (sensor->size != 2) {
            return 0;
        }
        *out = (double)(int16_t)(((uint16_t)bytes[0] << 8) | bytes[1]) / 256.0;
        return 1;
    case 0x66706532: // 'fpe2' — unsigned 14.2 fixed point, big-endian
        if (sensor->size != 2) {
            return 0;
        }
        *out = (double)(((uint16_t)bytes[0] << 8) | bytes[1]) / 4.0;
        return 1;
    case 0x75693820: // 'ui8 '
    case 0x75693136: // 'ui16'
    case 0x75693332: // 'ui32'
        {
            uint64_t raw = 0;
            for (uint32_t i = 0; i < sensor->size && i < 8; i++) {
                raw = (raw << 8) | bytes[i];
            }
            *out = (double)raw;
            return 1;
        }
    default:
        return 0;
    }
}

static int smc_read(const smc_sensor_t *sensor, double *out)
{
    smc_param_t in, reply;
    memset(&in, 0, sizeof(in));
    in.key = sensor->key;
    in.key_info.data_size = sensor->size;
    in.key_info.data_type = sensor->type;
    in.data8 = SMC_CMD_READ_BYTES;
    if (!smc_call(&in, &reply)) {
        return 0;
    }
    return smc_decode(sensor, reply.bytes, out);
}

static int smc_key_info(uint32_t key, smc_sensor_t *out)
{
    smc_param_t in, reply;
    memset(&in, 0, sizeof(in));
    in.key = key;
    in.data8 = SMC_CMD_READ_KEYINFO;
    if (!smc_call(&in, &reply)) {
        return 0;
    }
    out->key = key;
    out->type = reply.key_info.data_type;
    out->size = reply.key_info.data_size;
    return out->size > 0 && out->size <= 32;
}

static void smc_push(smc_sensor_t *list, uint32_t *count, uint32_t max, uint32_t key)
{
    if (*count >= max) {
        return;
    }
    if (smc_key_info(key, &list[*count])) {
        (*count)++;
    }
}

// Which four-character keys hold the CPU die temperature depends on the chip:
//
//   Apple Silicon  Tp.. per performance core, Te.. per efficiency core
//   Intel          TC0P (proximity), TC0D/TC0E/TC0F (die), TCXC (package)
//
// The Apple Silicon families are per-core, so there are dozens of them and the
// figure people mean by "CPU temperature" is their mean. Intel exposes one or
// two, and the same mean over them is the same answer.
static int smc_is_apple_cpu_key(const char *n)
{
    return n[0] == 'T' && (n[1] == 'p' || n[1] == 'e');
}

static int smc_is_intel_cpu_key(const char *n)
{
    if (n[0] != 'T' || n[1] != 'C') {
        return 0;
    }
    // TC0P/TC0D/TC0E/TC0F and TCXC, plus the per-core TC%dc.
    return n[3] == 'P' || n[3] == 'D' || n[3] == 'E' || n[3] == 'F' || n[3] == 'C' || n[3] == 'c';
}

// The key at one index of the SMC's table, or 0.
static uint32_t smc_key_at(uint32_t index)
{
    smc_param_t in, reply;
    memset(&in, 0, sizeof(in));
    in.data8 = SMC_CMD_READ_INDEX;
    in.data32 = index;
    return smc_call(&in, &reply) ? reply.key : 0;
}

// Index of the first key >= `target`.
//
// The table is sorted by key, and every call to it is a round trip to a real
// microcontroller at ~0.2 ms a go. Walking all ~2000 entries to find the four
// families we care about costs half a second; bisecting to each family's first
// entry and reading only that stretch costs a twentieth of it.
static uint32_t smc_lower_bound(uint32_t count, uint32_t target)
{
    uint32_t low = 0;
    uint32_t high = count;
    while (low < high) {
        uint32_t mid = low + (high - low) / 2;
        uint32_t key = smc_key_at(mid);
        // A slot that failed to read tells us nothing about which half to keep;
        // treating it as below the target keeps the search moving forward.
        if (key != 0 && key >= target) {
            high = mid;
        } else {
            low = mid + 1;
        }
    }
    return low;
}

// Where the Intel CPU keys go while we find out whether this machine has Apple
// per-core ones, which take precedence over them.
static smc_sensor_t smc_intel_cpu[SMC_SENSOR_MAX];
static uint32_t     smc_intel_cpu_count;

static void smc_classify(uint32_t key, const char *name)
{
    if (smc_is_apple_cpu_key(name)) {
        smc_push(smc_cpu, &smc_cpu_count, SMC_SENSOR_MAX, key);
        return;
    }
    if (smc_is_intel_cpu_key(name)) {
        smc_push(smc_intel_cpu, &smc_intel_cpu_count, SMC_SENSOR_MAX, key);
        return;
    }
    // Tg.. per GPU core on Apple Silicon, TG0D the die on Intel.
    if (name[0] == 'T' && (name[1] == 'g' || (name[1] == 'G' && name[3] == 'D'))) {
        smc_push(smc_gpu, &smc_gpu_count, SMC_SENSOR_MAX, key);
        return;
    }
    // F<n>Ac is fan n's current speed, F<n>Mx the ceiling for it.
    if (name[0] == 'F' && name[1] >= '0' && name[1] <= '9'
        && ((name[2] == 'A' && name[3] == 'c') || (name[2] == 'M' && name[3] == 'x'))) {
        uint32_t slot = (uint32_t)(name[1] - '0');
        if (slot >= THERMAL_FAN_MAX) {
            return;
        }
        smc_sensor_t sensor;
        if (!smc_key_info(key, &sensor)) {
            return;
        }
        if (name[2] == 'A') {
            smc_fan[slot] = sensor;
            if (slot + 1 > smc_fan_count) {
                smc_fan_count = slot + 1;
            }
        } else {
            double top;
            if (smc_read(&sensor, &top) && top > 0 && top < 20000) {
                smc_fan_max_rpm[slot] = top;
            }
        }
    }
}

// Classifies every key in [first, last]. The caller picks ranges that hold one
// family each, so that the stretch actually read is a few dozen keys rather
// than the whole table.
static void smc_scan_range(uint32_t count, const char *first, const char *last)
{
    uint32_t low = smc_key_code(first);
    uint32_t high = smc_key_code(last);
    for (uint32_t index = smc_lower_bound(count, low); index < count; index++) {
        uint32_t key = smc_key_at(index);
        if (key == 0) {
            continue;
        }
        if (key > high) {
            break;
        }
        char name[4] = { (char)(key >> 24), (char)(key >> 16), (char)(key >> 8), (char)key };
        smc_classify(key, name);
    }
}

// Every key in the table, for a machine whose table does not bisect — the
// ranged scan assumes it is sorted, and nothing documents that it must be.
static void smc_scan_all(uint32_t count)
{
    for (uint32_t index = 0; index < count; index++) {
        uint32_t key = smc_key_at(index);
        if (key == 0) {
            continue;
        }
        char name[4] = { (char)(key >> 24), (char)(key >> 16), (char)(key >> 8), (char)key };
        smc_classify(key, name);
    }
}

// Finds the sensors this model has. Runs once per process, at the first
// reading.
static void smc_discover(void)
{
    smc_param_t in, reply;
    memset(&in, 0, sizeof(in));
    in.key = smc_key_code("#KEY");
    in.data8 = SMC_CMD_READ_KEYINFO;
    if (!smc_call(&in, &reply)) {
        return;
    }

    // #KEY is the number of keys in the table, and is itself read like one.
    smc_sensor_t counter = { in.key, reply.key_info.data_type, reply.key_info.data_size };
    double total = 0;
    if (!smc_read(&counter, &total) || total <= 0 || total > 100000) {
        return;
    }
    uint32_t count = (uint32_t)total;

    smc_scan_range(count, "F0Ac", "F9Mx"); // fans
    smc_scan_range(count, "TC00", "TCzz"); // Intel CPU
    smc_scan_range(count, "TG00", "TGzz"); // Intel GPU
    smc_scan_range(count, "Te00", "Tezz"); // Apple efficiency cores
    smc_scan_range(count, "Tg00", "Tgzz"); // Apple GPU
    smc_scan_range(count, "Tp00", "Tpzz"); // Apple performance cores

    if (smc_cpu_count == 0 && smc_intel_cpu_count == 0) {
        smc_scan_all(count);
    }

    // Only when the machine has no per-core Apple sensors at all: on an Intel
    // Mac the TC.. keys are the CPU, and on Apple Silicon they are a different
    // measurement entirely — the clusters' surroundings, which read several
    // degrees cooler than the die and would understate the figure.
    if (smc_cpu_count == 0 && smc_intel_cpu_count > 0) {
        memcpy(smc_cpu, smc_intel_cpu, smc_intel_cpu_count * sizeof(smc_sensor_t));
        smc_cpu_count = smc_intel_cpu_count;
    }
}

static int smc_open(void)
{
    if (smc_state != 0) {
        return smc_state == 1;
    }
    smc_state = -1; // don't retry a failure on every sweep

    io_service_t service =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == IO_OBJECT_NULL) {
        return 0;
    }
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &smc_conn);
    IOObjectRelease(service);
    if (result != KERN_SUCCESS) {
        return 0;
    }

    smc_discover();
    if (smc_cpu_count == 0) {
        IOServiceClose(smc_conn);
        smc_conn = 0;
        return 0;
    }
    smc_state = 1;
    return 1;
}

// A sensor whose block is powered down does not report a temperature — it
// reports zero, or a single-digit figure that is not one. An idle GPU does this
// on every core it has parked, and averaging those in drags a 58 °C reading
// down to 9 °C. Nothing in a running Mac is genuinely below its room, so a
// floor around a cold room's temperature separates the two cases without ever
// discarding a real reading.
static int smc_plausible_temp(double value)
{
    return value > 10.0 && value < 150.0;
}

// The connection and the discovered key tables are process-wide state, and
// discovery is a long enough window that two threads arriving at once would
// each open a connection and enumerate. The app serialises its sweeps anyway;
// this makes the entry point safe on its own terms, at the cost of an
// uncontended lock against ~8 ms of work.
static pthread_mutex_t smc_lock = PTHREAD_MUTEX_INITIALIZER;

static int thermal_thermals_locked(thermal_thermals_t *out);

int thermal_thermals(thermal_thermals_t *out)
{
    memset(out, 0, sizeof(*out));

    pthread_mutex_lock(&smc_lock);
    int result = thermal_thermals_locked(out);
    pthread_mutex_unlock(&smc_lock);
    return result;
}

static int thermal_thermals_locked(thermal_thermals_t *out)
{
    if (!smc_open()) {
        return 0;
    }

    double sum = 0;
    double hottest = 0;
    uint32_t count = 0;
    for (uint32_t i = 0; i < smc_cpu_count; i++) {
        double value;
        if (smc_read(&smc_cpu[i], &value) && smc_plausible_temp(value)) {
            sum += value;
            if (value > hottest) {
                hottest = value;
            }
            count++;
        }
    }
    if (count == 0) {
        return 0;
    }
    out->available = 1;
    out->gpu_present = smc_gpu_count > 0 ? 1 : 0;
    out->cpu_sensor_count = count;
    out->cpu_c = sum / (double)count;
    out->cpu_max_c = hottest;

    sum = 0;
    count = 0;
    for (uint32_t i = 0; i < smc_gpu_count; i++) {
        double value;
        if (smc_read(&smc_gpu[i], &value) && smc_plausible_temp(value)) {
            sum += value;
            count++;
        }
    }
    if (count > 0) {
        out->gpu_sensor_count = count;
        out->gpu_c = sum / (double)count;
    }

    for (uint32_t i = 0; i < smc_fan_count && i < THERMAL_FAN_MAX; i++) {
        double value;
        if (smc_fan[i].key != 0 && smc_read(&smc_fan[i], &value) && value >= 0 && value < 20000) {
            out->fan_rpm[out->fan_count] = value;
            out->fan_max_rpm[out->fan_count] = smc_fan_max_rpm[i];
            out->fan_count++;
        }
    }

    return 0;
}

// getattrlist writes a packed reply whose string fields are referenced by
// offset, so the receiving struct has to be packed too.
#pragma pack(push, 1)
typedef struct {
    uint32_t        length;
    attrreference_t name;
    char            buffer[THERMAL_VOLNAME_MAX];
} volname_reply_t;
#pragma pack(pop)

int thermal_disk_info(thermal_diskinfo_t *out)
{
    memset(out, 0, sizeof(*out));

    struct statfs fs;
    if (statfs("/", &fs) != 0) {
        return -1;
    }
    out->total_bytes = (uint64_t)fs.f_blocks * (uint64_t)fs.f_bsize;
    out->free_bytes = (uint64_t)fs.f_bfree * (uint64_t)fs.f_bsize;
    out->available_bytes = (uint64_t)fs.f_bavail * (uint64_t)fs.f_bsize;

    // f_mntonname for the boot volume is just "/", so the user-facing name
    // ("Macintosh HD") has to come from the volume attributes.
    struct attrlist attrs;
    memset(&attrs, 0, sizeof(attrs));
    attrs.bitmapcount = ATTR_BIT_MAP_COUNT;
    attrs.volattr = ATTR_VOL_INFO | ATTR_VOL_NAME;

    volname_reply_t reply;
    memset(&reply, 0, sizeof(reply));

    const char *name = fs.f_mntonname;
    if (getattrlist("/", &attrs, &reply, sizeof(reply), 0) == 0
        && reply.length <= sizeof(reply)) {
        // A name longer than the buffer comes back truncated by the kernel, but
        // the offset is only trustworthy once `length` is known to fit.
        name = (const char *)&reply.name + reply.name.attr_dataoffset;
    }
    strncpy(out->name, name, THERMAL_VOLNAME_MAX - 1);
    out->name[THERMAL_VOLNAME_MAX - 1] = '\0';

    return 0;
}
