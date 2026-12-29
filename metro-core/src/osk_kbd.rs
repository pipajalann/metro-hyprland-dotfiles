use crate::json::{self, Json};
use crate::sys;
use std::ffi::c_void;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, Write};
use std::os::unix::io::AsRawFd;
use std::thread;
use std::time::Duration;

unsafe extern "C" {
    fn ioctl(fd: i32, request: usize, ...) -> i32;
}

const UI_DEV_CREATE: usize = 0x5501;
const UI_DEV_DESTROY: usize = 0x5502;
const UI_DEV_SETUP: usize = 0x405c_5503;
const UI_SET_EVBIT: usize = 0x4004_5564;
const UI_SET_KEYBIT: usize = 0x4004_5565;

const EV_SYN: u16 = 0x00;
const EV_KEY: u16 = 0x01;
const SYN_REPORT: u16 = 0x00;

const KEY_LEFTSHIFT: u16 = 42;
const KEY_LEFTCTRL: u16 = 29;
const KEY_LEFTALT: u16 = 56;
const KEY_LEFTMETA: u16 = 125;

#[repr(C)]
struct InputId {
    bustype: u16,
    vendor: u16,
    product: u16,
    version: u16,
}

#[repr(C)]
struct UinputSetup {
    id: InputId,
    name: [u8; 80],
    ff_effects_max: u32,
}

#[repr(C)]
struct InputEvent {
    tv_sec: i64,
    tv_usec: i64,
    ev_type: u16,
    code: u16,
    value: i32,
}

pub fn key_from_name(name: &str) -> Option<u16> {
    match name {
        "ESC" => Some(1),
        "1" => Some(2),
        "2" => Some(3),
        "3" => Some(4),
        "4" => Some(5),
        "5" => Some(6),
        "6" => Some(7),
        "7" => Some(8),
        "8" => Some(9),
        "9" => Some(10),
        "0" => Some(11),
        "MINUS" => Some(12),
        "EQUAL" => Some(13),
        "BACKSPACE" => Some(14),
        "TAB" => Some(15),
        "Q" => Some(16),
        "W" => Some(17),
        "E" => Some(18),
        "R" => Some(19),
        "T" => Some(20),
        "Y" => Some(21),
        "U" => Some(22),
        "I" => Some(23),
        "O" => Some(24),
        "P" => Some(25),
        "LEFTBRACE" => Some(26),
        "RIGHTBRACE" => Some(27),
        "ENTER" => Some(28),
        "CTRL" | "LEFTCTRL" => Some(29),
        "A" => Some(30),
        "S" => Some(31),
        "D" => Some(32),
        "F" => Some(33),
        "G" => Some(34),
        "H" => Some(35),
        "J" => Some(36),
        "K" => Some(37),
        "L" => Some(38),
        "SEMICOLON" => Some(39),
        "APOSTROPHE" => Some(40),
        "GRAVE" => Some(41),
        "SHIFT" | "LEFTSHIFT" => Some(42),
        "BACKSLASH" => Some(43),
        "Z" => Some(44),
        "X" => Some(45),
        "C" => Some(46),
        "V" => Some(47),
        "B" => Some(48),
        "N" => Some(49),
        "M" => Some(50),
        "COMMA" => Some(51),
        "DOT" => Some(52),
        "SLASH" => Some(53),
        "ALT" | "LEFTALT" => Some(56),
        "SPACE" => Some(57),
        "CAPSLOCK" => Some(58),
        "F5" => Some(63),
        "F11" => Some(87),
        "HOME" => Some(102),
        "UP" => Some(103),
        "LEFT" => Some(105),
        "RIGHT" => Some(106),
        "END" => Some(107),
        "DOWN" => Some(108),
        "DELETE" => Some(111),
        "SUPER" | "LEFTMETA" => Some(125),
        _ => None,
    }
}

