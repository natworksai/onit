//! What a model is shown of a window: one short line for each thing that can be read or used. The driver's own
//! tree says everything twice and lists every empty box; cutting that makes each request smaller, and so quicker.

use std::collections::HashMap;

use serde_json::Value;

#[derive(Debug, Clone, PartialEq, Default)]
pub struct Row {
    /// The number the driver acts on. Plain text has none.
    pub at: Option<u64>,
    pub role: String,
    pub label: String,
    pub value: String,
    pub notes: Vec<&'static str>,
}

#[derive(Debug, Clone, Default)]
pub struct Screen {
    pub snapshot: String,
    pub rows: Vec<Row>,
    pub cut_short: bool,
    /// The row that has the cursor, where the driver says so.
    pub cursor: Option<u64>,
    /// The driver says of each control whether it has the cursor.
    pub cursor_known: bool,
    /// Rows whose number is another one for the driver, because something before them came or went since the model saw them.
    pub moved: HashMap<u64, u64>,
}

const BOXES: &[&str] = &[
    "panel", "section", "group", "scrollarea", "splitgroup", "layoutarea", "unknown", "filler", "form", "webarea",
    "document web", "frame", "window", "tool bar", "toolbar", "statusbar", "paragraph", "list", "list item", "layeredpane",
    "genericcontainer", "cell", "row", "column", "table", "outline",
];

impl Screen {
    /// Whether both show the same but for figures: a video's clock never stands still.
    pub fn alike(&self, other: &Screen) -> bool {
        let words = |a: &str, b: &str| {
            let plain = |c: &char| !c.is_ascii_digit();
            a.chars().filter(plain).eq(b.chars().filter(plain))
        };
        self.rows.len() == other.rows.len()
            && self.rows.iter().zip(&other.rows).all(|(a, b)| a.role == b.role && words(&a.label, &b.label) && words(&a.value, &b.value))
    }

    pub fn read(tree: &str, snapshot: &str, cut_short: bool) -> Screen {
        let mut rows: Vec<Row> = Vec::new();
        // The words of the last rows, so that text inside a button that already carries it is not said again.
        let mut said: Vec<String> = Vec::new();
        for entry in entries(tree) {
            let Some(mut row) = parse(&entry) else { continue };
            if row.secret() {
                row.value.clear();
            }
            let words = clean(&if row.label.is_empty() { row.value.clone() } else { row.label.clone() });
            let empty_box = words.is_empty() && row.value.is_empty() && BOXES.contains(&row.role.as_str());
            let field_label = row.role == "label";
            let repeated = row.at.is_none() && said.iter().rev().take(3).any(|s| *s == words);
            if empty_box || field_label || (row.at.is_none() && (words.is_empty() || repeated)) {
                continue;
            }
            said.push(words);
            rows.push(row);
        }
        // Text right before a field that carries the same name is that field's label.
        let mut kept: Vec<Row> = Vec::with_capacity(rows.len());
        for row in rows {
            if kept.last().is_some_and(|k| k.at.is_none() && clean(&k.value) == clean(&row.label) && !row.label.is_empty()) {
                kept.pop();
            }
            kept.push(row);
        }
        for row in &mut kept {
            row.name_half();
        }
        Screen { snapshot: snapshot.into(), rows: kept, cut_short, cursor: None, cursor_known: false, moved: HashMap::new() }
    }

