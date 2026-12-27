//! The helper as a program. Folium starts it in a sandbox and talks to it over its standard input
//! and output.

fn main() -> std::io::Result<()> {
    folium_develop::talk::serve(std::io::stdin(), std::io::stdout().lock())
}
