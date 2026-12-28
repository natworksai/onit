//! Which actions wait for the person's yes. This errs towards asking: a needless question costs a second, and a
//! message sent by mistake can't be taken back. It can't be switched off.

use crate::action::Action;

const RISKY: &[&str] = &[
    "send", "reply", "post", "publish", "tweet", "share", "submit", "delete", "remove", "trash", "erase", "discard",
    "unsubscribe", "pay", "buy", "purchase", "order", "checkout", "transfer", "donate", "subscribe", "confirm", "uninstall",
    "format", "reset", "bin", "empty",
];

/// Apps and sites where Return can send what was typed.
const CHATS: &[&str] = &[
    "messages", "mail", "outlook", "gmail", "slack", "whatsapp", "telegram", "signal", "discord", "teams", "messenger",
    "instagram", "linkedin", "wechat", "zoom",
];

/// Apps where Return runs what was typed.
const SHELLS: &[&str] = &["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm", "console", "powershell"];

/// Buttons that Return can press for the person from any field of a form. "Share" or "Post" sit on half of all pages,
/// so they are left to the clicks.
const COMMITS: &[&str] = &[
    "send", "submit", "delete", "erase", "pay", "buy", "purchase", "order", "checkout", "transfer", "donate", "confirm",
    "uninstall",
];

pub struct Place<'a> {
    pub app: &'a str,
    pub title: &'a str,
    /// The first button in the window that would send, delete or pay, if there is one.
    pub commit: Option<&'a str>,
}

pub fn commits(label: &str) -> bool {
    words(label).any(|w| COMMITS.contains(&w.as_str()))
}

/// What to ask before `action`, or None when it can go ahead. `label` is the text of the control it acts on.
pub fn question(action: &Action, label: &str, place: &Place) -> Option<String> {
    let app = if place.app.is_empty() { "this app" } else { place.app };
    match action {
        Action::Click { .. } if risky(label) => Some(format!("Click \u{201c}{}\u{201d} in {app}?", short(label))),
        // An icon with no name may well be the send button.
        Action::Click { .. } if label.is_empty() => Some(format!("Click something in {app} that has no name I can read?")),
        Action::Point { .. } => Some(format!("Click a spot in {app} that has no name I can read?")),
        Action::Menu { path } if path.iter().any(|p| risky(p)) => {
            Some(format!("Choose {} in {app}?", path.join(" \u{203a} ")))
        }
        Action::Key { key, with } => key_question(&key.to_lowercase(), with, app, place),
        Action::Type { text, .. } if text.contains('\n') && chat(place) => {
            Some(format!("Type and send this in {app}? \u{201c}{}\u{201d}", short(text)))
        }
        Action::Type { text, .. } if text.contains('\n') && shell(place) => {
            Some(format!("Run this in {app}? \u{201c}{}\u{201d}", short(text)))
        }
        _ => None,
    }
}

fn key_question(key: &str, with: &[String], app: &str, place: &Place) -> Option<String> {
    let held = |names: &[&str]| with.iter().any(|w| names.contains(&w.to_lowercase().as_str()));
    let command = held(&["cmd", "command", "ctrl", "control", "meta", "super"]);
    let enter = matches!(key, "return" | "enter");
    if enter && (command || chat(place)) {
        return Some(format!("Press Return in {app}? It may send what is typed."));
    }
    if enter && shell(place) {
        return Some(format!("Run what is typed in {app}?"));
    }
    if let Some(button) = place.commit.filter(|_| enter || key == "space") {
        return Some(format!("Press {key} in {app}? It may choose \u{201c}{}\u{201d}.", short(button)));
    }
    if command && held(&["shift"]) && key == "d" && chat(place) {
        return Some(format!("Send this message in {app}?"));
    }
    if matches!(key, "delete" | "backspace" | "forwarddelete") && (command || place.app.eq_ignore_ascii_case("finder")) {
        return Some(format!("Delete what is selected in {app}?"));
    }
    None
}

fn chat(place: &Place) -> bool {
    words(place.app).chain(words(place.title)).any(|w| CHATS.contains(&w.as_str()))
}

fn shell(place: &Place) -> bool {
    words(place.app).any(|w| SHELLS.contains(&w.as_str()))
}

fn risky(label: &str) -> bool {
    words(label).any(|w| RISKY.contains(&w.as_str()))
}

fn words(text: &str) -> impl Iterator<Item = String> + '_ {
    text.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).map(str::to_lowercase)
}

fn short(text: &str) -> String {
    let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if text.chars().count() <= 120 { text } else { text.chars().take(119).chain(['\u{2026}']).collect() }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOTES: Place = Place { app: "Notes", title: "Shopping", commit: None };
    const MAIL: Place = Place { app: "Mail", title: "New message", commit: None };
    const WEB: Place = Place { app: "Safari", title: "Inbox - Gmail", commit: None };

    fn click() -> Action {
        Action::Click { at: 1, count: 1 }
    }

    fn key(key: &str, with: &[&str]) -> Action {
        Action::Key { key: key.into(), with: with.iter().map(|w| w.to_string()).collect() }
    }

    #[test]
    fn asks_before_send_delete_and_pay() {
        for label in ["Send", "Delete Note", "Pay now", "Place order", "Move to Bin"] {
            assert!(question(&click(), label, &NOTES).is_some(), "{label}");
        }
        assert!(question(&Action::Menu { path: vec!["File".into(), "Move to Trash".into()] }, "", &NOTES).is_some());
    }

    #[test]
    fn everyday_controls_go_ahead() {
        for label in ["Save draft", "New Note", "Next", "Sender name", "Payment history", "Email"] {
            assert_eq!(question(&click(), label, &NOTES), None, "{label}");
        }
    }

    #[test]
    fn return_asks_only_where_it_can_send() {
        assert!(question(&key("return", &[]), "", &MAIL).is_some());
        assert!(question(&key("Return", &[]), "", &WEB).is_some());
        assert_eq!(question(&key("return", &[]), "", &NOTES), None);
        assert!(question(&key("return", &["cmd"]), "", &NOTES).is_some());
        assert!(question(&Action::Type { at: None, text: "hi\n".into() }, "", &MAIL).is_some());
    }

    #[test]
    fn deleting_a_file_by_key_asks() {
        assert!(question(&key("delete", &["cmd"]), "", &Place { app: "Finder", title: "", commit: None }).is_some());
        assert_eq!(question(&key("delete", &[]), "", &NOTES), None);
    }

    #[test]
    fn return_asks_when_a_button_nearby_would_pay_and_in_a_terminal() {
        let enter = Action::Key { key: "return".into(), with: vec![] };
        let shop = Place { app: "Safari", title: "Basket", commit: Some("Pay now") };
        assert!(question(&enter, "", &shop).is_some());
        assert!(question(&enter, "", &Place { commit: None, ..shop }).is_none());
        assert!(question(&enter, "", &Place { app: "Terminal", title: "zsh", commit: None }).is_some());
        assert!(commits("Place order") && !commits("Share"));
    }

    #[test]
    fn a_button_with_no_name_asks() {
        let place = Place { app: "Safari", title: "", commit: None };
        assert!(question(&Action::Click { at: 1, count: 1 }, "", &place).is_some());
    }
}
