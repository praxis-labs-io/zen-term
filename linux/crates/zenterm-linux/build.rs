use std::{env, path::PathBuf, process::Command};

fn main() {
    let lib = env::var("DEP_GHOSTTY_LIB").unwrap();
    println!("cargo:rustc-link-arg=-Wl,-rpath,{lib}");
    println!("cargo:rerun-if-changed=icons.gresource.xml");
    println!("cargo:rerun-if-changed=icons");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("icons.gresource");
    let status = Command::new("glib-compile-resources")
        .arg("--sourcedir=icons")
        .arg(format!("--target={}", out.display()))
        .arg("icons.gresource.xml")
        .status()
        .expect("glib-compile-resources, from libglib2.0-dev");
    assert!(status.success(), "glib-compile-resources failed");
}
