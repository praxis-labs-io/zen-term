//! Why a config line did not take effect as written, and the words both apps show for it.

use crate::tool_float::{DEFAULT_FRACTION, FloatDrop, FloatFieldProblem, FractionField};

/// What was wrong with a line. A line with a problem never stops the rest of the file.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq)]
pub enum ConfigProblem {
    /// The setting keeps the value it had.
    InvalidValue {
        got: String,
        expected: String,
    },
    /// One entry of a list names nothing. The others still apply.
    IgnoredListItem {
        got: String,
        expected: String,
    },
    Clamped {
        value: f64,
        to: f64,
    },
    UnparseableKeybind {
        line: String,
    },
    FloatDropped(FloatDrop),
    /// A float whose title makes the id of a built-in float.
    FloatReserved {
        id: String,
        title: String,
    },
    FloatField {
        id: String,
        title: String,
        problem: FloatFieldProblem,
    },
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct ConfigDiagnostic {
    /// The setting the line names, `keybind` or `float`.
    pub key: String,
    pub problem: ConfigProblem,
}

/// A problem in words. `headline` and `message` say it alone, `title` and `detail` say it in a list.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProblemWords {
    pub title: String,
    pub headline: String,
    pub message: String,
    pub detail: String,
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl ConfigDiagnostic {
    /// This problem as both apps show it.
    pub fn words(&self) -> ProblemWords {
        let key = &self.key;
        match &self.problem {
            ConfigProblem::InvalidValue { got, expected } => ProblemWords {
                title: key.clone(),
                headline: format!("{key} Has an Invalid Value"),
                message: format!("{key} = {got} isn't valid ({expected}). Using the default."),
                detail: format!("{got} isn't valid"),
            },
            ConfigProblem::IgnoredListItem { got, expected } => ProblemWords {
                title: key.clone(),
                headline: format!("{key} Has an Invalid Item"),
                message: format!(
                    "{key}: {got} isn't valid ({expected}). Ignoring it; the rest applies."
                ),
                detail: format!("{got} ignored"),
            },
            ConfigProblem::Clamped { value, to } => {
                let (value, to) = (short_number(*value), short_number(*to));
                ProblemWords {
                    title: key.clone(),
                    headline: format!("{key} Is Out of Range"),
                    message: format!("{key} = {value} is out of range. Using {to}."),
                    detail: format!("{value} → {to}"),
                }
            }
            ConfigProblem::UnparseableKeybind { line } => ProblemWords {
                title: "Shortcut".to_string(),
                headline: "A Shortcut Line Was Ignored".to_string(),
                message: format!(
                    "Couldn't read this line in your config: `keybind = {line}`. Ignoring it."
                ),
                detail: "couldn't be read".to_string(),
            },
            ConfigProblem::FloatDropped(drop) => dropped_words(drop),
            ConfigProblem::FloatReserved { id, title } => ignored_float(
                title,
                &format!(
                    "takes the name {id}, which ZenTerm's built-in Scratch float owns. Rename it."
                ),
                format!("{id} is reserved"),
            ),
            ConfigProblem::FloatField { title, problem, .. } => field_words(title, problem),
        }
    }
}

fn dropped_words(drop: &FloatDrop) -> ProblemWords {
    let missing = |title: &str, field: &str| {
        ignored_float(
            title,
            &format!("is missing {field}."),
            format!("missing {field}"),
        )
    };
    match drop {
        FloatDrop::MissingTitle => missing("a float line", "title:"),
        FloatDrop::MissingCommand { title, .. } => missing(title, "command:"),
        FloatDrop::MissingKey { title, .. } => missing(title, "key:"),
        FloatDrop::UnusableKey { title, key, .. } => ignored_float(
            title,
            &format!("has an unusable key: {key}."),
            "key can't be typed".to_string(),
        ),
    }
}

fn ignored_float(title: &str, reason: &str, detail: String) -> ProblemWords {
    ProblemWords {
        title: title.to_string(),
        headline: "A Tool Float Was Ignored".to_string(),
        message: format!("{title} {reason} Ignoring this tool float."),
        detail,
    }
}

fn field_words(title: &str, problem: &FloatFieldProblem) -> ProblemWords {
    let invalid = |field: &str, got: &str, using: &str| {
        (
            format!("{field}{got} isn't valid. Using {using}."),
            format!("{field}{got} isn't valid"),
        )
    };
    let (message, detail) = match problem {
        FloatFieldProblem::OrderNotInteger { got } => invalid("order:", got, "file order"),
        FloatFieldProblem::FractionUnreadable { field, got } => {
            invalid(fraction_name(*field), got, &short_number(DEFAULT_FRACTION))
        }
        FloatFieldProblem::FractionClamped { field, got, to } => {
            let (field, to) = (fraction_name(*field), short_number(*to));
            (
                format!("{field}{got} is out of range. Using {to}."),
                format!("{field}{got} → {to}"),
            )
        }
        FloatFieldProblem::PersistUnknown { got } => invalid("persist:", got, "none"),
        FloatFieldProblem::ToolbarUnknown { got } => invalid("toolbar:", got, "true"),
    };
    ProblemWords {
        title: title.to_string(),
        headline: format!("{title} Has an Invalid Setting"),
        message: format!("{title}: {message}"),
        detail,
    }
}

fn fraction_name(field: FractionField) -> &'static str {
    match field {
        FractionField::Width => "width:",
        FractionField::Height => "height:",
    }
}

