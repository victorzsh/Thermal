import { COMPARISON, COMPETITORS, type Support } from "@/lib/data";

function Mark({ value }: { value: Support }) {
  if (value === "yes") {
    return (
      <>
        <svg
          viewBox="0 0 16 16"
          className="mx-auto h-4 w-4 text-heat-warm"
          aria-hidden="true"
        >
          <path
            d="M3.5 8.5 L6.5 11.5 L12.5 4.5"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.75"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
        <span className="sr-only">Yes</span>
      </>
    );
  }

  if (value === "partial") {
    return (
      <>
        <span
          aria-hidden="true"
          className="mx-auto block h-1.5 w-1.5 rounded-full bg-fg-faint"
        />
        <span className="sr-only">Partial</span>
      </>
    );
  }

  return (
    <>
      <span aria-hidden="true" className="text-fg-faint">
        —
      </span>
      <span className="sr-only">No</span>
    </>
  );
}

export function Comparison() {
  return (
    <div className="-mx-6 overflow-x-auto px-6 sm:mx-0 sm:px-0">
      <table className="w-full min-w-[46rem] border-collapse text-left">
        <thead>
          <tr className="border-b border-ink-line">
            <th scope="col" className="w-[30%] py-4 pr-4 align-bottom">
              <span className="sr-only">Feature</span>
            </th>
            {COMPETITORS.map((c) => (
              <th
                key={c.key}
                scope="col"
                className={[
                  "px-3 py-4 align-bottom text-center",
                  c.key === "thermal" ? "rounded-t-lg bg-ink-raised" : "",
                ].join(" ")}
              >
                <span
                  className={[
                    "block text-[0.9rem] font-medium",
                    c.key === "thermal" ? "text-fg" : "text-fg-muted",
                  ].join(" ")}
                >
                  {c.name}
                </span>
                <span className="mt-1 block text-[0.7rem] font-normal text-fg-faint">
                  {c.note}
                </span>
              </th>
            ))}
          </tr>
        </thead>

        <tbody>
          {COMPARISON.map((row) => (
            <tr key={row.feature} className="border-b border-ink-line/70">
              <th scope="row" className="py-4 pr-4 font-normal align-top">
                <span className="block text-[0.9rem] text-fg">{row.feature}</span>
                {row.detail && (
                  <span className="mt-0.5 block text-[0.78rem] leading-snug text-fg-faint">
                    {row.detail}
                  </span>
                )}
              </th>

              {COMPETITORS.map((c) => {
                const value = row.values[c.key];
                const isSupport =
                  value === "yes" || value === "no" || value === "partial";

                return (
                  <td
                    key={c.key}
                    className={[
                      "px-3 py-4 text-center align-top",
                      c.key === "thermal" ? "bg-ink-raised" : "",
                    ].join(" ")}
                  >
                    {isSupport ? (
                      <Mark value={value as Support} />
                    ) : (
                      <span
                        className={[
                          "text-[0.8rem] leading-snug",
                          c.key === "thermal" ? "text-fg" : "text-fg-muted",
                        ].join(" ")}
                      >
                        {value}
                      </span>
                    )}
                  </td>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
