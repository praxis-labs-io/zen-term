use std::env;
use std::path::PathBuf;

fn main() {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let prefix = env::var("GHOSTTY_PREFIX")
        .map(PathBuf::from)
        .unwrap_or_else(|_| manifest_dir.join("../../.build/linux-ghostty/ghostty-prefix"));

    let include_dir = prefix.join("include");
    let lib_dir = prefix.join("lib");

    println!("cargo:rerun-if-changed=src/ghostty_shim.c");
    println!("cargo:rerun-if-env-changed=GHOSTTY_PREFIX");

    cc::Build::new()
        .file("src/ghostty_shim.c")
        .include(&include_dir)
        .flag("-std=c11")
        .flag("-Wall")
        .flag("-Wextra")
        .compile("ghostty_shim");

    println!("cargo:rustc-link-search=native={}", lib_dir.display());
    println!("cargo:rustc-link-lib=dylib=ghostty");
    println!("cargo:rustc-link-arg=-Wl,-rpath,{}", lib_dir.display());
}