const SHORT_DIGITS: i32 = 6;

/// C's `%g`: six significant digits, no trailing zeros, an exponent for a very large or small number.
fn short_number(value: f64) -> String {
    if value == 0.0 {
        return if value.is_sign_negative() { "-0" } else { "0" }.to_string();
    }
    let scientific = format!("{:.*e}", (SHORT_DIGITS - 1) as usize, value);
    let Some((digits, exponent)) = scientific.split_once('e') else {
        return scientific;
    };
    let exponent: i32 = exponent.parse().unwrap_or(0);
    let without_zeros = |number: &str| match number.contains('.') {
        true => number
            .trim_end_matches('0')
            .trim_end_matches('.')
            .to_string(),
        false => number.to_string(),
    };
    if (-4..SHORT_DIGITS).contains(&exponent) {
        let places = (SHORT_DIGITS - 1 - exponent) as usize;
        return without_zeros(&format!("{value:.places$}"));
    }
    let sign = if exponent < 0 { '-' } else { '+' };
    format!("{}e{sign}{:02}", without_zeros(digits), exponent.abs())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(key: &str, problem: ConfigProblem) -> [String; 4] {
        let words = ConfigDiagnostic {
            key: key.to_string(),
            problem,
        }
        .words();
        [words.title, words.headline, words.message, words.detail]
    }

    fn field(problem: FloatFieldProblem) -> [String; 4] {
        words(
            "float",
            ConfigProblem::FloatField {
                id: "git".into(),
                title: "Git".into(),
                problem,
            },
        )
    }

    #[test]
    fn a_setting_is_named_by_its_key() {
        let (got, expected) = ("beam".to_string(), "block or bar".to_string());
        assert_eq!(
            words(
                "cursor-style",
                ConfigProblem::InvalidValue {
                    got: got.clone(),
                    expected: expected.clone()
                }
            ),
            [
                "cursor-style",
                "cursor-style Has an Invalid Value",
                "cursor-style = beam isn't valid (block or bar). Using the default.",
                "beam isn't valid",
            ]
        );
        assert_eq!(
            words("list", ConfigProblem::IgnoredListItem { got, expected }),
            [
                "list",
                "list Has an Invalid Item",
                "list: beam isn't valid (block or bar). Ignoring it; the rest applies.",
                "beam ignored",
            ]
        );
        assert_eq!(
            words(
                "font-size",
                ConfigProblem::Clamped {
                    value: 1_234_567.0,
                    to: 32.0
                }
            ),
            [
                "font-size",
                "font-size Is Out of Range",
                "font-size = 1.23457e+06 is out of range. Using 32.",
                "1.23457e+06 → 32",
            ]
        );
    }

    #[test]
    fn a_shortcut_line_is_quoted() {
        assert_eq!(
            words(
                "keybind",
                ConfigProblem::UnparseableKeybind { line: "x=y".into() }
            ),
            [
                "Shortcut",
                "A Shortcut Line Was Ignored",
                "Couldn't read this line in your config: `keybind = x=y`. Ignoring it.",
                "couldn't be read",
            ]
        );
    }

    #[test]
    fn a_dropped_float_says_why() {
        let dropped = |drop| {
            let [title, headline, message, detail] =
                words("float", ConfigProblem::FloatDropped(drop));
            assert_eq!(headline, "A Tool Float Was Ignored");
            (title, message, detail)
        };
        let says = |title: &str, message: &str, detail: &str| {
            (title.to_string(), message.to_string(), detail.to_string())
        };
        let (id, title) = (|| "git".to_string(), || "Git".to_string());
        assert_eq!(
            dropped(FloatDrop::MissingTitle),
            says(
                "a float line",
                "a float line is missing title:. Ignoring this tool float.",
                "missing title:"
            )
        );
        assert_eq!(
            dropped(FloatDrop::MissingCommand {
                id: id(),
                title: title()
            }),
            says(
                "Git",
                "Git is missing command:. Ignoring this tool float.",
                "missing command:"
            )
        );
        assert_eq!(
            dropped(FloatDrop::MissingKey {
                id: id(),
                title: title()
            }),
            says(
                "Git",
                "Git is missing key:. Ignoring this tool float.",
                "missing key:"
            )
        );
        assert_eq!(
            dropped(FloatDrop::UnusableKey {
                id: id(),
                title: title(),
                key: "nope+".into()
            }),
            says(
                "Git",
                "Git has an unusable key: nope+. Ignoring this tool float.",
                "key can't be typed"
            )
        );
        assert_eq!(
            words(
                "float",
                ConfigProblem::FloatReserved {
                    id: "scratch".into(),
                    title: "Scratch".into()
                }
            ),
            [
                "Scratch",
                "A Tool Float Was Ignored",
                "Scratch takes the name scratch, which ZenTerm's built-in Scratch float owns. Rename it. \
                 Ignoring this tool float.",
                "scratch is reserved",
            ]
        );
    }

    #[test]
    fn a_float_with_a_bad_field_says_what_it_uses() {
        let got = || "x".to_string();
        let cases = [
            (
                FloatFieldProblem::OrderNotInteger { got: got() },
                "Git: order:x isn't valid. Using file order.",
                "order:x isn't valid",
            ),
            (
                FloatFieldProblem::FractionUnreadable {
                    field: FractionField::Height,
                    got: got(),
                },
                "Git: height:x isn't valid. Using 0.85.",
                "height:x isn't valid",
            ),
            (
                FloatFieldProblem::FractionClamped {
                    field: FractionField::Width,
                    got: "3".into(),
                    to: 1.0,
                },
                "Git: width:3 is out of range. Using 1.",
                "width:3 → 1",
            ),
            (
                FloatFieldProblem::PersistUnknown { got: got() },
                "Git: persist:x isn't valid. Using none.",
                "persist:x isn't valid",
            ),
            (
                FloatFieldProblem::ToolbarUnknown { got: got() },
                "Git: toolbar:x isn't valid. Using true.",
                "toolbar:x isn't valid",
            ),
        ];
        for (problem, message, detail) in cases {
            assert_eq!(
                field(problem),
                ["Git", "Git Has an Invalid Setting", message, detail]
            );
        }
    }

    #[test]
    fn a_number_is_short_as_the_mac_prints_it() {
        for (value, text) in [
            (0.0, "0"),
            (-0.0, "-0"),
            (32.0, "32"),
            (0.82, "0.82"),
            (-1.5, "-1.5"),
            (100_000.0, "100000"),
            (999_999.5, "1e+06"),
            (0.000_123_456_78, "0.000123457"),
            (0.000_01, "1e-05"),
            (99.999_99, "100"),
            (1e300, "1e+300"),
        ] {
            assert_eq!(short_number(value), text);
        }
    }
}
