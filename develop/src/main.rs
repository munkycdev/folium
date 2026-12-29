//! The helper as a program. Folium starts it in a sandbox and talks to it over its standard input
//! and output.

/// Gives up what it never needs, before it sees the first photo (ADR 028). There is no way back.
#[cfg(target_os = "macos")]
fn give_up() -> std::io::Result<()> {
    use rustix::process::{Resource, Rlimit, setrlimit};
    let nothing = || Rlimit { current: Some(0), maximum: Some(0) };
    // It starts no program, and no file of it can hold a byte.
    setrlimit(Resource::Nproc, nothing())?;
    Ok(setrlimit(Resource::Fsize, nothing())?)
}

/// Elsewhere Folium has tests and no window, and the first limit would count threads.
#[cfg(not(target_os = "macos"))]
fn give_up() -> std::io::Result<()> {
    Ok(())
}

fn main() -> std::io::Result<()> {
    give_up()?;
    folium_develop::talk::serve(std::io::stdin(), std::io::stdout())
}
