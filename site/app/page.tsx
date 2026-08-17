import Image from "next/image";
// Imported rather than referenced by path: a string src is emitted verbatim,
// which drops the /Thermal basePath the GitHub Pages build needs. Importing
// also carries the intrinsic dimensions, so they can't drift from the file.
import menubarShot from "@/assets/thermal-menubar.webp";
import overviewShot from "@/assets/thermal-overview.webp";
import { Gauge } from "@/components/Gauge";
import { Comparison } from "@/components/Comparison";
import {
  BENCH,
  CADENCE,
  HEAD_TO_HEAD,
  RELEASE,
  SWEEPS,
  TABS,
} from "@/lib/data";

function SectionHeading({
  eyebrow,
  title,
  lede,
}: {
  eyebrow: string;
  title: string;
  lede?: string;
}) {
  return (
    <div className="max-w-2xl">
      <p className="font-mono text-[0.7rem] uppercase tracking-[0.18em] text-fg-faint">
        {eyebrow}
      </p>
      <h2 className="mt-3 text-balance text-2xl font-medium tracking-tight text-fg sm:text-[1.75rem]">
        {title}
      </h2>
      {lede && (
        <p className="mt-3 text-pretty text-[0.95rem] leading-relaxed text-fg-muted">
          {lede}
        </p>
      )}
    </div>
  );
}

function DownloadButton({ subtle = false }: { subtle?: boolean }) {
  return (
    <a
      href={RELEASE.dmgUrl}
      className={
        subtle
          ? "inline-flex items-center rounded-lg border border-ink-line px-5 py-2.5 text-sm font-medium text-fg transition-colors hover:border-fg-faint hover:bg-ink-raised"
          : "inline-flex items-center rounded-lg bg-fg px-5 py-2.5 text-sm font-medium text-ink transition-opacity hover:opacity-90"
      }
    >
      Download for macOS
    </a>
  );
}