    /// Adds what the driver knows of a control and its rows leave out, such as whether it is on, or the number it shows.
    pub fn add_states(&mut self, elements: &Value) {
        let known: HashMap<u64, &Value> = elements.as_array().into_iter().flatten().filter_map(|e| Some((e["element_index"].as_u64()?, e))).collect();
        for row in &mut self.rows {
            let Some(element) = row.at.and_then(|at| known.get(&at)) else { continue };
            self.cursor_known |= element["focused"].is_boolean();
            if element["focused"] == true {
                self.cursor = row.at;
            }
            let hidden = element["subrole"].as_str().is_some_and(|kind| kind.contains("Secure"));
            if hidden && !row.secret() {
                row.notes.push("password");
            }
            // What is in a password field stays on this computer, also where an app gives it away.
            if row.secret() {
                row.value.clear();
                continue;
            }
            let has_two_states = ["check", "radio", "switch", "toggle"].iter().any(|kind| row.role.contains(kind));
            // "Not selected" says nothing about a tick: some apps report it for every control. The value does.
            let ticked = match &element["value"] {
                _ if !has_two_states => None,
                Value::Bool(on) => Some(*on),
                Value::Number(number) => number.as_f64().map(|n| n != 0.0),
                Value::String(text) => match text.trim().to_lowercase().as_str() {
                    "1" | "1.0" | "true" | "on" | "yes" => Some(true),
                    "0" | "0.0" | "false" | "off" | "no" => Some(false),
                    _ => None,
                },
                _ => None,
            };
            let on = element["checked"].as_bool().or(ticked).or(element["selected"].as_bool().filter(|on| *on));
            if let Some(on) = on {
                if !row.notes.iter().any(|note| note.ends_with("ticked") || *note == "selected") {
                    row.notes.push(if on { "on" } else { "not on" });
                }
            } else if row.value.is_empty() && !row.role.contains("button") {
                let value = ["value_description", "value"].iter().find_map(|name| match &element[name] {
                    Value::String(text) if !text.trim().is_empty() => Some(text.trim().to_owned()),
                    Value::Number(number) => Some(number.to_string()),
                    _ => None,
                });
                let value = value.map(|v| v.strip_suffix(".0").map_or(v.clone(), str::to_owned));
                row.value = value.filter(|v| *v != row.label).unwrap_or_default();
                row.name_half();
            }
        }
    }

    /// Goes on with the numbers of a newer look, as the driver forgets older ones. False when they no longer mean the same.
    pub fn follow(&mut self, newer: &Screen) -> bool {
        let same = self.rows.iter().filter(|r| r.at.is_some()).all(|old| {
            newer.row(old.at.unwrap_or_default()).is_some_and(|new| new.role == old.role && new.label == old.label)
        });
        if same {
            self.snapshot.clone_from(&newer.snapshot);
            self.moved.clone_from(&newer.moved);
        }
        same
    }

    pub fn no_field_has_the_cursor(&self) -> bool {
        self.cursor_known && !self.cut_short && !self.cursor.and_then(|at| self.row(at)).is_some_and(Row::takes_text)
    }

    pub fn row(&self, at: u64) -> Option<&Row> {
        self.rows.iter().find(|r| r.at == Some(at))
    }

    /// What to call a control when talking to the person. A part of something, such as the hour of a time, has the name of
    /// the whole in the line before the first part.
    pub fn name(&self, row: &Row) -> String {
        let place = self.rows.iter().position(|r| r.at.is_some() && r.at == row.at && r.label == row.label);
        let before = self.rows[..place.unwrap_or(0)].iter().rev();
        let mut before = before.skip_while(|r| r.role == row.role || r.at.is_none() && !r.value.contains(char::is_alphabetic));
        match before.next() {
            Some(whole) if !row.takes_text() && (whole.at.is_none() || ["date", "time", "group"].iter().any(|kind| whole.role.contains(kind))) => {
                let name = if whole.at.is_none() { whole.value.trim() } else { whole.label.trim() };
                if name.is_empty() || row.label.to_lowercase().contains(&name.to_lowercase()) { row.label.clone() } else { format!("{name} ({})", row.label) }
            }
            _ => row.label.clone(),
        }
    }

    pub fn token(&self, at: u64) -> String {
        format!("{}:{}", self.snapshot, self.moved.get(&at).unwrap_or(&at))
    }

