import type { NextConfig } from "next";

// The site is deployed twice, and the two targets need incompatible builds.
// Vercel runs it as a normal Next app; GitHub Pages serves a static export
// from a project subpath, where no image optimiser exists and every URL has
// to carry /Thermal. The workflow in .github/workflows sets this; Vercel does
// not, so its build stays exactly as it was.
const isGitHubPages = process.env.GITHUB_PAGES === "true";

const nextConfig: NextConfig = {
  images: {
    // The screenshots carry small UI type — process names, per-process CPU and
    // memory figures — which the default quality of 75 smears. Next 16 requires
    // every quality used to be allowlisted here.
    qualities: [75, 92],
    // A static export has no server to resize on request. The screenshots are
    // pre-encoded as WebP (108 KB and 38 KB) precisely so this costs nothing:
    // serving them whole is lighter than what the optimiser returned for the
    // PNGs they replaced.
    ...(isGitHubPages && { unoptimized: true }),
  },
  ...(isGitHubPages && {
    output: "export",
    basePath: "/Thermal",
    assetPrefix: "/Thermal",
  }),
};

export default nextConfig;
