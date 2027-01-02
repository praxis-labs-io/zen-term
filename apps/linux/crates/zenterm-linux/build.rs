#[path = "src/icon_outline.rs"]
mod icon_outline;

use std::{env, fs, path::PathBuf, process::Command};

// The Mac app's brand marks are filled paths already, so they skip the outline that `icons/` and its chip glyphs take.
const BRAND_MARKS: &str = "../../../macos/Sources/ZenTerm/Resources";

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
    println!("cargo:rerun-if-changed=BRANDS-NOTICE.md");
    let brands = outlined.join("brands");
    fs::create_dir_all(&brands).unwrap();
    let manifest = fs::read_to_string("icons.gresource.xml").unwrap();
    for file in manifest.split(">brands/").skip(1) {
        let name = file.split('<').next().unwrap();
        let source = PathBuf::from(BRAND_MARKS).join(name);
        println!("cargo:rerun-if-changed={}", source.display());
        fs::copy(&source, brands.join(name)).unwrap();
    }
    let chips = outlined.join("chips");
    fs::create_dir_all(&chips).unwrap();
    for file in manifest.split(">chips/").skip(1) {
        let name = file.split('<').next().unwrap();
        let source = PathBuf::from(BRAND_MARKS).join(name);
        println!("cargo:rerun-if-changed={}", source.display());
        let svg = fs::read_to_string(&source).unwrap();
        fs::write(chips.join(name), icon_outline::outline(&svg)).unwrap();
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
