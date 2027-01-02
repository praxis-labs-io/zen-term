use zenterm_core::{
    config::ConfigDiagnostic,
    notices::{Notice, NoticeVariant},
};

/// The notice for `diagnostics`, as the Mac's `ConfigWarning.toast(for:)` words its toast: one problem by
/// its headline and message, several counted, each by its title and detail.
pub fn notice(diagnostics: &[ConfigDiagnostic]) -> Option<Notice> {
    let [only] = diagnostics else {
        let summaries: Vec<String> = diagnostics
            .iter()
            .map(ConfigDiagnostic::words)
            .map(|words| format!("{}:\n{}", words.title, words.detail))
            .collect();
        return (!summaries.is_empty()).then(|| Notice {
            variant: NoticeVariant::Warning,
            title: format!("{} Problems in Your Config", summaries.len()),
            message: summaries.join("\n\n"),
        });
    };
    let words = only.words();
    Some(Notice {
        variant: NoticeVariant::Warning,
        title: words.headline,
        message: words.message,
    })
}

/// Whether `diagnostics` differ from the ones last announced, compared as sets, as `ConfigWarning.announcement`.
pub fn changed(diagnostics: &[ConfigDiagnostic], announced: &[ConfigDiagnostic]) -> bool {
    let within = |a: &[ConfigDiagnostic], b: &[ConfigDiagnostic]| a.iter().all(|d| b.contains(d));
    !(within(diagnostics, announced) && within(announced, diagnostics))
}

#[cfg(test)]
mod tests {
    use super::*;
    use zenterm_core::{config::parse_config, keymap::Platform};

    fn parsed(text: &str) -> Vec<ConfigDiagnostic> {
        parse_config(text, None, Platform::Linux, "/home/d").diagnostics
    }

    #[test]
    fn a_bad_float_line_warns_in_the_macs_words() {
        let one = |text| {
            let notice = notice(&parsed(text)).unwrap();
            (notice.title, notice.message)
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
        assert_eq!(notice.title, "2 Problems in Your Config");
        assert_eq!(
            notice.message,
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
