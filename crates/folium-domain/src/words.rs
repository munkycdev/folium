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
            // An accent on its own.
            '\u{300}'..='\u{36F}' => {}
            _ if is_pause(letter) => {}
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

/// An apostrophe, or a sign for a pause that people leave out or type as one.
fn is_pause(letter: char) -> bool {
    matches!(letter, '\'' | '’' | '‘' | '`' | '´' | '′' | 'ʻ' | 'ʼ' | 'ʾ' | 'ʿ')
}

/// The `plain_words` of a name, and those that begin after an apostrophe: both `dalene` and
/// `alene` for Coeur d’Alene.
pub fn name_words(name: &str) -> String {
    let mut words = plain_words(name);
    for word in name.split_whitespace().filter(|word| word.contains(is_pause)) {
        words.push_str(plain_words(&word.replace(is_pause, " ")).trim_start());
    }
    words
}

/// What must all stand in the `name_words` of a name so that it has these words. One that ends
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
            ("  Coeur d’Alene ", " coeur dalene "),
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
    fn an_apostrophe_can_be_left_out_or_begin_a_word() {
        let has = |name: &str, text: &str| {
            let name = name_words(name);
            wanted_words(text).iter().all(|wanted| name.contains(wanted.as_str()))
        };
        for text in ["xian", "Xi'an", "xi an", "xia*"] {
            assert!(has("Xi’an Shaanxi China", text), "{text}");
        }
        assert!(has("Coeur d'Alene", "alene") && has("Coeur d'Alene", "coeur d’alene"));
        assert!(has("Kā‘anapali", "kaanapali") && has("Nuku‘alofa", "nukualofa"));
        assert_eq!(name_words("Paris"), " paris ");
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
