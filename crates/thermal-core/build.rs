fn main() {
    println!("cargo:rerun-if-changed=csrc/thermal_shim.c");
    println!("cargo:rerun-if-changed=csrc/thermal_shim.h");

    cc::Build::new()
        .file("csrc/thermal_shim.c")
        .include("csrc")
        .opt_level(3)
        .warnings(true)
        // Must match the Swift package's platform floor, or the linker warns
        // that the C objects target a newer macOS than the app it goes into.
        .flag("-mmacosx-version-min=14.0")
        .compile("thermal_shim");

    // The battery comes out of the IOKit registry, which lives in a framework.
    // These apply to cargo-built binaries (the probe and the tests); the app
    // itself links the same two frameworks through Package.swift.
    println!("cargo:rustc-link-lib=framework=IOKit");
    println!("cargo:rustc-link-lib=framework=CoreFoundation");
}
