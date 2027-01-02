//! What an agent's OSC 7501 report means for the person who watches it.

/// Whether an agent that reports `working` has answered the person and only waits for commands it left running. `app` and
/// `message` are its report's. One with a parent answers that agent, so it is at work until it stops.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn is_turn_over(app: &str, message: &str, has_parent: bool) -> bool {
    !has_parent && app == "claude-code" && counts_only_commands(message)
}

// Claude Code names no state for this, so its words are the only sign, and words it may add later must not match.
fn counts_only_commands(message: &str) -> bool {
    message
        .strip_suffix(" still running")
        .is_some_and(|counts| counts.split(", ").all(is_command_count))
}

fn is_command_count(text: &str) -> bool {
    text.split_once(' ').is_some_and(|(count, kind)| {
        !count.is_empty()
            && count.bytes().all(|byte| byte.is_ascii_digit())
            && matches!(kind, "shell" | "shells" | "monitor" | "monitors")
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;

    #[derive(Deserialize)]
    struct Examples {
        measured: Vec<Example>,
        made_up: Vec<Example>,
    }

    #[derive(Deserialize)]
    struct Example {
        app: String,
        message: String,
        has_parent: bool,
        is_turn_over: bool,
    }

    #[test]
    fn every_shared_example_is_read_as_it_says() {
        let Examples { measured, made_up } =
            serde_json::from_str(include_str!("agents/turn_over_examples.json")).unwrap();
        assert!(!measured.is_empty() && !made_up.is_empty());
        for example in measured.iter().chain(&made_up) {
            assert_eq!(
                is_turn_over(&example.app, &example.message, example.has_parent),
                example.is_turn_over,
                "{:?} from {}, has_parent {}",
                example.message,
                example.app,
                example.has_parent
            );
        }
    }
}