export default function Home() {
  return (
    <>
      <header className="sticky top-0 z-40 border-b border-ink-line/70 bg-ink/85 backdrop-blur">
        <nav className="mx-auto flex max-w-5xl items-center justify-between px-6 py-4">
          <span className="flex items-center gap-2.5">
            <Gauge size={22} id="nav" />
            <span className="text-[0.95rem] font-medium tracking-tight">
              Thermal
            </span>
          </span>
          <span className="flex items-center gap-6 text-sm">
            <a
              href="#compare"
              className="hidden text-fg-muted transition-colors hover:text-fg sm:inline"
            >
              Compare
            </a>
            <a
              href="#cost"
              className="hidden text-fg-muted transition-colors hover:text-fg sm:inline"
            >
              Cost
            </a>
            <a
              href={RELEASE.repoUrl}
              className="text-fg-muted transition-colors hover:text-fg"
            >
              Source
            </a>
          </span>
        </nav>
      </header>

      <main id="main">
        {/* Hero */}
        <section className="mx-auto max-w-5xl px-6 pb-20 pt-20 sm:pt-28">
          <Gauge size={72} id="hero" className="mb-10" />

          <h1 className="max-w-3xl text-balance text-4xl font-medium leading-[1.1] tracking-tight sm:text-[3.25rem]">
            See what&rsquo;s still running.
          </h1>

          <p className="mt-6 max-w-xl text-pretty text-[1.05rem] leading-relaxed text-fg-muted">
            The iOS simulators, listening ports and dev processes left over from
            a day&rsquo;s work — what each one costs in CPU and memory, and a way
            to end it, without leaving the window.
          </p>

          <div className="mt-9 flex flex-wrap items-center gap-3">
            <DownloadButton />
            <a
              href={RELEASE.repoUrl}
              className="inline-flex items-center rounded-lg border border-ink-line px-5 py-2.5 text-sm font-medium text-fg transition-colors hover:border-fg-faint hover:bg-ink-raised"
            >
              View source
            </a>
          </div>

          <p className="mt-5 font-mono text-[0.75rem] leading-relaxed text-fg-faint">
            v{RELEASE.version} · 3.1 MB · macOS {RELEASE.minMacOS} or later ·
            Apple&nbsp;Silicon · signed and notarised
          </p>
        </section>

        {/* The app itself. Given room to breathe rather than shrunk into a
            column — it is the most convincing thing on the page. */}
        <section className="mx-auto max-w-6xl px-6 pb-24">
          <figure>
            <div className="overflow-hidden rounded-xl ring-1 ring-white/10 shadow-2xl shadow-black/60">
              <Image
                src={overviewShot}
                alt="Thermal's Overview tab: CPU, memory and disk with history, CPU temperature, load, swap and listening ports, above a list of running development processes with their CPU and memory."
                priority
                quality={92}
                sizes="(max-width: 1152px) 100vw, 1152px"
                className="h-auto w-full"
              />
            </div>
            <figcaption className="mt-4 text-[0.8rem] leading-relaxed text-fg-faint">
              The Overview tab. Everything above is one sweep of the machine —
              the dev processes at the bottom are the ones you meant to close
              hours ago.
            </figcaption>
          </figure>
        </section>

        {/* Headline numbers */}
        <section className="border-y border-ink-line bg-ink-raised/40">
          <div className="mx-auto grid max-w-5xl grid-cols-1 divide-y divide-ink-line sm:grid-cols-3 sm:divide-x sm:divide-y-0">
            {[
              { figure: "5.7 ms", label: "A full sweep of processes, ports and simulators" },
              { figure: "47 MB", label: "Memory footprint with the window open" },
              { figure: "2.8%", label: "Of one core — a tenth of that across the machine" },
            ].map((stat) => (
              <div key={stat.figure} className="px-6 py-8">
                <p className="tnum font-mono text-2xl text-fg">{stat.figure}</p>
                <p className="mt-2 text-pretty text-[0.85rem] leading-relaxed text-fg-muted">
                  {stat.label}
                </p>
              </div>
            ))}
          </div>
        </section>

        {/* What it shows */}
        <section className="mx-auto max-w-5xl px-6 py-24">
          <SectionHeading
            eyebrow="What it shows"
            title="Five views, one window."
            lede="Thermal is built around the things that pile up while you work — not a general dashboard that happens to list them."
          />

          <ul className="mt-12 divide-y divide-ink-line border-t border-ink-line">
            {TABS.map((tab) => (
              <li
                key={tab.name}
                className="grid grid-cols-1 gap-2 py-6 sm:grid-cols-[10rem_1fr] sm:gap-8"
              >
                <span className="text-[0.95rem] font-medium text-fg">
                  {tab.name}
                </span>
                <span className="text-pretty text-[0.92rem] leading-relaxed text-fg-muted">
                  {tab.body}
                </span>
              </li>
            ))}
          </ul>
        </section>

        {/* Menu bar */}
        <section className="border-t border-ink-line">
          <div className="mx-auto grid max-w-5xl items-center gap-12 px-6 py-24 lg:grid-cols-2 lg:gap-16">
            <div>
              <p className="font-mono text-[0.7rem] uppercase tracking-[0.18em] text-fg-faint">
                Without the window
              </p>
              <h2 className="mt-3 text-balance text-2xl font-medium tracking-tight sm:text-[1.75rem]">
                Most of the time it&rsquo;s two numbers in the menu bar.
              </h2>
              <p className="mt-4 text-pretty text-[0.95rem] leading-relaxed text-fg-muted">
                CPU and memory sit next to the clock. Open the popover for
                temperature, what&rsquo;s using the machine most, and how many
                simulators and ports are still up.
              </p>
              <p className="mt-4 text-pretty text-[0.95rem] leading-relaxed text-fg-muted">
                Freeing memory, shutting every simulator down, and quitting are
                all one click from here.
              </p>
            </div>

            <figure className="justify-self-center lg:justify-self-end">
              <div className="overflow-hidden rounded-xl ring-1 ring-white/10 shadow-2xl shadow-black/60">
                <Image
                  src={menubarShot}
                  alt="Thermal's menu bar popover: CPU and memory percentages in the menu bar, and a panel with CPU and memory history, CPU temperature, counts of simulators, TCP ports and free disk, a list of the heaviest processes, and actions to open the window, free up memory, shut down all simulators and quit."
                  quality={92}
                  sizes="(max-width: 1024px) 90vw, 380px"
                  className="h-auto w-full max-w-[380px]"
                />
              </div>
            </figure>
          </div>
        </section>

        {/* Comparison */}
        <section
          id="compare"
          className="border-y border-ink-line bg-ink-raised/40"
        >
          <div className="mx-auto max-w-5xl px-6 py-24">
            <SectionHeading
              eyebrow="Against the alternatives"
              title="Most Mac monitors watch the machine. This one watches your work."
              lede="iStat Menus and Stats are good at what they do, and CleanMyMac is a different kind of tool entirely. None of them know what a booted simulator is, or which process is holding port 3000."
            />

            <div className="mt-12">
              <Comparison />
            </div>

            <p className="mt-8 max-w-2xl text-[0.8rem] leading-relaxed text-fg-faint">
              Capability comparison, current as of {RELEASE.version}. Pricing is
              given as a category rather than an amount, because amounts go stale.
              Only Activity Monitor was benchmarked head-to-head — see below for
              why, and for the method.
            </p>
          </div>
        </section>

        {/* Cost */}
        <section id="cost" className="mx-auto max-w-5xl px-6 py-24">
          <SectionHeading
            eyebrow="What it costs you"
            title="A monitor that measures performance has to answer for its own."
            lede="Thermal reads the kernel directly — sysctl, libproc, mach — instead of shelling out to ps, lsof or simctl. No fork, no text parsing on the hot path."
          />

          {/* Head to head */}
          <div className="mt-12">
            <h3 className="text-[0.95rem] font-medium text-fg">
              Measured against Activity Monitor
            </h3>
            <p className="mt-2 max-w-2xl text-[0.88rem] leading-relaxed text-fg-muted">
              Both apps running at once on the same machine, in the same state:
              window open, app not frontmost.
            </p>

            <div className="mt-6 overflow-hidden rounded-xl border border-ink-line">
              <table className="w-full border-collapse text-left text-sm">
                <thead>
                  <tr className="border-b border-ink-line bg-ink-raised/60">
                    <th scope="col" className="px-5 py-3 font-medium text-fg-muted">
                      App
                    </th>
                    <th scope="col" className="px-5 py-3 font-medium text-fg-muted">
                      CPU, share of one core
                    </th>
                    <th scope="col" className="px-5 py-3 font-medium text-fg-muted">
                      Memory footprint
                    </th>
                  </tr>
                </thead>
                <tbody>
                  {HEAD_TO_HEAD.map((row) => (
                    <tr
                      key={row.app}
                      className={[
                        "border-b border-ink-line/70 last:border-b-0",
                        row.self ? "bg-ink-raised" : "",
                      ].join(" ")}
                    >
                      <td className="px-5 py-4 text-fg">{row.app}</td>
                      <td className="tnum px-5 py-4 font-mono text-fg">
                        {row.cpu}
                      </td>
                      <td className="tnum px-5 py-4 font-mono text-fg">
                        {row.footprint}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            <p className="mt-4 max-w-2xl text-[0.8rem] leading-relaxed text-fg-faint">
              Activity Monitor is the only alternative with numbers here — it
              ships on every Mac, so it was the one that could be measured side
              by side. iStat Menus, Stats and CleanMyMac weren&rsquo;t
              benchmarked, so they get no figures.
            </p>
          </div>

          {/* Sweeps */}
          <div className="mt-16 grid gap-12 lg:grid-cols-2">
            <div>
              <h3 className="text-[0.95rem] font-medium text-fg">
                Cost of one sweep
              </h3>
              <dl className="mt-5 divide-y divide-ink-line border-t border-ink-line">
                {SWEEPS.map((s) => (
                  <div
                    key={s.label}
                    className="flex items-baseline justify-between gap-6 py-3.5"
                  >
                    <dt>
                      <span className="block text-[0.9rem] text-fg">
                        {s.label}
                      </span>
                      <span className="block text-[0.78rem] text-fg-faint">
                        {s.detail}
                      </span>
                    </dt>
                    <dd className="tnum shrink-0 font-mono text-[0.9rem] text-fg">
                      {s.cost}
                    </dd>
                  </div>
                ))}
              </dl>
            </div>

            <div>
              <h3 className="text-[0.95rem] font-medium text-fg">
                It works as hard as you can see
              </h3>
              <p className="mt-2 text-[0.88rem] leading-relaxed text-fg-muted">
                Sampling depth follows what&rsquo;s actually on screen. With
                nothing visible, it stops collecting almost everything.
              </p>
              <dl className="mt-5 divide-y divide-ink-line border-t border-ink-line">
                {CADENCE.map((c) => (
                  <div
                    key={c.state}
                    className="flex items-baseline justify-between gap-6 py-3.5"
                  >
                    <dt>
                      <span className="block text-[0.9rem] text-fg">
                        {c.state}
                      </span>
                      <span className="block text-[0.78rem] text-fg-faint">
                        {c.collection}
                      </span>
                    </dt>
                    <dd className="tnum shrink-0 font-mono text-[0.9rem] text-fg">
                      {c.interval}
                    </dd>
                  </div>
                ))}
              </dl>
            </div>
          </div>

          {/* Method */}
          <div className="mt-16 rounded-xl border border-ink-line bg-ink-raised/40 p-6">
            <h3 className="font-mono text-[0.7rem] uppercase tracking-[0.18em] text-fg-faint">
              Method
            </h3>
            <dl className="mt-4 grid gap-4 text-[0.85rem] leading-relaxed sm:grid-cols-2">
              <div>
                <dt className="text-fg-muted">Machine</dt>
                <dd className="mt-1 text-fg">{BENCH.machine}</dd>
              </div>
              <div>
                <dt className="text-fg-muted">Under</dt>
                <dd className="mt-1 text-fg">{BENCH.load}</dd>
              </div>
              <div className="sm:col-span-2">
                <dt className="text-fg-muted">How</dt>
                <dd className="mt-1 text-pretty text-fg">{BENCH.method}</dd>
              </div>
              <div className="sm:col-span-2">
                <dt className="text-fg-muted">Conditions</dt>
                <dd className="mt-1 text-fg">{BENCH.conditions}</dd>
              </div>
            </dl>
            <p className="mt-5 text-[0.8rem] leading-relaxed text-fg-faint">
              Your machine will differ. The collection core and its
              instrumentation are both in the repository, so you can run this
              yourself.
            </p>
          </div>
        </section>

        {/* How it works */}
        <section className="border-y border-ink-line bg-ink-raised/40">
          <div className="mx-auto max-w-5xl px-6 py-24">
            <SectionHeading
              eyebrow="How it’s built"
              title="A Rust core that talks to the kernel, and a SwiftUI window."
            />
            <div className="mt-10 grid gap-10 sm:grid-cols-3">
              {[
                {
                  title: "No subprocesses",
                  body: "Collection goes through sysctl, libproc and mach. Nothing forks a shell to parse the output of ps or lsof while you watch.",
                },
                {
                  title: "Temperatures from the SMC",
                  body: "Die temperature and fan speed come from the SMC's IOKit user client, read unprivileged — not from a root-only powermetrics subprocess.",
                },
                {
                  title: "Updates you can verify",
                  body: "Updates arrive through Sparkle from the project's own releases, checked against an EdDSA signature before anything is installed.",
                },
              ].map((item) => (
                <div key={item.title}>
                  <h3 className="text-[0.92rem] font-medium text-fg">
                    {item.title}
                  </h3>
                  <p className="mt-2 text-pretty text-[0.88rem] leading-relaxed text-fg-muted">
                    {item.body}
                  </p>
                </div>
              ))}
            </div>
          </div>
        </section>

        {/* Download */}
        <section className="mx-auto max-w-5xl px-6 py-28">
          <div className="flex flex-col items-start gap-8 sm:flex-row sm:items-center sm:justify-between">
            <div className="max-w-md">
              <h2 className="text-balance text-2xl font-medium tracking-tight sm:text-[1.75rem]">
                Free, and open from top to bottom.
              </h2>
              <p className="mt-3 text-pretty text-[0.95rem] leading-relaxed text-fg-muted">
                Drag it into Applications and it&rsquo;s installed. It updates
                itself from here on.
              </p>
            </div>
            <div className="flex flex-col items-start gap-3">
              <DownloadButton />
              <a
                href={RELEASE.releasesUrl}
                className="font-mono text-[0.75rem] text-fg-faint underline-offset-4 transition-colors hover:text-fg-muted hover:underline"
              >
                All releases and changelog
              </a>
            </div>
          </div>
        </section>
      </main>

      <footer className="border-t border-ink-line">
        <div className="mx-auto flex max-w-5xl flex-col gap-4 px-6 py-10 sm:flex-row sm:items-center sm:justify-between">
          <span className="flex items-center gap-2.5 text-[0.85rem] text-fg-faint">
            <Gauge size={18} id="footer" />
            Thermal — a native macOS monitor for development work.
          </span>
          <a
            href={RELEASE.repoUrl}
            className="text-[0.85rem] text-fg-faint transition-colors hover:text-fg"
          >
            GitHub
          </a>
        </div>
      </footer>
    </>
  );
}
