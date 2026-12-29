fn main() {
    let lib = std::env::var("DEP_GHOSTTY_LIB").unwrap();
    println!("cargo:rustc-link-arg=-Wl,-rpath,{lib}");
}
