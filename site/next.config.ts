import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  images: {
    // The screenshots carry small UI type — process names, per-process CPU and
    // memory figures — which the default quality of 75 smears. Next 16 requires
    // every quality used to be allowlisted here.
    qualities: [75, 92],
  },
};

export default nextConfig;