    /// The same look with the numbers of an older one, as those are what the model goes by. Each row is found again by its
    /// place among those of its kind and name. When one can't be, or their count changed, the look stays as it is.
    pub fn numbered_as(mut self, old: &Screen) -> Screen {
        fn kinds(screen: &Screen) -> HashMap<(&str, &str), Vec<usize>> {
            let mut kinds: HashMap<(&str, &str), Vec<usize>> = HashMap::new();
            for (i, row) in screen.rows.iter().enumerate().filter(|(_, r)| r.at.is_some()) {
                kinds.entry((&row.role, &row.label)).or_default().push(i);
            }
            kinds
        }
        let (before, now) = (kinds(old), kinds(&self));
        let mut numbers: HashMap<usize, u64> = HashMap::new();
        for (kind, places) in &before {
            let Some(found) = now.get(kind).filter(|found| found.len() == places.len()) else { return self };
            numbers.extend(found.iter().zip(places).filter_map(|(new, was)| Some((*new, old.rows[*was].at?))));
        }
        let mut free = old.rows.iter().chain(&self.rows).filter_map(|r| r.at).max().unwrap_or(0);
        let mut moved = HashMap::new();
        for (i, row) in self.rows.iter_mut().enumerate() {
            let Some(real) = row.at else { continue };
            let number = numbers.get(&i).copied().unwrap_or_else(|| {
                free += 1;
                free
            });
            if self.cursor == Some(real) && !moved.values().any(|r| *r == real) {
                self.cursor = Some(number);
            }
            moved.insert(number, real);
            row.at = Some(number);
        }
        moved.retain(|number, real| number != real);
        self.moved = moved;
        self
    }

    pub fn show(&self) -> String {
        let mut text: String = self.rows.iter().map(|r| r.show() + "\n").collect();
        if self.cut_short {
            text.push_str("(there is more in this window than could be read in time)\n");
        }
        text
    }

    /// Only what is new since `old`, when row numbers still mean the same things; otherwise None.
    pub fn show_changes(&self, old: &Screen) -> Option<String> {
        let before: HashMap<u64, &Row> = old.rows.iter().filter_map(|r| Some((r.at?, r))).collect();
        let now: HashMap<u64, &Row> = self.rows.iter().filter_map(|r| Some((r.at?, r))).collect();
        let moved = now.iter().filter(|(at, r)| before.get(at).is_some_and(|b| b.role != r.role || b.label != r.label)).count();
        // A renamed button or two is a change to tell. Many at once means the numbers have shifted.
        if moved > 3 {
            return None;
        }
        let mut text = String::new();
        for row in &self.rows {
            let known = match row.at {
                Some(at) => before.get(&at).is_some_and(|b| *b == row),
                None => old.rows.contains(row),
            };
            if !known {
                text += &format!("{}\n", row.show());
            }
        }
        let mut gone: Vec<u64> = before.keys().filter(|at| !now.contains_key(at)).copied().collect();
        gone.sort_unstable();
        if !gone.is_empty() {
            let list: Vec<String> = gone.iter().map(u64::to_string).collect();
            text += &format!("Gone: {}\n", list.join(" "));
        }
        for row in old.rows.iter().filter(|r| r.at.is_none() && !self.rows.contains(r)) {
            text += &format!("Gone: {}\n", row.show());
        }
        (text.len() < self.show().len()).then_some(text)
    }
}

impl Row {
    pub fn show(&self) -> String {
        let mut line = match self.at {
            Some(at) => format!("{at} {}", self.role),
            None => return self.value.trim().to_owned(),
        };
        if !self.label.is_empty() {
            line += &format!(" \"{}\"", self.label.trim());
        }
        if !self.value.is_empty() && self.value != self.label {
            line += &format!(" = \"{}\"", self.value.trim());
        }
        for note in &self.notes {
            line += &format!(" ({note})");
        }
        line
    }

    /// The part of a time that is morning or afternoon has no name in some apps, unlike the hour and the minutes.
    fn name_half(&mut self) {
        let half = ["am", "pm"].contains(&self.value.trim().to_lowercase().as_str());
        if half && self.at.is_some() && self.label.is_empty() && !self.takes_text() {
            self.label = "AM/PM".into();
        }
    }

