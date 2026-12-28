//! Asking a model with the person's own key, and reading its reply while it is being written.

use serde_json::{json, Map, Value};
use std::io::{BufRead, BufReader};
use std::time::{Duration, Instant};

pub struct Message {
    pub role: &'static str,
    pub text: String,
    /// A PNG in base64.
    pub image: Option<String>,
}

impl Message {
    pub fn user(text: String, image: Option<String>) -> Message {
        Message { role: "user", text, image }
    }

    pub fn assistant(text: String) -> Message {
        Message { role: "assistant", text, image: None }
    }
}

#[derive(Debug, Default, Clone, Copy)]
pub struct Timing {
    pub first_piece: Option<Duration>,
    pub whole: Duration,
}

/// The providers in the settings screen: name, address, the model used when none is chosen.
const PROVIDERS: &[(&str, &str, &str)] = &[
    ("openai", "https://api.openai.com/v1", "gpt-6.1-terra"),
    ("claude", "https://api.anthropic.com/v1", "claude-opus-5-6"),
    ("gemini", "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-3.8-flash"),
    ("deepseek", "https://api.deepseek.com", "deepseek-flash"),
];

pub struct Model {
    provider: String,
    base: String,
    pub name: String,
    key: String,
    agent: ureq::Agent,
    /// Extra fields that make this provider answer sooner. Dropped if it refuses them.
    quick: Map<String, Value>,
}

impl Model {
    /// `base` points to any server that speaks the OpenAI chat API, in place of a known provider's address.
    pub fn new(provider: &str, base: Option<String>, name: Option<String>, key: String) -> Result<Model, String> {
        let known = PROVIDERS.iter().find(|p| p.0 == provider);
        let (base, name) = match (known, base, name) {
            (Some(k), base, name) => (base.unwrap_or(k.1.into()), name.unwrap_or(k.2.into())),
            (None, Some(base), Some(name)) => (base, name),
            _ => return Err(format!("\"{provider}\" is not a provider I know. Give --base and --model for your own server.")),
        };
        let quick = match provider {
            "openai" | "gemini" => json!({ "reasoning_effort": "low" }),
            "deepseek" => json!({ "thinking": { "type": "disabled" } }),
            // Haiku can answer without thinking. The newer Opus and Sonnet refuse that, so they think as little as they can.
            "claude" if name.contains("haiku") => {
                json!({ "thinking": { "type": "disabled" }, "output_config": { "effort": "low" } })
            }
            "claude" => json!({ "output_config": { "effort": "low" } }),
            _ => json!({}),
        };
        let agent = ureq::Agent::config_builder()
            .http_status_as_error(false)
            .timeout_connect(Some(Duration::from_secs(10)))
            .timeout_recv_response(Some(Duration::from_secs(60)))
            .build()
            .into();
        let quick = quick.as_object().cloned().unwrap_or_default();
        Ok(Model { provider: provider.into(), base: base.trim_end_matches('/').into(), name, key, agent, quick })
    }

    /// Connects ahead of the first question, while the window is still being read. The key isn't sent.
    pub fn warm(&self) {
        let (agent, base) = (self.agent.clone(), self.base.clone());
        std::thread::spawn(move || {
            if let Ok(mut response) = agent.get(&base).call() {
                let _ = response.body_mut().read_to_string();
            }
        });
    }

    /// How long an OpenAI or Gemini model thinks before it acts: "none", "low" and up.
    pub fn effort(&mut self, effort: &str) {
        self.quick.insert("reasoning_effort".into(), json!(effort));
    }

    /// OpenAI's fast mode. It costs twice as much, so it is only used when asked for.
    pub fn fast(&mut self) {
        self.quick.insert("service_tier".into(), json!("fast"));
    }

    /// Streams a reply into `piece`, which returns false to hear no more of it.
    pub fn ask(&mut self, system: &str, messages: &[Message], mut piece: impl FnMut(&str) -> bool) -> Result<Timing, String> {
        let started = Instant::now();
        let mut response = self.send(system, messages)?;
        if response.status() == 400 && !self.quick.is_empty() {
            let why = response.body_mut().read_to_string().unwrap_or_default();
            if !self.quick.keys().any(|field| why.contains(field.as_str()) || why.contains("effort")) {
                return Err(explain(400, &why));
            }
            self.quick.clear();
            response = self.send(system, messages)?;
        }
        let status = response.status().as_u16();
        if status != 200 {
            return Err(explain(status, &response.body_mut().read_to_string().unwrap_or_default()));
        }
        let mut timing = Timing::default();
        let mut lines = BufReader::new(response.into_body().into_reader()).lines();
        while let Some(line) = lines.next() {
            let line = line.map_err(|e| format!("The connection dropped. Please try again.\n{e}"))?;
            let Some(data) = line.strip_prefix("data:").map(str::trim).filter(|d| *d != "[DONE]") else { continue };
            let event: Value = serde_json::from_str(data).map_err(|e| format!("That didn't work. Please try again.\nThe reply made no sense: {e}"))?;
            if let Some(why) = event["error"]["message"].as_str() {
                return Err(format!("That didn't work. Please try again.\nThe model stopped: {why}"));
            }
            if event["delta"]["stop_reason"] == "refusal" || event["choices"][0]["finish_reason"] == "content_filter" {
                return Err("I can't help with that one.".into());
            }
            let text = event["choices"][0]["delta"]["content"].as_str().or(event["delta"]["text"].as_str());
            if let Some(text) = text.filter(|t| !t.is_empty()) {
                timing.first_piece.get_or_insert(started.elapsed());
                if !piece(text) {
                    // What is left is most often only the closing line. Reading it keeps the connection for the next turn.
                    std::thread::spawn(move || lines.take(40).for_each(drop));
                    break;
                }
            }
        }
        timing.whole = started.elapsed();
        Ok(timing)
    }

