//! What the person can say while a task runs, and what the app's bar is told. One line of text or JSON at a time, on
//! standard input and output, so the Mac app only has to start this program and read it.

use serde_json::{json, Value};
use std::io::{BufRead, Write};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

pub fn tell(event: &str, more: Value) {
    let mut line = json!({ "event": event });
    if let (Some(line), Some(more)) = (line.as_object_mut(), more.as_object()) {
        line.extend(more.clone());
    }
    let mut out = std::io::stdout().lock();
    // The bar may have gone away. The task then ends on its own, when standard input closes.
    let _ = writeln!(out, "{line}").and_then(|_| out.flush());
}

/// Someone who has said nothing new for this long has finished, or it was only a noise.
const PAUSE: Duration = Duration::from_secs(3);

#[derive(Default)]
struct State {
    paused: bool,
    stopped: bool,
    answer: Option<bool>,
    /// What the person said while the task was running, and the model hasn't been told yet.
    said: Vec<String>,
    /// When the person was last heard saying something that isn't finished yet.
    talking: Option<Instant>,
}

#[derive(Clone, Default)]
pub struct Control(Arc<(Mutex<State>, Condvar)>);

#[derive(Debug, PartialEq)]
pub struct Stopped;

impl Control {
    /// Follows standard input on a thread of its own. `on_stop` runs at once, also in the middle of a model's reply.
    pub fn listen(&self, input: impl BufRead + Send + 'static, on_stop: impl Fn() + Send + 'static) {
        let control = self.clone();
        std::thread::spawn(move || {
            for line in input.lines().map_while(Result::ok) {
                control.hear(line.trim());
                if line.trim() == "stop" {
                    break;
                }
            }
            control.hear("stop");
            on_stop();
        });
    }

    pub fn hear(&self, word: &str) {
        let (state, changed) = &*self.0;
        let mut state = state.lock().unwrap();
        match word {
            "stop" => state.stopped = true,
            "pause" => state.paused = true,
            "resume" => state.paused = false,
            "yes" => state.answer = Some(true),
            "no" => state.answer = Some(false),
            "talking" => state.talking = Some(Instant::now()),
            "silent" => state.talking = None,
            _ => match word.strip_prefix("say ") {
                Some(words) => state.said.push(words.trim().to_owned()),
                None => return,
            },
        }
        changed.notify_all();
    }

    pub fn has_words(&self) -> bool {
        !self.0 .0.lock().unwrap().said.is_empty()
    }

    /// Waits while the person is in the middle of saying something, but no longer than `most`.
    pub fn hear_out(&self, most: Duration) {
        let (state, changed) = &*self.0;
        let until = Instant::now() + most;
        let mut state = state.lock().unwrap();
        while let Some(last) = state.talking.filter(|_| !state.stopped) {
            let left = (last + PAUSE).min(until).saturating_duration_since(Instant::now());
            if left.is_zero() {
                break;
            }
            state = changed.wait_timeout(state, left).unwrap().0;
        }
    }

    /// What was said since the last time. The bar is told how much was taken in, and keeps the rest for the next task.
    pub fn take_words(&self) -> Vec<String> {
        let words = std::mem::take(&mut self.0 .0.lock().unwrap().said);
        if !words.is_empty() {
            tell("heard", json!({ "count": words.len() }));
        }
        words
    }

    /// Returns when the next action may run: at once, or after a pause ends.
    pub fn may_go_on(&self) -> Result<(), Stopped> {
        let (state, changed) = &*self.0;
        let mut state = state.lock().unwrap();
        if state.paused && !state.stopped {
            tell("paused", json!({}));
            state = changed.wait_while(state, |s| s.paused && !s.stopped).unwrap();
            tell("working", json!({ "text": "On it" }));
        }
        if state.stopped { Err(Stopped) } else { Ok(()) }
    }

    /// Asks and waits. An answer given before the question was shown does not count. New words instead of an answer mean no.
    pub fn ask(&self, question: &str, more: Value) -> Result<(bool, Duration), Stopped> {
        let (state, changed) = &*self.0;
        let mut state = state.lock().unwrap();
        state.answer = None;
        let asked = Instant::now();
        let mut shown = json!({ "text": question });
        if let (Some(shown), Some(more)) = (shown.as_object_mut(), more.as_object()) {
            shown.extend(more.clone());
        }
        tell("asking", shown);
        state = changed.wait_while(state, |s| s.answer.is_none() && s.said.is_empty() && !s.stopped).unwrap();
        if state.stopped {
            return Err(Stopped);
        }
        Ok((state.answer.take() == Some(true), asked.elapsed()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_yes_said_before_the_question_does_not_count() {
        let control = Control::default();
        control.hear("yes");
        let other = control.clone();
        let answer = std::thread::spawn(move || other.ask("Send it?", json!({})).map(|(yes, _)| yes));
        std::thread::sleep(Duration::from_millis(50));
        control.hear("no");
        assert_eq!(answer.join().unwrap(), Ok(false));
    }

    #[test]
    fn new_words_take_a_question_back() {
        let control = Control::default();
        let other = control.clone();
        let answer = std::thread::spawn(move || other.ask("Send it?", json!({})).map(|(yes, _)| yes));
        std::thread::sleep(Duration::from_millis(50));
        control.hear("say send it to Priya instead");
        assert_eq!(answer.join().unwrap(), Ok(false));
        assert_eq!(control.take_words(), ["send it to Priya instead"]);
        assert!(!control.has_words());
    }

    #[test]
    fn someone_still_talking_is_heard_out() {
        let control = Control::default();
        control.hear_out(Duration::from_secs(5));
        control.hear("talking");
        let other = control.clone();
        let heard = std::thread::spawn(move || {
            other.hear_out(Duration::from_secs(5));
            other.take_words()
        });
        std::thread::sleep(Duration::from_millis(50));
        control.hear("say and make it blue");
        std::thread::sleep(Duration::from_millis(50));
        assert!(!heard.is_finished());
        control.hear("silent");
        assert_eq!(heard.join().unwrap(), ["and make it blue"]);
        // Talk that never ends, such as from a television, doesn't hold it up for long.
        control.hear("talking");
        let began = Instant::now();
        control.hear_out(Duration::from_millis(100));
        assert!(began.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn stop_ends_a_pause_and_a_question() {
        for waiting in [|c: Control| c.may_go_on().is_err(), |c: Control| c.ask("Pay?", json!({})).is_err()] {
            let control = Control::default();
            control.hear("pause");
            let other = control.clone();
            let ended = std::thread::spawn(move || waiting(other));
            std::thread::sleep(Duration::from_millis(50));
            control.hear("stop");
            assert!(ended.join().unwrap());
        }
    }
}
