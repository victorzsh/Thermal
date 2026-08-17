# Thermal

Native macOS monitor for what's left running during development:
iOS simulators, LISTEN-ing ports, and dev processes — with CPU and memory for
each one, and the option to terminate any of it right from there.

The collection core is written in Rust and talks directly to the kernel (`sysctl`,
`libproc`, `mach`). No `ps`, `lsof`, or `xcrun simctl` runs during
sampling — no `fork`, no text parsing on the hot path. The
interface is SwiftUI/AppKit.

## Build

Requires macOS 14+, Xcode Command Line Tools, and Rust.

```bash
./scripts/build.sh --run
```

The script compiles the Rust core, links the Swift app, assembles `build/Thermal.app`, and signs
it with an ad-hoc signature (required on Apple Silicon; no
developer account needed). Use `--install` to copy it to `/Applications`.

If Rust isn't installed:

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

A full Xcode install or `xcodebuild` isn't required — the Command Line Tools SDK
already ships SwiftUI and AppKit, and the build uses only SwiftPM. Xcode is only used,
if installed, for `simctl shutdown` when shutting down a simulator.

## Download

Prebuilt DMGs are on the [Releases page](https://github.com/victorzsh/Thermal/releases) —
download, open, and drag Thermal into Applications.

Builds aren't notarized (that needs a paid Apple Developer account), so the
first launch will get a Gatekeeper warning. Right-click the app → Open, or:

```bash
xattr -d com.apple.quarantine /Applications/Thermal.app
```

## Updates

Thermal checks for updates automatically (once a day, via
[Sparkle](https://sparkle-project.org)) and offers a `Check for Updates…` menu
item. Updates are downloaded from the DMGs and `appcast.xml` published on the
[Releases page](https://github.com/victorzsh/Thermal/releases) and verified
with an EdDSA signature before installing — nothing is fetched from anywhere
else.

To cut a release:

```bash
./scripts/release.sh 0.2.0 "What changed in this release"
```

This bumps the version in `Info.plist`, builds and packages the DMG, signs it
for Sparkle, updates `appcast.xml`, tags and pushes, and publishes a GitHub
release with the DMG and appcast attached. Set `CODESIGN_IDENTITY` (and
optionally `NOTARY_PROFILE`) beforehand for a Developer ID-signed,
notarized build — see the top of `scripts/build.sh` and `scripts/make-dmg.sh`.

## What it shows

| Tab | Content |
|---|---|
| Overview | Machine CPU, memory and disk with history, CPU temperature, load, swap, and a summary of simulators and dev processes |
| This Mac | CPU temperature on a banded scale with advice when it is hot, uptime, battery, and what is using the machine most |
| Simulators | Booted devices, expandable into each one's process tree, with "Shut Down" per device |
| Ports | TCP/UDP ports in LISTEN state, with owner, scope (localhost vs. all interfaces), and "Free" |
| Processes | All processes on the machine, with scope filters and search |

## Runtime cost

Measured on this machine (M-series, 10 cores, ~1000 processes, one simulator
booted with ~170 processes):

| Sweep | Cost |
|---|---|
| Full sweep (processes + ports + simulators) | ~5.7 ms |
| Light sweep (processes only) | ~3.0 ms |
| Idle sweep (machine CPU/memory only) | ~0.01 ms |
| Temperature read (every 3 s, inside a full sweep) | ~8.6 ms |
| Conversion to the Swift side | ~0.2 ms |

The temperature read is the most expensive thing in a sweep and the reason it
has a cadence of its own — see [Temperatures](#temperatures).

App's own consumption, in % of **one** core (≈ a tenth of that across the whole
machine), measured by delta of accumulated CPU time:

| State | CPU | Footprint |
|---|---|---|
| Window open and focused (1 s) | ~3.8% | 45–90 MB |
| Window open, app backgrounded (3 s) | ~2.5% | 45–90 MB |

The temperature read adds ~0.3 percentage points to those while the window is
open, and nothing at all when it is closed — it is the one collector skipped
outside a full sweep.

The Rust collection accounts for less than 1 percentage point of that; the rest is
SwiftUI redrawing. For comparison, Apple's Activity Monitor sits in the same
range with its window open.

With everything closed the app only does an idle sweep of 0.01 ms every 5 s, so the
cost is dominated by redrawing the menu bar text.

Sampling frequency and depth follow what's currently visible:

| State | Interval | Collection |
|---|---|---|
| Window focused | 1 s | full |
| Window open, app backgrounded | 3 s | full |
| Only the menu bar popover | 1 s | full |
| Nothing visible | 5 s | machine CPU/memory only |

## Temperatures

The die temperatures and the fan speeds come from the **SMC**, the controller
that drives the fans, through its IOKit user client. There is no public API for
this: the IOKit registry carries the battery but no thermal sensor, and
`powermetrics` is a root-only tool that would mean a subprocess per sweep. The
user client itself is readable unprivileged, which is what makes reading it
viable at all.

Which four-character keys hold the CPU depends on the chip:

| Machine | Keys |
|---|---|
| Apple Silicon | `Tp..` per performance core, `Te..` per efficiency core |
| Intel | `TC0P` proximity, `TC0D`/`TC0E`/`TC0F` die, `TCXC` package |

The headline figure is the **mean over those sensors** — 33 of them on the
machine this was written on — with the hottest single one shown next to it,
because throttling follows the peak rather than the average. `Tg..` is the GPU
and `F<n>Ac` the fans.

Three details are load-bearing:

- **The key table is bisected, not walked.** Every SMC key is a round trip to a
  real microcontroller at ~0.2 ms, and the table has ~2000 entries: enumerating
  it takes half a second. The table is sorted, so the first entry of each family
  is found by binary search and only that stretch is read — 49 ms instead of
  478. A machine whose table does not bisect falls back to the full walk.
- **It is read every 3 seconds, and only during a full sweep.** A full reading
  costs ~8.6 ms, more than the rest of a sweep put together, and the die's own
  thermal mass means it takes seconds to move a degree. With nothing on screen
  the sensors are not read at all, so the idle sweep stays at 0.01 ms.
- **Readings below 10 °C are discarded.** A sensor whose block is powered down
  does not report a temperature — it reports zero, or a single digit. An idle
  GPU does this on every core it has parked, and averaging those in drags a
  58 °C reading down to 9 °C. Nothing in a running Mac is genuinely colder than
  the room it is in, so the floor separates the two cases without ever throwing
  away a real reading. The interface says "Idle" for a GPU in that state rather
  than hiding the row.

The bands the reading is drawn on — cool below 45 °C, normal to 70, warm to 85,
hot above it — are set against the *mean*. Individual cores run 10-15 °C above
it under load, so bands taken from peak figures would read as alarming on a
machine that is merely busy.

`ProcessInfo.thermalState` is shown next to it, and is a different thing: not a
temperature but macOS's own verdict, the state it acts on when it decides to
slow the chip down.

## Freeing memory

"Free Up Memory" runs **`/usr/sbin/purge`**, the system's own tool for returning
cached and compressed pages to the free pool. Nothing is quit and no running app
is interrupted; the cost is that reads which were being served from cache go
back to the disk for a while.

`purge` is `root:wheel` and not setuid, and the sysctls behind `memory_pressure`
are root-only too, so there is no unprivileged path to this. Thermal asks for
authorisation on every run through `do shell script … with administrator
privileges`, which puts the app's own name on the dialog. A privileged helper
would trade that for a permission held permanently, which is a bad deal for a
few seconds of use a day.

What Thermal deliberately does not do is the trick the "memory cleaner" apps
use — allocating a large block to force everything else out. That lowers the
used figure by pushing live working sets into swap, and leaves the machine
slower than doing nothing would have.

The number reported afterwards is the change in **free** memory, not in "memory
used". A purge converts cache into free pages, and "used" already excludes the
reclaimable cache, so quoting it would show a rounding error after a run that
genuinely freed gigabytes.

## Terminating processes

Every action asks for confirmation. Thermal sends **SIGTERM** and waits ~3 s; if the
process survives, it offers SIGKILL — escalation is never automatic.

The core refuses signals for PID ≤ 1 and for other users' processes, even if
the interface requests it. Other users' processes appear in the list with a
lock icon: the kernel denies their task port to an unprivileged process, so
CPU, memory, and threads show as `—` instead of zero.

## Logo

A load gauge reading into the hot end of its scale. The scale runs blue → amber
→ red, which is where the name comes from, and the needle stops short of it so
the mark survives being 16 px in a Finder list.

It is an Icon Composer document,
[Design/AppIcon/Thermal.icon](Design/AppIcon/Thermal.icon), with native Liquid
Glass — the specular, translucency, and shadow are settings in its `icon.json`,
not effects painted into the artwork. The two layers (`scale.svg`,
`needle.svg`) are deliberately flat for that reason: baking a glow or a drop
shadow into them would double up with the treatment the system applies. Open
the document in Icon Composer to edit by hand, but note that both it and the
layers are generated by
[scripts/build-icon.py](scripts/build-icon.py), which will overwrite changes.

To regenerate [Resources/AppIcon.icns](Resources/AppIcon.icns), referenced in
`Info.plist` via `CFBundleIconFile`:

```bash
./scripts/make-icon.sh
```

That renders every size the `.icns` needs through `ictool` — Icon Composer's
command-line half, so the glass pass is the real one and no GUI is involved —
and packs them with `iconutil`. `scripts/build.sh` only copies the `.icns`, so
run this whenever the icon changes.

Two details are load-bearing:

- **The scale is a closed outline, not a stroked arc.** Icon Composer's glass
  pass derives its shape from the path and closes an open one, which drew a
  chord straight across the gauge's mouth.
- **The renders are inset before packing**
  ([scripts/inset-icon.swift](scripts/inset-icon.swift)). `ictool` renders
  macOS icons edge to edge, since an `.icon` is inset by the system. An `.icns`
  is not, and macOS 26 reads a full-bleed one as artwork to be re-plated,
  drawing its own light plate around it.

## Structure

```
crates/thermal-core/      Rust collection core
  csrc/thermal_shim.c     kernel structs live in C, where the compiler
                          guarantees layout (kinfo_proc, socket_fdinfo, ...);
                          also the SMC client behind the temperatures
  src/procs.rs            enumeration and CPU by delta between sweeps
  src/ports.rs            LISTEN-ing sockets via proc_pidfdinfo
  src/sim.rs              CoreSimulator devices + assignment by PPID tree
  src/sampler.rs          one sweep, plus the caches for ports, disk and
                          temperatures, each on its own cadence
  src/ffi.rs              snapshot in C ABI, with explicit ownership
  src/bin/probe.rs        terminal probe to validate against ps/lsof
Sources/CThermal/         header + modulemap consumed by Swift
Sources/Thermal/          SwiftUI app
```

### Details worth knowing

- **Per-process CPU** comes from `pti_total_user + pti_total_system`, which are in
  units of *mach absolute time*, not nanoseconds. Without the conversion via
  `mach_timebase_info` (125/3 ns per unit on Apple Silicon), every value comes out
  ~42× too small. The conversion lives in `timebase_ns_per_tick()`.
- **Per-process memory** is `ri_phys_footprint`, not RSS. Summing RSS across a
  simulator's process tree counts the runtime's shared pages hundreds of
  times over — it came out to 12.5 GB for a device that in practice uses ~2.3 GB.
- **Enumeration is via `sysctl(KERN_PROC_ALL)`**, not `proc_listpids`. The kernel
  denies `proc_pidinfo` for other users' processes — including the
  BSD-only variant — so using libproc as the primary source hid ~200 processes.
- **Disk usage is measured against `f_bavail`, not `f_bfree`.** The blocks the
  kernel reserves for root are not space the user can spend, and counting them
  as free overstates what is left by several GB. On an APFS boot drive the
  system and data volumes share one container, so `statfs("/")` already reports
  the whole machine's figures. It is sampled on a 10 s cadence of its own —
  free space moves in minutes, and `getattrlist` on the volume is the one call
  in a sweep that can touch the disk.
- **Simulators** are linked to their processes via `launchd_sim`'s argv, which
  contains the device's UUID. The runtime's ~170 daemons live in the shared
  runtime root and carry no UUID at all, so the PPID tree is the only
  reliable link.

## Verification

```bash
cargo test                              # unit tests + real kill tests
cargo run --release --bin thermal-probe # dump a snapshot to the terminal
```

The probe exists to check the numbers against canonical sources:

```bash
lsof -nP -iTCP -sTCP:LISTEN     # should match the ports section
ps -Ao pid,pcpu,rss,comm -r     # should match the top CPU consumers
```

The temperatures have no unprivileged tool to check against — that is why they
are read from the SMC directly. What can be checked is the direction:

```bash
sudo powermetrics -n1 -s thermal --hide-cpu-duty-cycle
```

`tests/thermals.rs` covers the rest against the machine running it: a mean
inside the range a working Mac can be in, a peak at or above that mean, fans
under their own ceiling, and two readings a moment apart that agree — which is
what catches a fixed-point type decoded as the wrong one.

`THERMAL_TRACE=1 ./build/Thermal.app/Contents/MacOS/Thermal` prints the cost of
each sweep to stderr.
