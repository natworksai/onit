//! Short commands that never wait for a model. Only a whole sentence counts: anything longer goes to the model.

use crate::action::Action;

/// What people say before the request itself.
const POLITE: &[&str] = &["please", "can you", "could you", "would you", "hey", "okay", "ok", "so", "now", "then", "and", "just"];

fn plainly(request: &str) -> &str {
    let mut rest = request.trim();
    while let Some(word) = POLITE.iter().find(|word| {
        rest.get(..word.len()).is_some_and(|start| start.eq_ignore_ascii_case(word))
            && rest[word.len()..].starts_with([' ', ','])
    }) {
        rest = rest[word.len()..].trim_start_matches([' ', ',']);
    }
    rest
}

pub fn match_command(request: &str) -> Option<Action> {
    let request = plainly(request);
    let said = request.trim().trim_end_matches(['.', '!', '?']).to_lowercase();
    let key = |key: &str, with: &[&str]| {
        Some(Action::Key { key: key.into(), with: with.iter().map(|w| w.to_string()).collect() })
    };
    let command = if cfg!(target_os = "macos") { "cmd" } else { "ctrl" };
    match said.as_str() {
        "scroll down" => Some(Action::Scroll { down: true, amount: 5 }),
        "scroll up" => Some(Action::Scroll { down: false, amount: 5 }),
        "new tab" => key("t", &[command]),
        "next tab" => key("tab", &["ctrl"]),
        "previous tab" => key("tab", &["ctrl", "shift"]),
        "zoom in" => key("=", &[command]),
        "zoom out" => key("-", &[command]),
        "undo" => key("z", &[command]),
        _ => {
            let app = request.trim().trim_end_matches(['.', '!', '?']).get(5..).filter(|_| said.starts_with("open "))?;
            app_name(app).map(|app| Action::Open { app, url: None })
        }
    }
}

/// The app that a longer request starts by opening: "open Notes and write a list".
pub fn opens_first(request: &str) -> Option<String> {
    let request = plainly(request);
    let rest = request.get(5..).filter(|_| request.to_lowercase().starts_with("open "))?;
    let end = [" and ", " then ", ","].iter().filter_map(|stop| rest.find(stop)).min()?;
    app_name(&rest[..end])
}

/// One or two words after "open" are an app's name, also in "the Notes app". "the report I made" is not.
fn app_name(said: &str) -> Option<String> {
    let mut words: Vec<&str> = said.split_whitespace().collect();
    if words.len() > 1 && words.last().is_some_and(|w| w.eq_ignore_ascii_case("app")) {
        words.pop();
        if words.len() > 1 && words[0].eq_ignore_ascii_case("the") {
            words.remove(0);
        }
    }
    let plain = words.iter().all(|w| w.chars().all(char::is_alphanumeric));
    let vague = ["the", "my", "a", "an", "this", "that", "it", "new"].contains(&words.first()?.to_lowercase().as_str());
    (plain && !vague && words.len() <= 2).then(|| words.join(" "))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_longer_request_can_start_with_an_app() {
        for said in ["Open the Notes app and type today's date", "open Notes, then type the date", "Open Notes and write", "Okay, can you please open Notes and write"] {
            assert_eq!(opens_first(said).as_deref(), Some("Notes"), "{said}");
        }
        for said in ["Open Notes", "open the report I made and print it", "open my mail and read it", "Write in Notes and save"] {
            assert_eq!(opens_first(said), None, "{said}");
        }
        assert!(match_command("Can you open Notes?").is_some() && match_command("Sort the list").is_none());
        assert_eq!(match_command("Open the Notes app"), Some(Action::Open { app: "Notes".into(), url: None }));
    }

    #[test]
    fn only_whole_commands_match() {
        assert_eq!(match_command("Open System Settings."), Some(Action::Open { app: "System Settings".into(), url: None }));
        assert!(match_command("scroll down").is_some());
        for longer in ["open the report I made", "open Notes and write a list", "scroll down to the prices", "open", ""] {
            assert_eq!(match_command(longer), None, "{longer}");
        }
    }
}
