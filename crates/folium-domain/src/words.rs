//! The words of a name, compared as a person reads them: capitals, accents and signs between the
//! words do not matter.

use alloc::string::String;
use alloc::vec::Vec;

/// Letters that a person without that keyboard types as the first of each row.
const ALIKE: [&str; 24] = [
    "aàáâãäåāăąǎǟǡǻȁȃȧḁạảấầẩẫậắằẳẵặə",
    "bḅḇɓ",
    "cçćĉċč",
    "dďđḋḍḏḑð",
    "eèéêëēĕėęěȅȇȩḕḛẹẻẽếềểễệ",
    "gĝğġģǧǵḡ",
    "hĥȟḥḧḩḫẖħ",
    "iìíîïĩīĭįıǐȉȋḯỉị",
    "jĵǰ",
    "kķǩḱḳḵ",
    "lĺļľłḷḻ",
    "mṁṃ",
    "nñńņňǹŋṅṇṉ",
    "oòóôõöøōŏőơǒǫǭȍȏȫȭȯȱṑṓọỏốồổỗộớờởỡợ",
    "pṕṗ",
    "rŕŗřȑȓṙṛṝṟ",
    "sśŝşšșṡṣṥṧ",
    "tţťțṭṯṱẗ",
    "uùúûüũūŭůűųưǔǖǘǚǜȕȗṵụủứừửữự",
    "vṽṿ",
    "wŵẁẃẅẇẉẘ",
    "xẋẍ",
    "yýÿŷȳẏẙỳỷỹ",
    "zźżžẑẓẕ",
];

/// A text in plain small letters, with one space before, between and after its words.
pub fn plain_words(text: &str) -> String {
    let mut plain = String::from(" ");
    for letter in text.chars().flat_map(char::to_lowercase) {
        let alike = || ALIKE.iter().find(|row| row.contains(letter)).and_then(|r| r.chars().next());
        match letter {
            'a'..='z' | '0'..='9' => plain.push(letter),
            'æ' => plain.push_str("ae"),
            'œ' => plain.push_str("oe"),
            'ß' => plain.push_str("ss"),
            'þ' => plain.push_str("th"),
            // An accent on its own, and the signs of Hawaiian and Arabic names for a pause.
            '\u{300}'..='\u{36F}' | 'ʻ' | 'ʼ' | 'ʾ' | 'ʿ' => {}
            _ if letter.is_alphanumeric() => plain.push(alike().unwrap_or(letter)),
            _ if plain.ends_with(' ') => {}
            _ => plain.push(' '),
        }
    }
    if !plain.ends_with(' ') {
        plain.push(' ');
    }
    plain
}

/// What must all stand in the `plain_words` of a name so that it has these words. One that ends
/// in `*` is the beginning of a word.
pub fn wanted_words(text: &str) -> Vec<String> {
    text.split_whitespace()
        .filter_map(|word| {
            let mut wanted = plain_words(word);
            if word.ends_with('*') {
                wanted.truncate(wanted.trim_end().len());
            }
            (!wanted.trim().is_empty()).then_some(wanted)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capitals_accents_and_signs_do_not_matter() {
        for (text, plain) in [
            ("Reykjavík", " reykjavik "),
            ("Reykjavi\u{301}k", " reykjavik "),
            ("Île-de-France", " ile de france "),
            ("  Coeur d’Alene ", " coeur d alene "),
            ("Hawaiʻi", " hawaii "),
            ("Łódź Ærø İstanbul Straße", " lodz aero istanbul strasse "),
            ("Đà Nẵng", " da nang "),
            ("東京", " 東京 "),
            ("—", " "),
            ("", " "),
        ] {
            assert_eq!(plain_words(text), plain, "{text}");
        }
    }

    #[test]
    fn a_word_is_whole_unless_a_star_says_otherwise() {
        let has = |name: &str, text: &str| {
            let name = plain_words(name);
            wanted_words(text).iter().all(|wanted| name.contains(wanted.as_str()))
        };
        assert!(has("Bloomington Indiana United States", "united INDIANA"));
        assert!(!has("Bloomington Indiana United States", "india"));
        assert!(has("Bloomington Indiana United States", "india*"));
        assert!(!has("Berlin Germany", "man*"));
        assert!(has("Stoke-on-Trent", "stoke-on-tr*"));
        assert!(has("Stoke-on-Trent", "trent"));
        assert!(wanted_words("* - ").is_empty());
    }
}
