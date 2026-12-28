//! onit-core: runs one request. The Mac app starts it, reads its events and writes "stop", "pause", "resume", "yes"
//! or "no" to it. It works the same from a terminal.

use onit_core::action::Action;
use onit_core::agent::{Agent, End, Talk};
use onit_core::control::{tell, Control};
use onit_core::driver::Driver;
use onit_core::instant::{match_command, opens_first};
use onit_core::model::Model;
use serde_json::json;
use std::process::{Command, ExitCode};
use std::time::Instant;

const HELP: &str = "onit-core [--provider openai|claude|gemini|deepseek] [--model NAME] [--base URL] [--driver PATH]
          [--effort none|low|medium] [--fast yes]
          [--listening yes] [--own-driver yes] [--front PID] REQUEST

--effort and --fast are for OpenAI. Fast mode costs twice as much.
The key comes from ONIT_API_KEY, or on a Mac from the Keychain item \"OnIt\" with the provider as its account.
While it runs, type stop, pause, resume, yes or no, or \"say \" and more words.
ONIT_BEFORE can hold earlier requests and how they ended: [[\"asked\", \"ended\"]]. --listening: voice stays on. --front: the process of the app the person is in.
--own-driver: PATH is the copy inside OnIt.app, which works with the permissions given to OnIt.";

/// Which driver does the work, for the log.
static OWN: std::sync::OnceLock<bool> = std::sync::OnceLock::new();

fn main() -> ExitCode {
    let started = Instant::now();
    let (mut provider, mut name, mut base) = ("openai".to_owned(), None, None);
    let mut program = "cua-driver".to_owned();
    let (mut effort, mut fast) = (None, false);
    let mut own = false;
    let mut talk = Talk::default();
    if let Ok(before) = std::env::var("ONIT_BEFORE") {
        talk.before = serde_json::from_str(&before).unwrap_or_default();
    }
    let mut request = Vec::new();
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match (arg.as_str(), arg.starts_with("--")) {
            ("--help", _) => {
                println!("{HELP}");
                return ExitCode::SUCCESS;
            }
            // Everything after "--" is the request, also where it starts with a dash.
            ("--", _) => request.extend(args.by_ref()),
            (_, false) => request.push(arg),
            (option, true) => match (option, args.next()) {
                ("--provider", Some(v)) => provider = v,
                ("--model", Some(v)) => name = Some(v),
                ("--base", Some(v)) => base = Some(v),
                ("--driver", Some(v)) => program = v,
                ("--own-driver", Some(v)) => own = v == "yes",
                ("--effort", Some(v)) => effort = Some(v),
                ("--fast", Some(v)) => fast = v == "yes",
                ("--front", Some(v)) => talk.front = v.parse().ok(),
                ("--listening", Some(v)) => talk.listening = v == "yes",
                _ => {
                    eprintln!("{HELP}");
                    return ExitCode::from(2);
                }
            },
        }
    }
    let request = request.join(" ");
    if request.trim().is_empty() {
        eprintln!("{HELP}");
        return ExitCode::from(2);
    }

    // The connection to the model is made while the driver starts and the window is read.
    let command = match_command(&request);
    let connect = || {
        let mut model = key(&provider).and_then(|key| Model::new(&provider, base.clone(), name.clone(), key))?;
        if let Some(effort) = &effort {
            model.effort(effort);
        }
        if fast {
            model.fast();
        }
        model.warm();
        Ok::<_, String>(model)
    };
    let model = command.is_none().then(&connect);

    let _ = OWN.set(own);
    let mut driver = match Driver::start(&program, own) {
        Ok(driver) => driver,
        Err(why) => return finish(End::Failed(why), started, None),
    };
    let control = Control::default();
    let kill = driver.killer();
    control.listen(std::io::BufReader::new(std::io::stdin()), move || {
        // At once, whatever is under way: the reply still arriving, or the action in the driver's hands.
        kill();
        log(&json!({ "stopped_after": (started.elapsed().as_secs_f64() * 10.0).round() / 10.0 }));
        tell("stopped", json!({}));
        std::process::exit(130);
    });

    let mut agent = Agent::new(&mut driver, &control);
    let start_ms = started.elapsed().as_millis() as u64;
    agent.report.steps.push(("start".into(), start_ms));
    let end = match (command, model) {
        (Some(action), _) => {
            let opening = matches!(action, Action::Open { .. });
            match agent.run_one(action, talk.front) {
                // Not every "open" is about an app. "Open YouTube" needs the model.
                End::Failed(_) if opening => match connect() {
                    Ok(mut model) => agent.run(&mut model, &request, None, &talk),
                    Err(why) => End::Failed(why),
                },
                end => end,
            }
        }
        (None, Some(Ok(mut model))) => agent.run(&mut model, &request, opens_first(&request), &talk),
        (None, Some(Err(why))) => End::Failed(why),
        (None, None) => unreachable!("a request is either a command or needs a model"),
    };
    let report = agent.report;
    finish(end, started, Some(report))
}

/// Keeps the times of each run on this Mac, to find what is slow. No words from the screen or the request are in it.
fn log(line: &serde_json::Value) {
    let Some(home) = std::env::var_os("HOME").filter(|_| cfg!(target_os = "macos")) else { return };
    let folder = std::path::Path::new(&home).join("Library/Logs/OnIt");
    let _ = std::fs::create_dir_all(&folder);
    if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(folder.join("times.log")) {
        let _ = std::io::Write::write_all(&mut file, format!("{line}\n").as_bytes());
    }
}

fn finish(end: End, started: Instant, report: Option<onit_core::agent::Report>) -> ExitCode {
    let report = report.unwrap_or_default();
    let took = started.elapsed().saturating_sub(report.waited).as_secs_f64();
    let ms = |d: std::time::Duration| d.as_millis() as u64;
    let numbers = json!({
        "turns": report.turns, "actions": report.actions, "model_ms": ms(report.model), "acting_ms": ms(report.acting),
        "reading_ms": ms(report.reading), "waited_ms": ms(report.waited), "steps": report.steps,
        "rows": report.rows, "asked_chars": report.asked,
    });
    let seconds = (took * 10.0).round() / 10.0;
    let ended = match &end {
        End::Done(_) => "done",
        End::Failed(_) => "failed",
        End::Ignored => "ignored",
        End::Stopped => "stopped",
    };
    // Trouble that isn't the model's own words is worth finding later.
    let trouble = report.trouble.or(match &end {
        End::Failed(why) if why.contains("Cua Driver") => Some(why.clone()),
        _ => None,
    });
    log(&json!({ "driver": OWN.get().map(|own| if *own { "own" } else { "installed" }), "seconds": seconds, "ended": ended, "trouble": trouble, "numbers": numbers }));
    match end {
        End::Done(say) => {
            tell("done", json!({ "text": say, "answer": report.answer, "seconds": seconds, "numbers": numbers }));
            ExitCode::SUCCESS
        }
        End::Failed(why) => {
            let why = match why.lines().next().unwrap_or_default() {
                technical if technical.contains("Cua Driver") => "Something went wrong. Please try again.",
                plain => plain,
            };
            tell("failed", json!({ "text": why, "seconds": seconds, "numbers": numbers }));
            ExitCode::FAILURE
        }
        End::Ignored => {
            tell("ignored", json!({}));
            ExitCode::SUCCESS
        }
        End::Stopped => {
            tell("stopped", json!({}));
            ExitCode::from(130)
        }
    }
}

fn key(provider: &str) -> Result<String, String> {
    if let Ok(key) = std::env::var("ONIT_API_KEY") {
        return Ok(key.trim().to_owned());
    }
    if cfg!(target_os = "macos") {
        let found = Command::new("security").args(["find-generic-password", "-s", "OnIt", "-a", provider, "-w"]).output();
        if let Some(found) = found.ok().filter(|f| f.status.success()) {
            return Ok(String::from_utf8_lossy(&found.stdout).trim().to_owned());
        }
    }
    Err("Add your key in Settings first.".into())
}
