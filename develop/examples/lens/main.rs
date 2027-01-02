//! Whether Folium reads the camera's numbers about a lens rightly (ADR 040). It compares with the JPEG inside the
//! same file, which the camera corrected, and prints numbers only.
//!
//! `cargo run --release --example lens FILE...`

#[allow(dead_code)]
mod look;
mod measure;

fn main() {
    for (number, path) in std::env::args().skip(1).enumerate() {
        let said = std::fs::read(&path)
            .map_err(|_| "cannot be read".to_owned())
            .and_then(|bytes| look::look(&bytes).map(|found| found.text));
        println!("File {}: {}", number + 1, said.unwrap_or_else(|why| why));
    }
}
