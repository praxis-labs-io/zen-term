use std::{env, path::PathBuf, process::Command};

fn main() {
    println!("cargo:rerun-if-env-changed=GHOSTTY_PREFIX");
    let prefix = env::var_os("GHOSTTY_PREFIX")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                .join("../../../../.build/linux-ghostty/ghostty-prefix")
        })
        .canonicalize()
        .expect("run bin/build-linux-ghostty or set GHOSTTY_PREFIX");
    let lib = prefix.join("lib");
    for file in [
        "src/ghostty_shim.c",
        "src/gtk_keyboard.c",
        "src/gtk_keyboard.h",
        "src/gtk_pointer.c",
        "src/gtk_pointer.h",
    ] {
        println!("cargo:rerun-if-changed={file}");
    }
    println!(
        "cargo:rerun-if-changed={}/include/ghostty.h",
        prefix.display()
    );
    println!("cargo:rerun-if-changed={}/libghostty.so", lib.display());
    let flags = Command::new("pkg-config")
        .args(["--cflags", "gtk4"])
        .output()
        .expect("pkg-config");
    assert!(
        flags.status.success(),
        "{}",
        String::from_utf8_lossy(&flags.stderr)
    );
    cc::Build::new()
        .files([
            "src/ghostty_shim.c",
            "src/gtk_keyboard.c",
            "src/gtk_pointer.c",
        ])
        .include(prefix.join("include"))
        .flags(String::from_utf8(flags.stdout).unwrap().split_whitespace())
        .std("c11")
        .compile("ghostty_shim");
    println!("cargo:rustc-link-search=native={}", lib.display());
    println!("cargo:rustc-link-lib=dylib=ghostty");
    println!("cargo:rustc-link-arg=-Wl,-rpath,{}", lib.display());
    println!("cargo:lib={}", lib.display());
}