    /// A field to write in.
    pub fn takes_text(&self) -> bool {
        // Text that is only shown, and a menu named after its context, are no fields.
        // A Mac names a box with suggestions "combobox". A plain menu is a "popupbutton" there, and a "combo box" on Linux.
        let field = ["textfield", "textarea", "entry", "searchfield", "combobox"].iter().any(|kind| self.role.contains(kind)) || self.role == "text";
        self.at.is_some() && field
    }

    pub fn secret(&self) -> bool {
        self.role.contains("password") || self.role.contains("secure") || self.notes.contains(&"password")
    }
}

/// One entry for each row of the tree. A value with line breaks in it carries on over the next lines.
fn entries(tree: &str) -> Vec<String> {
    let mut entries: Vec<String> = Vec::new();
    for line in tree.lines() {
        match line.trim_start().strip_prefix("- ") {
            Some(rest) => entries.push(rest.to_owned()),
            None => {
                if let Some(last) = entries.last_mut() {
                    last.push('\n');
                    last.push_str(line);
                }
            }
        }
    }
    entries
}

/// Reads a row as the driver writes it: `[4] AXTextField "Email" = "a@b.c" (hint) [enabled=false actions=[press]]` on a
/// Mac, with ` value="..."` in place of ` = "..."` on Linux. Quotes inside names and values are not escaped.
fn parse(entry: &str) -> Option<Row> {
    let mut row = Row::default();
    let mut rest = entry;
    if let Some((number, after)) = entry.strip_prefix('[').and_then(|e| e.split_once(']')) {
        row.at = Some(number.parse().ok()?);
        rest = after.trim_start();
    }
    let starts = STATES.iter().filter_map(|s| rest.find(&format!(" [{s}"))).min().filter(|_| rest.ends_with(']'));
    let (text, states) = rest.split_at(starts.unwrap_or(rest.len()));
    let name_at = [" \"", " = \"", " value=\"", " (", " checked=", " expanded="].iter().filter_map(|m| text.find(m)).min();
    let (role, text) = text.split_at(name_at.unwrap_or(text.len()));
    row.role = role.trim().trim_start_matches("AX").to_lowercase();

    let (text, tail) = match [" checked=", " expanded="].iter().filter_map(|m| text.rfind(m)).min() {
        Some(cut) if !text[cut..].contains('"') => text.split_at(cut),
        _ => (text, ""),
    };
    let value_at = [" = \"", " value=\""].iter().filter_map(|m| text.find(m).map(|at| (at, at + m.len()))).min();
    if let Some((_, from)) = value_at {
        row.value = text[from..].rsplit_once('"').map_or(&text[from..], |(value, _)| value).to_owned();
    }
    let name = &text[..value_at.map_or(text.len(), |(at, _)| at)];
    let hint = name.rfind(" (").filter(|_| name.ends_with(')'));
    if let Some(name) = name[..hint.unwrap_or(name.len())].trim_start().strip_prefix('"') {
        row.label = name.strip_suffix('"').unwrap_or(name).to_owned();
    }
    if row.label.is_empty() {
        let hint = hint.map(|at| name[at + 2..name.len() - 1].trim_start_matches("description ").trim_matches('"'));
        let shown = states.split_once("placeholder=\"").and_then(|(_, p)| p.split('"').next());
        row.label = hint.or(shown).unwrap_or_default().to_owned();
    }
    for (mark, note) in [("enabled=false", "off"), ("selected=true", "selected"), ("checked=true", "ticked"),
        ("checked=false", "not ticked"), ("expanded=true", "open"), ("expanded=false", "closed"), ("password", "password")] {
        if tail.split(' ').chain(states.split([' ', '[', ']'])).any(|s| s == mark) {
            row.notes.push(note);
        }
    }
    if row.at.is_none() && row.value.is_empty() {
        row.value = std::mem::take(&mut row.label);
    }
    Some(row)
}

