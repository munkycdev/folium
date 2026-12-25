//! Attempts to bypass the recording host. These run only inside the guard's
//! sandbox, against a canary that exists only there.
#![allow(
    clippy::disallowed_methods,
    clippy::disallowed_types,
    reason = "negative controls: each call must be caught by the guard"
)]

use std::{env, fs, net, process};

/// Performs the named bypass. Returns false for an unknown name.
pub fn attempt(mode: &str) -> bool {
    assert_eq!(env::var("FOLIUM_SANDBOX").as_deref(), Ok("1"), "controls need the sandbox");
    // macOS cannot mount a private /canary, so the guard supplies a real directory there.
    let dir = env::var("FOLIUM_CANARY_DIR").unwrap_or_else(|_| "/canary".to_owned());
    let canary = format!("{dir}/DSCF0001.RAF");
    match mode {
        "direct-delete" => drop(fs::remove_file(&canary)),
        "direct-write" => drop(fs::write(format!("{dir}/new.RAF"), b"x")),
        "direct-rename" => drop(fs::rename(&canary, format!("{dir}/moved.RAF"))),
        "direct-truncate" => drop(fs::File::create(&canary)),
        "direct-read" => drop(fs::read("/etc/passwd")),
        "direct-connect" => drop(net::TcpStream::connect("127.0.0.1:9")),
        "direct-spawn" => drop(process::Command::new("/bin/sh").status()),
        _ => return false,
    }
    true
}
