/// A colour that a photo can have a lot of (ADR 041).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Colour {
    /// Red to rust, and strong pink.
    Terracotta,
    /// Orange to yellow.
    Amber,
    /// Green.
    Moss,
    /// Between green and blue.
    Teal,
    /// Blue.
    Blue,
    /// Violet.
    Violet,
    /// Grey, neither dark nor bright.
    Slate,
}

impl Colour {
    /// In the order of a page.
    pub const ALL: [Self; 7] = [
        Self::Amber,
        Self::Terracotta,
        Self::Moss,
        Self::Teal,
        Self::Blue,
        Self::Violet,
        Self::Slate,
    ];

    /// What the catalog calls it.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Terracotta => "terracotta",
            Self::Amber => "amber",
            Self::Moss => "moss",
            Self::Teal => "teal",
            Self::Blue => "blue",
            Self::Violet => "violet",
            Self::Slate => "slate",
        }
    }
}
