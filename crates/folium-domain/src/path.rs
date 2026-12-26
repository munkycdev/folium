use alloc::string::String;
use core::fmt;

/// A relative location inside the archive's media tree.
///
/// Construction rejects anything that could name a place outside that tree, so
/// the archive writer never has to interpret an untrusted path.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ArchivePath(String);

/// Why a path cannot be used inside the archive.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ArchivePathError {
    /// The path, or one of its components, is empty. Covers absolute paths.
    Empty,
    /// A component is `.` or `..`, or starts with a dot and would be hidden.
    Dotted,
    /// A component contains a separator, a control character or a character
    /// that common removable-drive file systems cannot store.
    Character,
    /// A component is longer than 255 bytes.
    TooLong,
}

impl fmt::Display for ArchivePathError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::Empty => "empty path component",
            Self::Dotted => "component starts with a dot",
            Self::Character => "character not allowed in an archive path",
            Self::TooLong => "component longer than 255 bytes",
        })
    }
}

impl core::error::Error for ArchivePathError {}

impl ArchivePath {
    /// Validates a `/`-separated relative path.
    pub fn new(path: impl Into<String>) -> Result<Self, ArchivePathError> {
        let path = path.into();
        for part in path.split('/') {
            if part.is_empty() {
                return Err(ArchivePathError::Empty);
            }
            if part.starts_with('.') {
                return Err(ArchivePathError::Dotted);
            }
            if part.chars().any(|c| c.is_control() || r#"\:*?"<>|"#.contains(c))
                || part.ends_with([' ', '.'])
            {
                return Err(ArchivePathError::Character);
            }
            if part.len() > 255 {
                return Err(ArchivePathError::TooLong);
            }
        }
        Ok(Self(path))
    }

    /// The path as `/`-separated text.
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for ArchivePath {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_a_capture_date_folder() {
        let path = ArchivePath::new("2026/2026-12-20/DSCF0001.RAF").unwrap();
        assert_eq!(path.as_str(), "2026/2026-12-20/DSCF0001.RAF");
    }

    #[test]
    fn rejects_every_escape_from_the_media_tree() {
        use ArchivePathError::*;
        for (path, why) in [
            ("", Empty),
            ("/etc/passwd", Empty),
            ("2026//a.RAF", Empty),
            ("2026/", Empty),
            ("../a.RAF", Dotted),
            ("2026/../../a.RAF", Dotted),
            ("./a.RAF", Dotted),
            ("2026/.hidden", Dotted),
            ("2026\\a.RAF", Character),
            ("C:/a.RAF", Character),
            ("2026/a\0.RAF", Character),
            ("2026/a.RAF ", Character),
        ] {
            assert_eq!(ArchivePath::new(path), Err(why), "{path:?}");
        }
        let long = alloc::format!("2026/{}", "x".repeat(256));
        assert_eq!(ArchivePath::new(long), Err(TooLong));
    }
}