pub fn ascii_char_to_key(ch: char) -> Option<(u16, bool)> {
    match ch {
        'a'..='z' => {
            let name = ch.to_ascii_uppercase().to_string();
            key_from_name(&name).map(|k| (k, false))
        }
        'A'..='Z' => {
            let name = ch.to_string();
            key_from_name(&name).map(|k| (k, true))
        }
        '0'..='9' => {
            let name = ch.to_string();
            key_from_name(&name).map(|k| (k, false))
        }
        ' ' => Some((57, false)),
        '\n' | '\r' => Some((28, false)),
        '\t' => Some((15, false)),
        '-' => Some((12, false)),
        '_' => Some((12, true)),
        '=' => Some((13, false)),
        '+' => Some((13, true)),
        '[' => Some((26, false)),
        '{' => Some((26, true)),
        ']' => Some((27, false)),
        '}' => Some((27, true)),
        ';' => Some((39, false)),
        ':' => Some((39, true)),
        '\'' => Some((40, false)),
        '"' => Some((40, true)),
        '`' => Some((41, false)),
        '~' => Some((41, true)),
        '\\' => Some((43, false)),
        '|' => Some((43, true)),
        ',' => Some((51, false)),
        '<' => Some((51, true)),
        '.' => Some((52, false)),
        '>' => Some((52, true)),
        '/' => Some((53, false)),
        '?' => Some((53, true)),
        '!' => Some((2, true)),
        '@' => Some((3, true)),
        '#' => Some((4, true)),
        '$' => Some((5, true)),
        '%' => Some((6, true)),
        '^' => Some((7, true)),
        '&' => Some((8, true)),
        '*' => Some((9, true)),
        '(' => Some((10, true)),
        ')' => Some((11, true)),
        _ => None,
    }
}

pub struct VirtualKeyboard {
    file: File,
}

impl VirtualKeyboard {
    pub fn open() -> Result<Self, String> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .open("/dev/uinput")
            .map_err(|e| format!("Cannot open /dev/uinput: {}", e))?;
        let fd = file.as_raw_fd();
        unsafe {
            if ioctl(fd, UI_SET_EVBIT, EV_KEY as i32) < 0 {
                return Err("uinput UI_SET_EVBIT failed".into());
            }
            for code in 1..=125 {
                if ioctl(fd, UI_SET_KEYBIT, code) < 0 {
                    return Err("uinput UI_SET_KEYBIT failed".into());
                }
            }
            let mut setup = UinputSetup {
                id: InputId {
                    bustype: 0x03, // BUS_USB
                    vendor: 0x1209,
                    product: 0x4d55,
                    version: 1,
                },
                name: [0u8; 80],
                ff_effects_max: 0,
            };
            let label = b"Metro Virtual Keyboard";
            setup.name[..label.len()].copy_from_slice(label);
            if ioctl(fd, UI_DEV_SETUP, &setup as *const UinputSetup as *const c_void) < 0 {
                return Err("uinput UI_DEV_SETUP failed".into());
            }
            if ioctl(fd, UI_DEV_CREATE) < 0 {
                return Err("uinput UI_DEV_CREATE failed".into());
            }
        }
        // Brief settle so Hyprland/libinput registers the virtual keyboard device
        thread::sleep(Duration::from_millis(80));
        Ok(Self { file })
    }

    fn emit(&mut self, ev_type: u16, code: u16, value: i32) -> Result<(), String> {
        let ev = InputEvent {
            tv_sec: 0,
            tv_usec: 0,
            ev_type,
            code,
            value,
        };
        let bytes = unsafe {
            std::slice::from_raw_parts(
                (&ev as *const InputEvent) as *const u8,
                std::mem::size_of::<InputEvent>(),
            )
        };
        self.file.write_all(bytes).map_err(|e| e.to_string())
    }

    fn syn(&mut self) -> Result<(), String> {
        self.emit(EV_SYN, SYN_REPORT, 0)
    }

    fn key_event(&mut self, code: u16, down: bool) -> Result<(), String> {
        self.emit(EV_KEY, code, if down { 1 } else { 0 })?;
        self.syn()
    }

    pub fn tap(&mut self, code: u16) -> Result<(), String> {
        self.key_event(code, true)?;
        thread::sleep(Duration::from_millis(4));
        self.key_event(code, false)
    }

    pub fn combo(&mut self, mods: &[u16], code: u16) -> Result<(), String> {
        for &m in mods {
            self.key_event(m, true)?;
        }
        thread::sleep(Duration::from_millis(4));
        self.key_event(code, true)?;
        thread::sleep(Duration::from_millis(4));
        self.key_event(code, false)?;
        thread::sleep(Duration::from_millis(4));
        for &m in mods.iter().rev() {
            self.key_event(m, false)?;
        }
        Ok(())
    }

    pub fn type_ascii(&mut self, text: &str) -> Result<(), String> {
        for ch in text.chars().take(512) {
            if let Some((code, shifted)) = ascii_char_to_key(ch) {
                if shifted {
                    self.combo(&[KEY_LEFTSHIFT], code)?;
                } else {
                    self.tap(code)?;
                }
                thread::sleep(Duration::from_millis(2));
            }
        }
        Ok(())
    }
}