const STATES: &[&str] = &["id=", "help=\"", "placeholder=\"", "enabled=", "selected=", "password", "value=\"", "actions=["];

/// Letters only: labels often carry a stand-in mark for the field inside them, or stray spaces.
fn clean(text: &str) -> String {
    text.replace('\u{fffc}', "").split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(entry: &str) -> Row {
        parse(entry).unwrap()
    }

    #[test]
    fn morning_or_afternoon_gets_a_name() {
        let screen = Screen::read("- [1] AXIncrementor \"hour\" = \"9\"\n- [2] AXIncrementor = \"PM\"\n- [3] AXTextField = \"PM\"\n", "s1", false);
        assert_eq!(screen.rows.iter().map(|r| r.label.as_str()).collect::<Vec<_>>(), ["hour", "AM/PM", ""]);
    }

    #[test]
    fn a_running_clock_does_not_count_as_change() {
        let screen = |label: &str| Screen { rows: vec![Row { label: label.into(), ..Row::default() }], ..Screen::default() };
        assert!(screen("0:09 of 3:20").alike(&screen("0:10 of 3:20")));
        assert!(!screen("Loading").alike(&screen("Play")));
        assert!(!screen("Play").alike(&Screen::default()));
    }

    #[test]
    fn a_row_keeps_its_number_when_others_come_or_go() {
        let old = Screen::read("- [1] AXTextArea \"Notes\"\n- [2] AXIncrementor \"day\"\n- [3] AXIncrementor \"day\"\n- [4] AXButton \"Save\"\n", "s1", false);
        let tree = "- [1] AXTextArea \"Notes\" = \"Hi\"\n- [2] AXGroup \"Hi\"\n- [3] AXIncrementor \"day\"\n- [4] AXIncrementor \"day\" = \"5\"\n- [5] AXButton \"Save\"\n";
        let now = Screen::read(tree, "s2", false).numbered_as(&old);
        assert_eq!((now.row(3).unwrap().value.as_str(), now.row(4).unwrap().label.as_str()), ("5", "Save"));
        let mut seen = old.clone();
        assert!(seen.follow(&now));
        assert_eq!((seen.token(1), seen.token(3), seen.token(4)), ("s2:1".into(), "s2:4".into(), "s2:5".into()));
        // One of two that look the same is gone, so there is no telling which.
        let fewer = Screen::read("- [1] AXTextArea \"Notes\"\n- [2] AXIncrementor \"day\"\n- [3] AXButton \"Save\"\n", "s3", false).numbered_as(&old);
        assert!(!seen.follow(&fewer));
    }

    #[test]
    fn reads_mac_rows() {
        let field = row("[4] AXTextField \"Email\" = \"a@b.c\" [id=mail enabled=false actions=[press]]");
        assert_eq!(field.show(), "4 textfield \"Email\" = \"a@b.c\" (off)");
        assert_eq!(row("[9] AXButton (Share) [actions=[press]]").show(), "9 button \"Share\"");
        assert_eq!(row("AXStaticText = \"Hello\"").show(), "Hello");
        assert_eq!(row("[2] AXTextField [placeholder=\"Search\" actions=[confirm]]").label, "Search");
        assert!(row("[7] AXSecureTextField \"PIN\"").secret());
    }

    #[test]
    fn what_the_rows_leave_out_is_added() {
        let tree = "- [1] AXCheckBox \"Breakfast\"\n- [2] AXRadioButton \"Aisle\"\n- [3] AXIncrementor \"day\"\n- [4] AXButton \"Save\"\n- [5] AXCheckBox \"News\"\n";
        let mut screen = Screen::read(tree, "s1", false);
        screen.add_states(&serde_json::json!([{ "element_index": 1, "selected": false, "value": "1" }, { "element_index": 2, "selected": false, "value": 0 },
            { "element_index": 3, "value": "15.0" }, { "element_index": 4, "value": "0" }, { "element_index": 5, "selected": false }]));
        assert_eq!(screen.show(), "1 checkbox \"Breakfast\" (on)\n2 radiobutton \"Aisle\" (not on)\n3 incrementor \"day\" = \"15\"\n4 button \"Save\"\n5 checkbox \"News\"\n");
    }

    #[test]
    fn what_is_in_a_password_field_is_never_kept() {
        let mut screen = Screen::read("- [1] AXSecureTextField \"PIN\" = \"1234\"\n- [2] AXTextField \"Password\"\n- [3] AXTextField \"Name\"\n", "s1", false);
        screen.add_states(&serde_json::json!([{ "element_index": 1, "value": "1234" },
            { "element_index": 2, "subrole": "AXSecureTextField", "value": "hunter2" }, { "element_index": 3, "value": "Meera", "focused": true }]));
        assert!(screen.row(1).unwrap().secret() && screen.row(2).unwrap().secret());
        assert!(!screen.show().contains("1234") && !screen.show().contains("hunter2"));
        assert_eq!(screen.cursor, Some(3));
        assert!(!screen.no_field_has_the_cursor());
        screen.cursor = None;
        assert!(screen.no_field_has_the_cursor() && !Screen::default().no_field_has_the_cursor());
    }

    #[test]
    fn only_fields_take_text() {
        let takes = |entry: &str| row(entry).takes_text();
        assert!(takes("[1] AXTextArea \"Notes\"") && takes("[2] entry \"Name\"") && takes("[3] AXTextField \"To\"") && takes("[6] AXComboBox \"City\""));
        assert!(!takes("[4] AXStaticText \"Send\"") && !takes("[5] AXContextMenu \"Edit\"") && !takes("[7] AXPopUpButton \"Country\"") && !takes("[8] combo box \"Country\""));
    }

    #[test]
    fn quotes_and_brackets_in_names_survive() {
        assert_eq!(row("[1] push button \"Say \"hi\" [now]\" [actions=[press]]").label, "Say \"hi\" [now]");
        assert_eq!(row("[3] check box \"News\" checked=true [actions=[toggle]]").show(), "3 check box \"News\" (ticked)");
    }

    #[test]
    fn a_real_chrome_window_shrinks_and_keeps_every_field() {
        let tree = include_str!("../tests/chrome-form.txt");
        let screen = Screen::read(tree, "s1", false);
        let shown = screen.show();
        assert!(shown.len() * 3 < tree.len(), "{} of {} bytes\n{shown}", shown.len(), tree.len());
        for wanted in ["Phone: +91 90000 12345", "entry \"Referral code\"", "push button \"Save draft\""] {
            assert_eq!(shown.matches(wanted).count(), 1, "{wanted}\n{shown}");
        }
    }

    #[test]
    fn changes_are_told_alone_until_the_numbers_shift() {
        let tree = |name: &str, extra: &str| format!("- [0] AXButton \"Save\"\n- [1] AXTextField \"Name\" = \"{name}\"\n- [2] AXButton \"A\"\n- [3] AXButton \"B\"\n- [4] AXButton \"C\"\n{extra}");
        let old = Screen::read(&tree("", ""), "s1", false);
        let new = Screen::read(&tree("Meera", "- AXStaticText = \"Saved\"\n"), "s2", false);
        assert_eq!(new.show_changes(&old).as_deref(), Some("1 textfield \"Name\" = \"Meera\"\nSaved\n"));
        assert_eq!(new.show_changes(&new).as_deref(), Some(""));
        let shifted = Screen::read("- [0] AXButton \"New\"\n- [1] AXButton \"Save\"\n- [2] AXTextField \"Name\"\n- [3] AXButton \"A\"\n- [4] AXButton \"B\"\n", "s3", false);
        assert_eq!(shifted.show_changes(&old), None);
    }
}
