//! The hands and eyes: Cua Driver, run as a child process and spoken to over MCP, one JSON message a line.

use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::{Arc, Mutex};

pub struct Driver {
    child: Arc<Mutex<Child>>,
    to: ChildStdin,
    from: BufReader<ChildStdout>,
    last_id: u64,
    /// The arguments each tool takes. Drivers of other versions take fewer, and some refuse a call over one extra.
    takes: HashMap<String, Vec<String>>,
    /// It answers the moment a key is pressed, so what the key does may still be to come.
    pub prompt: bool,
}

#[derive(Debug)]
pub struct Failure {
    pub code: String,
    pub text: String,
    /// The driver says it did nothing, so trying another way can't do the thing twice.
    pub nothing_done: bool,
    /// The driver says the same would work with the app in front.
    pub wants_front: bool,
}

pub struct Reply {
    pub data: Value,
    pub image: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Window {
    pub pid: u64,
    pub id: u64,
    pub app: String,
    pub title: String,
    pub depth: i64,
}

impl Driver {
    /// `own` is the copy inside OnIt.app. It works with the permissions given to OnIt, not with those of an installed driver.
    pub fn start(program: &str, own: bool) -> Result<Driver, String> {
        let mut command = Command::new(program);
        command.args(["mcp", "--legacy-mcp"]);
        if own {
            command.args(["--direct", "--embedded", "--host-bundle-id", "ai.natworks.onit"]);
        }
        let mut child = command
            // The driver reports usage to its makers unless told not to. OnIt never does.
            .envs([("CUA_DRIVER_RS_TELEMETRY_ENABLED", "false"), ("CUA_TELEMETRY_ENABLED", "false"), ("DO_NOT_TRACK", "1")])
            // The person's key is for the model alone.
            .env_remove("ONIT_API_KEY")
            .env_remove("ONIT_BEFORE")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Couldn't start Cua Driver ({program}): {e}"))?;
        let to = child.stdin.take().expect("piped");
        let from = BufReader::new(child.stdout.take().expect("piped"));
        let mut driver = Driver { child: Arc::new(Mutex::new(child)), to, from, last_id: 0, takes: HashMap::new(), prompt: own };
        driver.request("initialize", json!({
            "protocolVersion": "2025-06-18", "capabilities": {},
            "clientInfo": { "name": "onit", "version": env!("CARGO_PKG_VERSION") },
        }))?;
        driver.write(&json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }))?;
        let tools = driver.request("tools/list", json!({}))?;
        for tool in tools["tools"].as_array().into_iter().flatten() {
            if let (Some(name), Some(takes)) = (tool["name"].as_str(), tool["inputSchema"]["properties"].as_object()) {
                driver.takes.insert(name.into(), takes.keys().cloned().collect());
            }
        }
        for need in ["list_windows", "get_window_state", "set_value", "click", "type_text", "press_key"] {
            if !driver.takes.contains_key(need) {
                return Err(format!("This Cua Driver has no \"{need}\". Update it and try again."));
            }
        }
        Ok(driver)
    }

    /// Ends the driver from another thread, so that Stop also cuts off an action that is under way.
    pub fn killer(&self) -> impl Fn() + Send + 'static {
        let child = self.child.clone();
        move || {
            if let Ok(mut child) = child.lock() {
                let _ = child.kill();
            }
        }
    }

    fn write(&mut self, message: &Value) -> Result<(), String> {
        writeln!(self.to, "{message}").and_then(|_| self.to.flush()).map_err(|e| format!("Cua Driver has gone away: {e}"))
    }

    fn request(&mut self, method: &str, params: Value) -> Result<Value, String> {
        self.last_id += 1;
        let id = self.last_id;
        self.write(&json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params }))?;
        let mut line = String::new();
        loop {
            line.clear();
            if self.from.read_line(&mut line).map_err(|e| format!("Cua Driver has gone away: {e}"))? == 0 {
                return Err("Cua Driver has gone away.".into());
            }
            let Ok(message) = serde_json::from_str::<Value>(&line) else { continue };
            if message["id"] == id {
                return match message.get("error") {
                    Some(error) => Err(format!("Cua Driver refused {method}: {}", error["message"].as_str().unwrap_or("no reason"))),
                    None => Ok(message["result"].clone()),
                };
            }
        }
    }

    pub fn call(&mut self, tool: &str, mut arguments: Value) -> Result<Reply, Failure> {
        if let (Some(takes), Some(given)) = (self.takes.get(tool), arguments.as_object_mut()) {
            // Only these can go without changing what the call does.
            for extra in ["timeout_ms", "screenshot_format", "max_elements", "delay_ms", "post_action_wait"] {
                if !takes.iter().any(|t| t == extra) {
                    given.remove(extra);
                }
            }
        }
        let mut result = self
            .request("tools/call", json!({ "name": tool, "arguments": arguments }))
            .map_err(|text| Failure { code: "driver".into(), text, nothing_done: false, wants_front: false })?;
        let content = result["content"].as_array().cloned().unwrap_or_default();
        let data = result["structuredContent"].take();
        if result["isError"] == true {
            return Err(Failure {
                code: data["code"].as_str().or(data["refusal"]["code"].as_str()).unwrap_or("failed").into(),
                text: content.iter().find_map(|c| c["text"].as_str()).unwrap_or("no reason given").into(),
                nothing_done: data["effect"] == "refused" || data["status"] == "refused",
                wants_front: data["escalation"]["recommended"] == "foreground",
            });
        }
        let image = content.iter().find(|c| c["type"] == "image").and_then(|c| c["data"].as_str()).map(str::to_owned);
        Ok(Reply { data, image })
    }

    /// Acts without taking the person's focus, and takes it only where the app ignores input in the background.
    pub fn act(&mut self, tool: &str, mut arguments: Value) -> Result<Reply, Failure> {
        match self.call(tool, arguments.clone()) {
            Err(f) if arguments["delivery_mode"].is_null() && f.nothing_done && (f.wants_front || matches!(f.code.as_str(), "background_unavailable" | "set_value_unavailable")) => {
                arguments["delivery_mode"] = json!("foreground");
                self.call(tool, arguments)
            }
            other => other,
        }
    }

    /// Windows on the screen, the front one first.
    pub fn windows(&mut self) -> Result<Vec<Window>, String> {
        let reply = self.call("list_windows", json!({})).map_err(|f| f.text)?;
        let mut windows: Vec<Window> = reply.data["windows"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|w| w["is_on_screen"] != false && w["on_current_space"] != false)
            // Apps keep slivers of windows around that no one sees.
            .filter(|w| ["width", "height"].iter().all(|side| w["bounds"][side].as_f64().is_none_or(|length| length >= 40.0)))
            .filter_map(|w| {
                Some(Window {
                    pid: w["pid"].as_u64()?,
                    id: w["window_id"].as_u64()?,
                    app: w["app_name"].as_str().unwrap_or_default().into(),
                    title: w["title"].as_str().unwrap_or_default().into(),
                    depth: w["z_index"].as_i64().unwrap_or(-1),
                })
            })
            // The driver draws its pointer in a window over the whole screen, and refuses to read it.
            .filter(|w| !["OnIt", "Cua Driver", "CuaDriver", "cua-driver"].contains(&w.app.as_str()))
            .collect();
        windows.sort_by_key(|w| -w.depth);
        Ok(windows)
    }
}

impl Drop for Driver {
    fn drop(&mut self) {
        if let Ok(mut child) = self.child.lock() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}