impl Drop for VirtualKeyboard {
    fn drop(&mut self) {
        unsafe {
            let _ = ioctl(self.file.as_raw_fd(), UI_DEV_DESTROY);
        }
    }
}

pub fn mod_code(name: &str) -> Option<u16> {
    match name {
        "SHIFT" => Some(KEY_LEFTSHIFT),
        "CTRL" => Some(KEY_LEFTCTRL),
        "ALT" => Some(KEY_LEFTALT),
        "SUPER" => Some(KEY_LEFTMETA),
        _ => None,
    }
}

pub fn run(_args: &[String]) {
    sys::die_with_parent();
    let mut kbd = match VirtualKeyboard::open() {
        Ok(k) => k,
        Err(e) => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str(e)),
            ]));
            std::process::exit(1);
        }
    };

    json::emit(&Json::obj(vec![("ready", Json::Bool(true))]));

    let stdin = io::stdin();
    for line in stdin.lock().lines() {
        let Ok(raw) = line else { break };
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let parts: Vec<&str> = trimmed.split_whitespace().collect();
        match parts.as_slice() {
            ["quit"] => break,
            ["tap", k] => {
                if let Some(code) = key_from_name(k) {
                    let _ = kbd.tap(code);
                }
            }
            ["shift_tap", k] => {
                if let Some(code) = key_from_name(k) {
                    let _ = kbd.combo(&[KEY_LEFTSHIFT], code);
                }
            }
            ["combo", m, k] => {
                if let (Some(mc), Some(kc)) = (mod_code(m), key_from_name(k)) {
                    let _ = kbd.combo(&[mc], kc);
                }
            }
            ["combo2", m1, m2, k] => {
                if let (Some(c1), Some(c2), Some(kc)) = (mod_code(m1), mod_code(m2), key_from_name(k)) {
                    let _ = kbd.combo(&[c1, c2], kc);
                }
            }
            ["down", k] => {
                if let Some(code) = key_from_name(k) {
                    let _ = kbd.key_event(code, true);
                }
            }
            ["up", k] => {
                if let Some(code) = key_from_name(k) {
                    let _ = kbd.key_event(code, false);
                }
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_osk_key_lookup_and_struct_sizes() {
        assert_eq!(std::mem::size_of::<UinputSetup>(), 92);
        assert_eq!(std::mem::size_of::<InputEvent>(), 24);
        assert_eq!(key_from_name("A"), Some(30));
        assert_eq!(key_from_name("ENTER"), Some(28));
        assert_eq!(key_from_name("SPACE"), Some(57));
        assert_eq!(key_from_name("BACKSPACE"), Some(14));
        assert_eq!(key_from_name("LEFT"), Some(105));
        assert_eq!(key_from_name("F5"), Some(63));
        assert_eq!(key_from_name("UNKNOWN_KEY"), None);
        assert_eq!(ascii_char_to_key('a'), Some((30, false)));
        assert_eq!(ascii_char_to_key('A'), Some((30, true)));
        assert_eq!(ascii_char_to_key('!'), Some((2, true)));
        assert_eq!(ascii_char_to_key(' '), Some((57, false)));
    }
}