    fn send(&self, system: &str, messages: &[Message]) -> Result<ureq::http::Response<ureq::Body>, String> {
        let claude = self.provider == "claude";
        let mut body = if claude { claude_body(system, messages) } else { openai_body(system, messages) };
        body["model"] = json!(self.name);
        body["stream"] = json!(true);
        if let Some(body) = body.as_object_mut() {
            body.extend(self.quick.clone());
        }
        let request = if claude {
            self.agent
                .post(format!("{}/messages", self.base))
                .header("x-api-key", &self.key)
                .header("anthropic-version", "2023-06-01")
        } else {
            self.agent.post(format!("{}/chat/completions", self.base)).header("authorization", format!("Bearer {}", self.key))
        };
        request.send_json(&body).map_err(|e| format!("I can't get online. Check your internet connection.\n{e}"))
    }
}

fn openai_body(system: &str, messages: &[Message]) -> Value {
    let mut all = vec![json!({ "role": "system", "content": system })];
    all.extend(messages.iter().map(|m| match &m.image {
        Some(png) => json!({ "role": m.role, "content": [
            { "type": "text", "text": m.text },
            { "type": "image_url", "image_url": { "url": format!("data:image/png;base64,{png}") } },
        ]}),
        None => json!({ "role": m.role, "content": m.text }),
    }));
    json!({ "messages": all })
}

fn claude_body(system: &str, messages: &[Message]) -> Value {
    let all: Vec<Value> = messages
        .iter()
        .map(|m| match &m.image {
            Some(png) => json!({ "role": m.role, "content": [
                { "type": "image", "source": { "type": "base64", "media_type": "image/png", "data": png } },
                { "type": "text", "text": m.text },
            ]}),
            None => json!({ "role": m.role, "content": m.text }),
        })
        .collect();
    // The whole conversation so far is cached, so each turn pays and waits only for what is new.
    json!({ "system": system, "messages": all, "max_tokens": 16000, "cache_control": { "type": "ephemeral" } })
}

/// One plain line for the person. What follows a line break is only for the log.
fn explain(status: u16, body: &str) -> String {
    let parsed: Value = serde_json::from_str(body).unwrap_or_default();
    let why = parsed["error"]["message"].as_str().unwrap_or(body).chars().take(300).collect::<String>();
    match status {
        _ if parsed["error"]["code"] == "insufficient_quota" => "Your account is out of credit.".into(),
        // A provider can repeat part of a wrong key in its reason, so that reason isn't shown.
        401 if parsed["error"]["code"] == "invalid_api_key" => "Your key isn't working.".into(),
        // The key may be right but not allowed to use the model, which only the provider's reason tells.
        401 | 403 => format!("Your key isn't working.\n{why}"),
        402 => "Your account is out of credit.".into(),
        404 => format!("Your account can't use this model.\n{why}"),
        429 => format!("Too many requests right now. Try again in a minute.\n{why}"),
        500.. => format!("No answer right now. Try again in a minute.\nStatus {status}"),
        _ => format!("That didn't work. Please try again.\nStatus {status}: {why}"),
    }
}

#[cfg(test)]
mod tests {
    use super::explain;

    #[test]
    fn a_refused_key_says_why() {
        let unknown = explain(401, r#"{"error":{"code":"invalid_api_key","message":"Incorrect API key provided: sk-ab***yz"}}"#);
        assert!(unknown.contains("Your key isn't working") && !unknown.contains("sk-"));
        let barred = explain(403, r#"{"error":{"code":null,"message":"Project has no access to this model"}}"#);
        assert!(barred.contains(" key") && barred.contains("no access to this model"));
        assert!(explain(429, r#"{"error":{"code":"insufficient_quota"}}"#).contains("out of credit"));
    }
}
