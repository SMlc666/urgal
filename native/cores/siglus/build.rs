use std::env;
use std::path::PathBuf;

fn main() {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"));
    let version_script = manifest_dir.join("exports.map");
    println!("cargo:rerun-if-changed={}", version_script.display());

    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    match target_os.as_str() {
        "linux" | "android" | "freebsd" => {
            println!(
                "cargo:rustc-cdylib-link-arg=-Wl,--version-script={}",
                version_script.display()
            );
        }
        "macos" | "ios" => {
            println!("cargo:rustc-cdylib-link-arg=-Wl,-exported_symbol,_urgal_core_get_api");
        }
        _ => {}
    }
}
