// SPDX-License-Identifier: AGPL-3.0-only
//! A streaming G-code interpreter: feed it lines, get events with machine positions.
//!
//! It tracks absolute and relative modes (`G90`/`G91`, `M82`/`M83`), `G92` offsets, the feed
//! rate, homing, and the comments slicers use for layers and features. Arcs (`G2`/`G3`) are
//! treated as straight moves to their end point. Klipper's extended commands are recognised
//! where they matter (`TEMPERATURE_WAIT`, `SET_VELOCITY_LIMIT`, `M204`).

/// A heater a temperature command targets.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Heater {
    Nozzle,
    Bed,
}

/// What a line did.
#[derive(Debug, Clone, PartialEq)]
pub enum Event<'a> {
    /// A linear move. Positions are machine coordinates (after `G92` offsets); `de` is the
    /// extruder change in mm of filament; `feed` in mm/min.
    Move { from: [f64; 3], to: [f64; 3], de: f64, feed: f64 },
    /// `G28`.
    Home,
    /// `M104`/`M109`/`M140`/`M190`, or Klipper's `TEMPERATURE_WAIT`.
    Temperature { heater: Heater, target: f64, wait: bool },
    /// `G4`, in seconds.
    Dwell(f64),
    /// `M204` or `SET_VELOCITY_LIMIT ACCEL=` (mm/s²) and `SQUARE_CORNER_VELOCITY=` (mm/s).
    Limits { acceleration: Option<f64>, square_corner_velocity: Option<f64> },
    /// `;LAYER_CHANGE` (and similar markers).
    LayerChange,
    /// `;Z:` value.
    LayerZ(f64),
    /// `;HEIGHT:` value.
    LayerHeight(f64),
    /// `;TYPE:` or `; FEATURE:` value, as written.
    Feature(&'a str),
    /// Any other comment, without the `;` and leading spaces.
    Comment(&'a str),
    /// A command this interpreter couldn't read; `message` says why.
    Malformed { message: String },
}

/// The interpreter's state between lines.
#[derive(Debug, Clone)]
pub struct Parser {
    /// Machine position x, y, z.
    pub position: [f64; 3],
    /// The logical extruder position (what `E` refers to in absolute mode).
    pub e: f64,
    /// `G92` offsets: logical = machine − offset.
    pub offset: [f64; 3],
    pub absolute_xyz: bool,
    pub absolute_e: bool,
    /// mm/min; 0 until a line sets it.
    pub feed: f64,
    /// 1-based number of the line being read.
    pub line: usize,
}

impl Default for Parser {
    fn default() -> Self {
        Parser { position: [0.0; 3], e: 0.0, offset: [0.0; 3], absolute_xyz: true, absolute_e: true, feed: 0.0, line: 0 }
    }
}

/// Splits a line into its code part and comment (without the `;`).
fn split_comment(line: &str) -> (&str, Option<&str>) {
    match line.find(';') {
        Some(i) => (&line[..i], Some(&line[i + 1..])),
        None => (line, None),
    }
}

/// One `letter number` word.
#[derive(Debug, Clone, Copy)]
struct Word {
    letter: u8,
    value: f64,
}

fn parse_words(code: &str) -> Result<Vec<Word>, String> {
    let mut words = Vec::with_capacity(6);
    for token in code.split_ascii_whitespace() {
        let bytes = token.as_bytes();
        let letter = bytes[0].to_ascii_uppercase();
        if !letter.is_ascii_alphabetic() {
            return Err(format!("unexpected '{token}'"));
        }
        let number = &token[1..];
        if number.is_empty() {
            return Err(format!("'{}' has no number", letter as char));
        }
        let value: f64 = number.parse().map_err(|_| format!("'{token}' isn't a number"))?;
        if !value.is_finite() {
            return Err(format!("'{token}' isn't a finite number"));
        }
        words.push(Word { letter, value });
    }
    Ok(words)
}

fn word(words: &[Word], letter: u8) -> Option<f64> {
    words.iter().find(|w| w.letter == letter).map(|w| w.value)
}

/// `KEY=value` parameters of an extended (Klipper) command.
fn extended_param<'a>(code: &'a str, key: &str) -> Option<&'a str> {
    code.split_ascii_whitespace().skip(1).find_map(|p| {
        let (k, v) = p.split_once('=')?;
        k.eq_ignore_ascii_case(key).then_some(v)
    })
}

impl Parser {
    pub fn new() -> Self {
        Self::default()
    }

