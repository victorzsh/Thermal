/**
 * The app's own icon, as vector. The two paths are lifted verbatim from
 * Design/AppIcon/Thermal.icon — the site draws the same mark the app does
 * rather than an approximation of it.
 */
export function Gauge({
  size = 96,
  className = "",
  id = "gauge",
}: {
  size?: number;
  className?: string;
  id?: string;
}) {
  const gradientId = `${id}-heat`;

  return (
    <svg
      viewBox="0 0 1024 1024"
      width={size}
      height={size}
      className={className}
      role="img"
      aria-label="Thermal"
    >
      <defs>
        <linearGradient
          id={gradientId}
          gradientUnits="userSpaceOnUse"
          x1="323.2"
          y1="739.8"
          x2="700.8"
          y2="362.2"
        >
          <stop offset="0" stopColor="var(--color-heat-cold)" />
          <stop offset="0.5" stopColor="var(--color-heat-cool)" />
          <stop offset="0.84" stopColor="var(--color-heat-warm)" />
          <stop offset="1" stopColor="var(--color-heat-hot)" />
        </linearGradient>
      </defs>

      <path
        d="M 284.0 779.0 A 322.5 322.5 0 1 1 740.0 779.0 A 55.5 55.5 0 0 1 661.6 700.6 A 211.5 211.5 0 1 0 362.4 700.6 A 55.5 55.5 0 0 1 284.0 779.0 Z"
        fill={`url(#${gradientId})`}
      />

      {/* The needle stops short of the scale rather than crossing it —
          crossing turned into a blur at small sizes. */}
      <g fill="#fff" stroke="#fff">
        <path
          d="M 512 551 L 643.0 441.1"
          strokeWidth="47"
          strokeLinecap="round"
          fill="none"
        />
        <circle cx="512" cy="551" r="49" stroke="none" />
      </g>
    </svg>
  );
}
