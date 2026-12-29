#[path = "src/icon_outline.rs"]
mod icon_outline;

use std::{env, fs, path::PathBuf, process::Command};

fn main() {
    let lib = env::var("DEP_GHOSTTY_LIB").unwrap();
    println!("cargo:rustc-link-arg=-Wl,-rpath,{lib}");
    println!("cargo:rerun-if-changed=icons.gresource.xml");
    println!("cargo:rerun-if-changed=icons");
    println!("cargo:rerun-if-changed=src/icon_outline.rs");
    println!("cargo:rerun-if-changed=LUCIDE-NOTICE.md");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let outlined = out.join("icons");
    fs::create_dir_all(&outlined).unwrap();
    for entry in fs::read_dir("icons").unwrap() {
        let path = entry.unwrap().path();
        let svg = fs::read_to_string(&path).unwrap();
        fs::write(
            outlined.join(path.file_name().unwrap()),
            icon_outline::outline(&svg),
        )
        .unwrap();
    }
    let status = Command::new("glib-compile-resources")
        .arg(format!("--sourcedir={}", outlined.display()))
        .arg("--sourcedir=.")
        .arg(format!(
            "--target={}",
            out.join("icons.gresource").display()
        ))
        .arg("icons.gresource.xml")
        .status()
        .expect("glib-compile-resources, from libglib2.0-dev");
    assert!(status.success(), "glib-compile-resources failed");
}