    /// Reads one line (without its newline) and reports what it did.
    pub fn line<'a>(&mut self, text: &'a str, mut emit: impl FnMut(Event<'a>)) {
        self.line += 1;
        let (code, comment) = split_comment(text);
        if let Some(comment) = comment {
            self.comment(comment.trim(), &mut emit);
        }
        let code = code.trim();
        if code.is_empty() {
            return;
        }
        // Strip a line number (`N123`) and checksum (`*45`).
        let code = match code.find('*') {
            Some(i) => code[..i].trim_end(),
            None => code,
        };
        let code = if code.starts_with(['N', 'n']) && code[1..].starts_with(|c: char| c.is_ascii_digit()) {
            code.split_once(char::is_whitespace).map_or("", |(_, rest)| rest.trim_start())
        } else {
            code
        };
        let first = code.split_ascii_whitespace().next().unwrap_or("");
        let head = first.as_bytes();
        let is_standard = head.len() >= 2
            && matches!(head[0].to_ascii_uppercase(), b'G' | b'M' | b'T')
            && head[1..].iter().all(|c| c.is_ascii_digit() || *c == b'.');
        if !is_standard {
            self.extended(code, first, &mut emit);
            return;
        }
        if first.eq_ignore_ascii_case("G28") {
            // Axis letters stand alone here (`G28 X Y`); any numbers after them are ignored.
            let letters: Vec<u8> =
                code.split_ascii_whitespace().skip(1).filter_map(|t| t.bytes().next()).map(|b| b.to_ascii_uppercase()).collect();
            let all = !letters.iter().any(|l| matches!(l, b'X' | b'Y' | b'Z'));
            for (i, axis) in [b'X', b'Y', b'Z'].iter().enumerate() {
                if all || letters.contains(axis) {
                    self.position[i] = 0.0;
                    self.offset[i] = 0.0;
                }
            }
            return emit(Event::Home);
        }
        // Commands whose arguments are text: messages, file names, object names (`M486 Apart`).
        if ["M23", "M28", "M30", "M32", "M117", "M118", "M486", "M928"].iter().any(|c| first.eq_ignore_ascii_case(c)) {
            return;
        }
        let words = match parse_words(code) {
            Ok(words) => words,
            Err(message) => return emit(Event::Malformed { message }),
        };
        let command = &first.to_ascii_uppercase();
        let args = &words[1..];
        match command.as_str() {
            "G0" | "G1" | "G2" | "G3" | "G00" | "G01" | "G02" | "G03" => self.motion(args, &mut emit),
            "G4" => {
                let seconds = word(args, b'S').unwrap_or(0.0) + word(args, b'P').unwrap_or(0.0) / 1000.0;
                emit(Event::Dwell(seconds.max(0.0)));
            }
            "G90" => self.absolute_xyz = true,
            "G91" => self.absolute_xyz = false,
            "M82" => self.absolute_e = true,
            "M83" => self.absolute_e = false,
            "G92" => {
                for (i, letter) in [b'X', b'Y', b'Z'].iter().enumerate() {
                    if let Some(v) = word(args, *letter) {
                        self.offset[i] = self.position[i] - v;
                    }
                }
                if let Some(v) = word(args, b'E') {
                    self.e = v;
                }
            }
            "M104" | "M109" | "M140" | "M190" => {
                let heater = if command.starts_with("M10") { Heater::Nozzle } else { Heater::Bed };
                let wait = command == "M109" || command == "M190";
                let target = word(args, b'S').or_else(|| word(args, b'R'));
                if let Some(target) = target {
                    emit(Event::Temperature { heater, target, wait });
                } else if wait {
                    emit(Event::Malformed { message: format!("{command} without a target") });
                }
            }
            "M204" => {
                let acceleration = word(args, b'S').or_else(|| word(args, b'P'));
                emit(Event::Limits { acceleration, square_corner_velocity: None });
            }
            _ => {}
        }
    }

    fn motion<'a>(&mut self, args: &[Word], emit: &mut impl FnMut(Event<'a>)) {
        if let Some(f) = word(args, b'F') {
            self.feed = f;
        }
        let from = self.position;
        let mut to = from;
        for (i, letter) in [b'X', b'Y', b'Z'].iter().enumerate() {
            if let Some(v) = word(args, *letter) {
                to[i] = if self.absolute_xyz { v + self.offset[i] } else { from[i] + v };
            }
        }
        let de = match word(args, b'E') {
            Some(v) if self.absolute_e => {
                let de = v - self.e;
                self.e = v;
                de
            }
            Some(v) => {
                self.e += v;
                v
            }
            None => 0.0,
        };
        self.position = to;
        emit(Event::Move { from, to, de, feed: self.feed });
    }

    fn extended<'a>(&mut self, code: &'a str, first: &str, emit: &mut impl FnMut(Event<'a>)) {
        let number = |key: &str| extended_param(code, key).and_then(|v| v.parse::<f64>().ok());
        if first.eq_ignore_ascii_case("TEMPERATURE_WAIT") {
            let sensor = extended_param(code, "SENSOR").unwrap_or("");
            let heater = if sensor.eq_ignore_ascii_case("heater_bed") { Heater::Bed } else { Heater::Nozzle };
            if let Some(target) = number("MINIMUM").or_else(|| number("MAXIMUM")) {
                emit(Event::Temperature { heater, target, wait: true });
            }
        } else if first.eq_ignore_ascii_case("SET_VELOCITY_LIMIT") {
            emit(Event::Limits { acceleration: number("ACCEL"), square_corner_velocity: number("SQUARE_CORNER_VELOCITY") });
        }
    }

    fn comment<'a>(&mut self, comment: &'a str, emit: &mut impl FnMut(Event<'a>)) {
        let upper_prefix = |prefix: &str| -> Option<&'a str> {
            let head = comment.get(..prefix.len())?;
            head.eq_ignore_ascii_case(prefix).then(|| comment[prefix.len()..].trim())
        };
        if upper_prefix("LAYER_CHANGE").is_some_and(str::is_empty) || upper_prefix("CHANGE_LAYER").is_some_and(str::is_empty) {
            emit(Event::LayerChange);
        } else if let Some(v) = upper_prefix("Z:") {
            if let Ok(z) = v.parse() {
                emit(Event::LayerZ(z));
            }
        } else if let Some(v) = upper_prefix("HEIGHT:") {
            if let Ok(h) = v.parse() {
                emit(Event::LayerHeight(h));
            }
        } else if let Some(v) = upper_prefix("TYPE:").or_else(|| upper_prefix("FEATURE:")) {
            emit(Event::Feature(v));
        } else if upper_prefix("LAYER:").is_some() {
            // Cura's layer marker.
            emit(Event::LayerChange);
        } else {
            emit(Event::Comment(comment));
        }
    }
}
