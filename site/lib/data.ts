/**
 * Every figure the site puts on screen, with where it came from.
 *
 * Rule for this file: a number only lives here if it was measured on a real
 * machine, and the conditions it was measured under travel with it. Marketing
 * copy elsewhere may summarise these, but may not invent new ones.
 */

export const RELEASE = {
  version: "0.1.0",
  // Stable filename on purpose: a versioned one under /latest/ 404s as soon
  // as the next release ships. scripts/release.sh uploads both.
  dmgUrl: "https://github.com/victorzsh/Thermal/releases/latest/download/Thermal.dmg",
  releasesUrl: "https://github.com/victorzsh/Thermal/releases",
  repoUrl: "https://github.com/victorzsh/Thermal",
  minMacOS: "14",
} as const;

/** The bench both apps were measured on, quoted wherever numbers appear. */
export const BENCH = {
  machine: "Apple Silicon, 10 cores",
  load: "~1000 processes, one simulator booted (~170 processes)",
  method:
    "CPU as a share of one core, from the delta of accumulated CPU time over 30 s. Memory is phys_footprint, not RSS — summing RSS double-counts shared framework pages.",
  conditions: "Window open, app not frontmost. Three runs each, same minute.",
} as const;

/** Cost of one collection sweep, from the project's own instrumentation. */
export const SWEEPS = [
  { label: "Full sweep", detail: "processes, ports, simulators", cost: "5.7 ms" },
  { label: "Light sweep", detail: "processes only", cost: "3.0 ms" },
  { label: "Idle sweep", detail: "machine CPU and memory", cost: "0.01 ms" },
  { label: "Temperature read", detail: "every 3 s, inside a full sweep", cost: "8.6 ms" },
] as const;

/**
 * Head-to-head, measured directly. Activity Monitor is the only comparison
 * with numbers because it is the only one of the alternatives installed on
 * every Mac — the rest were not benchmarked, and so are not given figures.
 */
export const HEAD_TO_HEAD = [
  {
    app: "Thermal",
    cpu: "2.8–2.9%",
    footprint: "47 MB",
    self: true,
  },
  {
    app: "Activity Monitor",
    cpu: "3.3–3.6%",
    footprint: "55–56 MB",
    self: false,
  },
] as const;

/** How hard it works is a function of what you can actually see. */
export const CADENCE = [
  { state: "Window focused", interval: "1 s", collection: "full" },
  { state: "Window open, backgrounded", interval: "3 s", collection: "full" },
  { state: "Menu bar popover only", interval: "1 s", collection: "full" },
  { state: "Nothing visible", interval: "5 s", collection: "CPU and memory only" },
] as const;

export const TABS = [
  {
    name: "Overview",
    body: "Machine CPU, memory and disk with history, temperature, load, swap, and a summary of what's still running.",
  },
  {
    name: "This Mac",
    body: "CPU temperature on a banded scale with advice when it's hot, uptime, battery, and what's using the machine most.",
  },
  {
    name: "Simulators",
    body: "Booted devices, expandable into each one's process tree, with Shut Down per device.",
  },
  {
    name: "Ports",
    body: "TCP and UDP ports in LISTEN state, with owner, scope, and a Free button.",
  },
  {
    name: "Processes",
    body: "Everything on the machine, with scope filters and search.",
  },
] as const;

/**
 * Feature comparison. Every cell is a capability claim, not a benchmark —
 * see HEAD_TO_HEAD for the only numbers that were actually measured.
 *
 * Pricing is deliberately a category rather than an amount: amounts go stale,
 * and a stale price on a public page is a wrong claim about someone else's
 * product.
 */
export type Support = "yes" | "no" | "partial";

export const COMPETITORS = [
  { key: "thermal", name: "Thermal", note: "Free, open source" },
  { key: "activity", name: "Activity Monitor", note: "Built into macOS" },
  { key: "istat", name: "iStat Menus", note: "Paid" },
  { key: "stats", name: "Stats", note: "Free, open source" },
  { key: "cmm", name: "CleanMyMac", note: "Paid, subscription" },
] as const;

export const COMPARISON: {
  feature: string;
  detail?: string;
  values: Record<string, Support | string>;
}[] = [
  {
    feature: "Built for",
    values: {
      thermal: "Dev-time cleanup",
      activity: "General processes",
      istat: "General system stats",
      stats: "General system stats",
      cmm: "Cleaning and optimising",
    },
  },
  {
    feature: "iOS simulator process trees",
    detail: "Booted devices grouped with the processes each one owns",
    values: { thermal: "yes", activity: "no", istat: "no", stats: "no", cmm: "no" },
  },
  {
    feature: "LISTEN-ing ports with owner",
    detail: "And a button to free the port",
    values: { thermal: "yes", activity: "no", istat: "no", stats: "no", cmm: "no" },
  },
  {
    feature: "CPU temperature and fans",
    values: { thermal: "yes", activity: "no", istat: "yes", stats: "yes", cmm: "partial" },
  },
  {
    feature: "Menu bar readout",
    values: { thermal: "yes", activity: "no", istat: "yes", stats: "yes", cmm: "yes" },
  },
  {
    feature: "Terminate from the same view",
    values: { thermal: "yes", activity: "yes", istat: "partial", stats: "no", cmm: "partial" },
  },
  {
    feature: "Runs without a background helper",
    values: { thermal: "yes", activity: "yes", istat: "no", stats: "yes", cmm: "no" },
  },
  {
    feature: "Source you can read",
    values: { thermal: "yes", activity: "no", istat: "no", stats: "yes", cmm: "no" },
  },
];
