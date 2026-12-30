// The warning a config with problems gives, in the words of the Mac's `ConfigDiagnostic.swift` and `ToolFloatConfig.swift`.

use super::notify::Notice;
use zenterm_core::{
    config::{ConfigDiagnostic, ConfigProblem},
    tool_float::{DEFAULT_FRACTION, FloatDrop, FloatFieldProblem, FractionField},
};

struct Worded {
    title: String,
    headline: String,
    message: String,
    detail: String,
}

fn field(which: FractionField) -> &'static str {
    match which {
        FractionField::Width => "width:",
        FractionField::Height => "height:",
    }
}

fn worded(diagnostic: &ConfigDiagnostic) -> Worded {
    let key = diagnostic.key.clone();
    let dropped = |title: &str, message: String, detail: String| Worded {
        title: title.into(),
        headline: "A Tool Float Was Ignored".into(),
        message: format!("{title} {message} Ignoring this tool float."),
        detail,
    };
    let missing = |title: &str, field: &str| {
        dropped(
            title,
            format!("is missing {field}."),
            format!("missing {field}"),
        )
    };
    match &diagnostic.problem {
        ConfigProblem::InvalidValue { got, expected } => Worded {
            headline: format!("{key} Has an Invalid Value"),
            message: format!("{key} = {got} isn't valid ({expected}). Using the default."),
            detail: format!("{got} isn't valid"),
            title: key,
        },
        ConfigProblem::Clamped { value, to } => Worded {
            headline: format!("{key} Is Out of Range"),
            message: format!("{key} = {value} is out of range. Using {to}."),
            detail: format!("{value} → {to}"),
            title: key,
        },
        ConfigProblem::UnparseableKeybind { line } => Worded {
            title: "Shortcut".into(),
            headline: "A Shortcut Line Was Ignored".into(),
            message: format!(
                "Couldn't read this line in your config: `keybind = {line}`. Ignoring it."
            ),
            detail: "couldn't be read".into(),
        },
        ConfigProblem::FloatDropped(FloatDrop::MissingTitle) => missing("a float line", "title:"),
        ConfigProblem::FloatDropped(FloatDrop::MissingCommand { title, .. }) => {
            missing(title, "command:")
        }
        ConfigProblem::FloatDropped(FloatDrop::MissingKey { title, .. }) => missing(title, "key:"),
        ConfigProblem::FloatDropped(FloatDrop::UnusableKey { title, key, .. }) => dropped(
            title,
            format!("has an unusable key: {key}."),
            "key can't be typed".into(),
        ),
        ConfigProblem::FloatReserved { id, title } => dropped(
            title,
            format!("takes the name {id}, which ZenTerm's built-in Scratch float owns. Rename it."),
            format!("{id} is reserved"),
        ),
        ConfigProblem::FloatField { title, problem, .. } => {
            let (field, got, verdict, tail) = match problem {
                FloatFieldProblem::OrderNotInteger { got } => {
                    ("order:", got, "isn't valid", "file order".to_string())
                }
                FloatFieldProblem::FractionUnreadable { field: which, got } => (
                    field(*which),
                    got,
                    "isn't valid",
                    DEFAULT_FRACTION.to_string(),
                ),
                FloatFieldProblem::FractionClamped {
                    field: which,
                    got,
                    to,
                } => (field(*which), got, "is out of range", to.to_string()),
                FloatFieldProblem::PersistUnknown { got } => {
                    ("persist:", got, "isn't valid", "none".into())
                }
                FloatFieldProblem::ToolbarUnknown { got } => {
                    ("toolbar:", got, "isn't valid", "true".into())
                }
            };
            let clamped = matches!(problem, FloatFieldProblem::FractionClamped { .. });
            Worded {
                title: title.clone(),
                headline: format!("{title} Has an Invalid Setting"),
                message: format!("{title}: {field}{got} {verdict}. Using {tail}."),
                detail: if clamped {
                    format!("{field}{got} → {tail}")
                } else {
                    format!("{field}{got} isn't valid")
                },
            }
        }
    }
}

/// The notification for `diagnostics`, as the Mac's `ConfigDiagnostic.toast(for:)` words its toast: one problem by
/// its headline and message, several counted, each by its title and detail.
pub fn notice(diagnostics: &[ConfigDiagnostic]) -> Option<Notice> {
    let [only] = diagnostics else {
        let summaries: Vec<String> = diagnostics
            .iter()
            .map(worded)
            .map(|worded| format!("{}:\n{}", worded.title, worded.detail))
            .collect();
        return (!summaries.is_empty()).then(|| Notice {
            pane: None,
            summary: format!("{} Problems in Your Config", summaries.len()),
            body: summaries.join("\n\n"),
        });
    };
    let worded = worded(only);
    Some(Notice {
        pane: None,
        summary: worded.headline,
        body: worded.message,
    })
}

/// Whether `diagnostics` differ from the ones last announced, compared as sets, as `ConfigDiagnostic.announcement`.
pub fn changed(diagnostics: &[ConfigDiagnostic], announced: &[ConfigDiagnostic]) -> bool {
    let within = |a: &[ConfigDiagnostic], b: &[ConfigDiagnostic]| a.iter().all(|d| b.contains(d));
    !(within(diagnostics, announced) && within(announced, diagnostics))
}

#[cfg(test)]
mod tests {
    use super::*;
    use zenterm_core::config::GeneralConfig;

    fn parsed(text: &str) -> Vec<ConfigDiagnostic> {
        GeneralConfig::parse(text, &GeneralConfig::default(), "/home/d").diagnostics
    }

    #[test]
    fn a_bad_float_line_warns_in_the_macs_words() {
        let one = |text| {
            let notice = notice(&parsed(text)).unwrap();
            (notice.summary, notice.body)
        };
        assert_eq!(
            one("float = command:lazygit key:ctrl+g"),
            (
                "A Tool Float Was Ignored".into(),
                "a float line is missing title:. Ignoring this tool float.".into()
            )
        );
        assert_eq!(
            one("float = title:Git key:ctrl+g").1,
            "Git is missing command:. Ignoring this tool float."
        );
        assert_eq!(
            one("float = title:Scratch command:x key:ctrl+g").1,
            "Scratch takes the name scratch, which ZenTerm's built-in Scratch float owns. Rename it. \
             Ignoring this tool float."
        );
        assert_eq!(
            one("float = title:Git command:lazygit key:ctrl+g width:3"),
            (
                "Git Has an Invalid Setting".into(),
                "Git: width:3 is out of range. Using 1.".into()
            )
        );
        assert_eq!(
            one("float = title:Git command:lazygit key:ctrl+g persist:forever").1,
            "Git: persist:forever isn't valid. Using none."
        );
    }

    #[test]
    fn several_problems_are_counted_and_each_named_with_its_detail() {
        let notice = notice(&parsed(
            "float = title:Git key:ctrl+g\nfloat = title:Top command:btop key:ctrl+t height:x",
        ))
        .unwrap();
        assert_eq!(notice.summary, "2 Problems in Your Config");
        assert_eq!(
            notice.body,
            "Git:\nmissing command:\n\nTop:\nheight:x isn't valid"
        );
        assert_eq!(super::notice(&[]), None);
    }

    #[test]
    fn the_same_problems_in_another_order_are_not_announced_again() {
        let both = parsed("float = title:Git key:ctrl+g\nfloat = title:Top key:ctrl+t");
        let swapped: Vec<_> = both.iter().rev().cloned().collect();
        assert!(!changed(&swapped, &both));
        assert!(changed(&both[..1], &both));
        assert!(changed(&both, &[]));
    }
}
