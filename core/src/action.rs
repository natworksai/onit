//! What a model can ask for: one JSON object per line.

use serde_json::Value;

#[derive(Debug, Clone, PartialEq)]
pub enum Action {
    Open { app: String, url: Option<String> },
    Window { id: u64 },
    Click { at: u64, count: u64 },
    Set { at: u64, text: String },
    Type { at: Option<u64>, text: String },
    Key { key: String, with: Vec<String> },
    Scroll { down: bool, amount: u64 },
    Menu { path: Vec<String> },
    Point { x: f64, y: f64 },
    Look,
    Read,
    /// `answer`: it tells the person something they asked, rather than that a task is finished.
    /// `shows`: words that come up in the window once it has worked, so that the program can see it for itself.
    Done { say: String, answer: bool, shows: Option<String> },
    /// `why` is one of a few fixed words, for the log.
    Fail { say: String, why: &'static str },
    /// The words weren't meant for the computer.
    Ignore,
    /// The person wants voice off.
    Quiet,
}

impl Action {
    pub fn kind(&self) -> &'static str {
        match self {
            Action::Open { .. } => "open",
            Action::Window { .. } => "window",
            Action::Click { .. } => "click",
            Action::Set { .. } => "set",
            Action::Type { .. } => "type",
            Action::Key { .. } => "key",
            Action::Scroll { .. } => "scroll",
            Action::Menu { .. } => "menu",
            Action::Point { .. } => "point",
            Action::Look => "look",
            Action::Read => "pause",
            Action::Done { .. } => "done",
            Action::Fail { .. } => "fail",
            Action::Ignore => "ignore",
            Action::Quiet => "quiet",
        }
    }

    pub fn parse(line: &str) -> Result<Action, String> {
        let v: Value = serde_json::from_str(line).map_err(|e| format!("not a JSON object: {e}"))?;
        let text = |name: &str| v[name].as_str().map(str::to_owned).ok_or(format!("\"{name}\" is missing"));
        let number = |name: &str| v[name].as_u64().ok_or(format!("\"{name}\" must be a row number"));
        let words = |name: &str| -> Vec<String> {
            v[name].as_array().into_iter().flatten().filter_map(|w| w.as_str().map(str::to_owned)).collect()
        };
        Ok(match v["do"].as_str().ok_or("\"do\" is missing")? {
            "open" => Action::Open { app: text("app")?, url: v["url"].as_str().map(str::to_owned) },
            "window" => Action::Window { id: number("id")? },
            "click" => Action::Click { at: number("at")?, count: v["count"].as_u64().unwrap_or(1).clamp(1, 3) },
            "set" => Action::Set { at: number("at")?, text: text("text")? },
            "type" => Action::Type { at: v["at"].as_u64(), text: text("text")? },
            "key" => Action::Key { key: text("key")?, with: words("with") },
            "scroll" => Action::Scroll {
                down: v["dir"].as_str() != Some("up"),
                amount: v["amount"].as_u64().unwrap_or(5).clamp(1, 50),
            },
            "menu" => match words("path") {
                path if path.is_empty() => return Err("\"path\" is missing".into()),
                path => Action::Menu { path },
            },
            "point" => Action::Point {
                x: v["x"].as_f64().ok_or("\"x\" is missing")?,
                y: v["y"].as_f64().ok_or("\"y\" is missing")?,
            },
            "look" => Action::Look,
            "read" => Action::Read,
            "done" => match v["answer"].as_str() {
                Some(answer) => Action::Done { say: answer.into(), answer: true, shows: None },
                None => {
                    let shows = v["shows"].as_str().map(str::trim).filter(|words| !words.is_empty()).map(str::to_owned);
                    Action::Done { say: text("say")?, answer: false, shows }
                }
            },
            "fail" => Action::Fail {
                say: text("say")?,
                why: ["not found", "unclear", "not allowed", "can't see"].into_iter().find(|w| v["why"] == *w).unwrap_or("other"),
            },
            "ignore" => Action::Ignore,
            "quiet" => Action::Quiet,
            other => return Err(format!("there is no action \"{other}\"")),
        })
    }
}

/// Cuts a reply that is still arriving into whole lines that hold an object. Prose and code fences are dropped.
#[derive(Default)]
pub struct Lines {
    held: String,
}

impl Lines {
    pub fn push(&mut self, piece: &str) -> Vec<String> {
        self.held.push_str(piece);
        let mut whole = Vec::new();
        while let Some(end) = self.held.find('\n') {
            let line: String = self.held.drain(..=end).collect();
            whole.extend(object(&line));
        }
        // The last line often has no line break, so an object that is already complete does not wait for one.
        if let Some(line) = object(&self.held).filter(|l| serde_json::from_str::<Value>(l).is_ok()) {
            self.held.clear();
            whole.push(line);
        }
        whole
    }

    pub fn finish(&mut self) -> Option<String> {
        object(&std::mem::take(&mut self.held))
    }
}

fn object(line: &str) -> Option<String> {
    let line = line.trim();
    line.starts_with('{').then(|| line.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_is_ready_the_moment_its_object_closes() {
        let mut lines = Lines::default();
        assert!(lines.push("{\"do\":\"set\",\"at\":4,").is_empty());
        assert_eq!(lines.push("\"text\":\"a } b\"}").len(), 1);
        assert!(lines.push("\n").is_empty());
        assert_eq!(lines.push("{\"do\":\"look\"}\n{\"do\":\"read\"}\n{\"do\"").len(), 2);
        assert_eq!(lines.finish().as_deref(), Some("{\"do\""));
    }

    #[test]
    fn prose_and_fences_are_dropped() {
        let mut lines = Lines::default();
        assert_eq!(lines.push("Sure!\n```json\n{\"do\":\"look\"}\n```\n"), vec!["{\"do\":\"look\"}"]);
    }

    #[test]
    fn mistakes_are_named() {
        assert!(Action::parse("{\"do\":\"click\"}").unwrap_err().contains("at"));
        assert!(Action::parse("{\"do\":\"fly\"}").unwrap_err().contains("fly"));
        assert!(Action::parse("{\"do\":\"menu\"}").is_err());
    }
}
