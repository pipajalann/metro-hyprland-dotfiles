use std::env;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::io::RawFd;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

pub static STOP_REQUESTED: AtomicBool = AtomicBool::new(false);

const SIGINT: i32 = 2;
const SIGTERM: i32 = 15;
const SIGPIPE: i32 = 13;
const SIG_IGN: usize = 1;

const LOCK_EX: i32 = 2;
const LOCK_UN: i32 = 8;
const F_GETFD: i32 = 1;
const F_SETFD: i32 = 2;
const FD_CLOEXEC: i32 = 1;

pub const POLLIN: i16 = 0x0001;

#[repr(C)]
pub struct PollFd {
    pub fd: i32,
    pub events: i16,
    pub revents: i16,
}

#[repr(C)]
#[derive(Default, Copy, Clone)]
pub struct InputAbsInfo {
    pub value: i32,
    pub minimum: i32,
    pub maximum: i32,
    pub fuzz: i32,
    pub flat: i32,
    pub resolution: i32,
}

#[repr(C)]
#[derive(Default)]
struct Tm {
    tm_sec: i32,
    tm_min: i32,
    tm_hour: i32,
    tm_mday: i32,
    tm_mon: i32,
    tm_year: i32,
    tm_wday: i32,
    tm_yday: i32,
    tm_isdst: i32,
    tm_gmtoff: isize,
    tm_zone: *const u8,
}

unsafe extern "C" {
    fn getuid() -> u32;
    fn sync();
    fn flock(fd: i32, operation: i32) -> i32;
    fn poll(fds: *mut PollFd, nfds: usize, timeout: i32) -> i32;
    fn ioctl(fd: i32, request: usize, ...) -> i32;
    fn signal(sig: i32, handler: usize) -> usize;
    fn time(tloc: *mut i64) -> i64;
    fn localtime_r(timep: *const i64, result: *mut Tm) -> *mut Tm;
    fn fork() -> i32;
    fn _exit(status: i32) -> !;
    fn setsid() -> i32;
    fn kill(pid: i32, sig: i32) -> i32;
    fn pipe(fds: *mut i32) -> i32;
    fn fcntl(fd: i32, cmd: i32, ...) -> i32;
    fn close(fd: i32) -> i32;
    fn grantpt(fd: i32) -> i32;
    fn unlockpt(fd: i32) -> i32;
    fn ptsname_r(fd: i32, buf: *mut u8, buflen: usize) -> i32;
    fn read(fd: i32, buf: *mut std::ffi::c_void, count: usize) -> isize;
    fn write(fd: i32, buf: *const std::ffi::c_void, count: usize) -> isize;
    fn prctl(option: i32, arg2: usize, arg3: usize, arg4: usize, arg5: usize) -> i32;
}

pub fn die_with_parent() {
    unsafe {
        // PR_SET_PDEATHSIG (1) -> SIGTERM (15) so child daemons never outlive Quickshell
        let _ = prctl(1, 15, 0, 0, 0);
    }
}

extern "C" fn handle_stop_signal(_sig: i32) {
    STOP_REQUESTED.store(true, Ordering::SeqCst);
}

pub fn install_stop_handlers() {
    unsafe {
        signal(SIGTERM, handle_stop_signal as *const () as usize);
        signal(SIGINT, handle_stop_signal as *const () as usize);
        signal(SIGPIPE, SIG_IGN);
    }
}

pub fn current_uid() -> u32 {
    unsafe { getuid() }
}

pub fn sync_filesystems() {
    unsafe { sync() }
}

pub fn flock_exclusive(fd: RawFd) -> bool {
    unsafe { flock(fd, LOCK_EX) == 0 }
}

pub fn flock_unlock(fd: RawFd) {
    unsafe {
        let _ = flock(fd, LOCK_UN);
    }
}

pub fn poll_readable(fd: RawFd, timeout_ms: i32) -> i32 {
    let mut pfd = PollFd {
        fd,
        events: POLLIN,
        revents: 0,
    };
    unsafe { poll(&mut pfd as *mut PollFd, 1, timeout_ms) }
}

pub fn poll_two(fd1: RawFd, fd2: Option<RawFd>, timeout_ms: i32) -> (bool, bool) {
    let mut pfds = [
        PollFd {
            fd: fd1,
            events: POLLIN,
            revents: 0,
        },
        PollFd {
            fd: fd2.unwrap_or(-1),
            events: POLLIN,
            revents: 0,
        },
    ];
    let nfds = if fd2.is_some() { 2 } else { 1 };
    let rc = unsafe { poll(pfds.as_mut_ptr(), nfds, timeout_ms) };
    if rc <= 0 {
        return (false, false);
    }
    ((pfds[0].revents & POLLIN) != 0, nfds == 2 && (pfds[1].revents & POLLIN) != 0)
}

pub fn open_pty() -> std::io::Result<(RawFd, RawFd)> {
    use std::fs::OpenOptions;
    use std::os::unix::fs::OpenOptionsExt;
    use std::os::unix::io::IntoRawFd;

    // O_NOCTTY = 0o400 on Linux
    const O_NOCTTY: i32 = 0o400;
    let master = OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(O_NOCTTY)
        .open("/dev/ptmx")?;
    let mfd = master.into_raw_fd();

    let mut name_buf = [0u8; 128];
    let ok = unsafe {
        grantpt(mfd) == 0
            && unlockpt(mfd) == 0
            && ptsname_r(mfd, name_buf.as_mut_ptr(), name_buf.len()) == 0
    };
    if !ok {
        close_fd(mfd);
        return Err(std::io::Error::last_os_error());
    }
    let nul = name_buf.iter().position(|&b| b == 0).unwrap_or(name_buf.len());
    let slave_path = String::from_utf8_lossy(&name_buf[..nul]).into_owned();
    let slave = match OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(O_NOCTTY)
        .open(&slave_path)
    {
        Ok(f) => f,
        Err(e) => {
            close_fd(mfd);
            return Err(e);
        }
    };
    Ok((mfd, slave.into_raw_fd()))
}

pub fn fd_read(fd: RawFd, buf: &mut [u8]) -> isize {
    unsafe { read(fd, buf.as_mut_ptr() as *mut std::ffi::c_void, buf.len()) }
}

pub fn fd_write_all(fd: RawFd, data: &[u8]) {
    let mut off = 0;
    while off < data.len() {
        let n = unsafe { write(fd, data[off..].as_ptr() as *const std::ffi::c_void, data.len() - off) };
        if n <= 0 {
            break;
        }
        off += n as usize;
    }
}

pub fn ioctl_eviocgabs(fd: RawFd, code: u32) -> Option<InputAbsInfo> {
    // _IOR('E', 0x40 + code, struct input_absinfo [24 bytes])
    let req: usize = (2usize << 30) | (24usize << 16) | ((b'E' as usize) << 8) | (0x40 + code as usize);
    let mut info = InputAbsInfo::default();
    let rc = unsafe { ioctl(fd, req, &mut info as *mut InputAbsInfo) };
    if rc == 0 {
        Some(info)
    } else {
        None
    }
}

pub fn local_hhmm() -> String {
    unsafe {
        let now = time(std::ptr::null_mut());
        let mut tm = Tm::default();
        if !localtime_r(&now as *const i64, &mut tm as *mut Tm).is_null() {
            return format!("{:02}:{:02}", tm.tm_hour, tm.tm_min);
        }
    }
    "00:00".to_string()
}

pub fn local_timestamp_compact() -> String {
    unsafe {
        let now = time(std::ptr::null_mut());
        let mut tm = Tm::default();
        if !localtime_r(&now as *const i64, &mut tm as *mut Tm).is_null() {
            return format!(
                "{:04}{:02}{:02}-{:02}{:02}{:02}",
                tm.tm_year + 1900,
                tm.tm_mon + 1,
                tm.tm_mday,
                tm.tm_hour,
                tm.tm_min,
                tm.tm_sec
            );
        }
    }
    "20260101-000000".to_string()
}

pub fn unix_millis() -> u128 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0)
}

pub fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/"))
}

pub fn terminate_pid(pid: u32) {
    unsafe {
        let _ = kill(pid as i32, SIGTERM);
    }
}

pub fn kill_pid_sig(pid: i32, sig: i32) -> i32 {
    unsafe { kill(pid, sig) }
}

pub fn create_pipe() -> std::io::Result<(RawFd, RawFd)> {
    let mut fds = [0i32; 2];
    let rc = unsafe { pipe(fds.as_mut_ptr()) };
    if rc != 0 {
        return Err(std::io::Error::last_os_error());
    }
    // Set FD_CLOEXEC on both ends by default so unrelated children don't inherit them
    unsafe {
        let f0 = fcntl(fds[0], F_GETFD);
        if f0 >= 0 {
            let _ = fcntl(fds[0], F_SETFD, f0 | FD_CLOEXEC);
        }
        let f1 = fcntl(fds[1], F_GETFD);
        if f1 >= 0 {
            let _ = fcntl(fds[1], F_SETFD, f1 | FD_CLOEXEC);
        }
    }
    Ok((fds[0], fds[1]))
}

pub fn clear_cloexec(fd: RawFd) {
    unsafe {
        let flags = fcntl(fd, F_GETFD);
        if flags >= 0 {
            let _ = fcntl(fd, F_SETFD, flags & !FD_CLOEXEC);
        }
    }
}

pub fn close_fd(fd: RawFd) {
    unsafe {
        let _ = close(fd);
    }
}

pub struct CmdBytesOutput {
    pub code: i32,
    pub stdout: Vec<u8>,
}

pub fn run_cmd_bytes(
    program: &str,
    args: &[&str],
    stdin_data: Option<&[u8]>,
    timeout_ms: u64,
) -> CmdBytesOutput {
    let mut cmd = Command::new(program);
    cmd.args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    if stdin_data.is_some() {
        cmd.stdin(Stdio::piped());
    } else {
        cmd.stdin(Stdio::null());
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(_) => {
            return CmdBytesOutput {
                code: 1,
                stdout: Vec::new(),
            };
        }
    };

    if let Some(data) = stdin_data {
        if let Some(mut child_in) = child.stdin.take() {
            let owned = data.to_vec();
            thread::spawn(move || {
                let _ = child_in.write_all(&owned);
            });
        }
    }

    let stdout_handle = child.stdout.take().map(|mut s| {
        thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = s.read_to_end(&mut buf);
            buf
        })
    });

    let deadline = Instant::now() + Duration::from_millis(timeout_ms);
    let mut exit_code = 1;
    let mut sleep_ms = 1u64;
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                exit_code = status.code().unwrap_or(1);
                break;
            }
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    exit_code = 124;
                    break;
                }
                thread::sleep(Duration::from_millis(sleep_ms));
                sleep_ms = (sleep_ms * 2).min(8);
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break;
            }
        }
    }

    let out_bytes = stdout_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();

    CmdBytesOutput {
        code: exit_code,
        stdout: out_bytes,
    }
}

pub fn spawn_detached(program: &str, args: &[&str]) -> bool {
    let mut cmd = Command::new(program);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    unsafe {
        cmd.pre_exec(|| {
            let pid = fork();
            if pid < 0 {
                return Err(std::io::Error::last_os_error());
            }
            if pid > 0 {
                _exit(0);
            }
            setsid();
            Ok(())
        });
    }
    match cmd.spawn() {
        Ok(mut child) => {
            let _ = child.wait();
            true
        }
        Err(_) => false,
    }
}

pub struct CmdOutput {
    pub code: i32,
    pub stdout: String,
    pub stderr: String,
}

pub fn run_cmd(program: &str, args: &[&str], stdin_data: Option<&[u8]>, timeout_ms: u64) -> CmdOutput {
    let mut cmd = Command::new(program);
    cmd.args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if stdin_data.is_some() {
        cmd.stdin(Stdio::piped());
    } else {
        cmd.stdin(Stdio::null());
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(e) => {
            return CmdOutput {
                code: 1,
                stdout: String::new(),
                stderr: e.to_string(),
            };
        }
    };

    if let Some(data) = stdin_data {
        if let Some(mut child_in) = child.stdin.take() {
            let owned = data.to_vec();
            thread::spawn(move || {
                let _ = child_in.write_all(&owned);
            });
        }
    }

    let stdout_handle = child.stdout.take().map(|mut s| {
        thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = s.read_to_end(&mut buf);
            buf
        })
    });
    let stderr_handle = child.stderr.take().map(|mut s| {
        thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = s.read_to_end(&mut buf);
            buf
        })
    });

    let deadline = Instant::now() + Duration::from_millis(timeout_ms);
    let mut exit_code = 1;
    let mut sleep_ms = 1u64;
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                exit_code = status.code().unwrap_or(1);
                break;
            }
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    exit_code = 124;
                    break;
                }
                thread::sleep(Duration::from_millis(sleep_ms));
                sleep_ms = (sleep_ms * 2).min(8);
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break;
            }
        }
    }

    let out_bytes = stdout_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();
    let err_bytes = stderr_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();

    CmdOutput {
        code: exit_code,
        stdout: String::from_utf8_lossy(&out_bytes).into_owned(),
        stderr: String::from_utf8_lossy(&err_bytes).into_owned(),
    }
}

pub fn has_bin(name: &str) -> bool {
    if let Some(paths) = env::var_os("PATH") {
        for dir in env::split_paths(&paths) {
            let cand = dir.join(name);
            if cand.is_file() {
                return true;
            }
        }
    }
    false
}

/// Cross-DE native file picker: prefers `kdialog`, automatically falls back to `zenity`.
pub fn pick_files(
    title: &str,
    start_dir: &str,
    filter_label: &str,
    patterns: &[&str],
    multiple: bool,
) -> Vec<String> {
    if has_bin("kdialog") {
        let mut args: Vec<String> = vec!["--title".into(), title.into(), "--getopenfilename".into()];
        if multiple {
            args.push("--multiple".into());
            args.push("--separate-output".into());
        }
        args.push(start_dir.into());
        if !patterns.is_empty() {
            args.push(format!("{} ({})", filter_label, patterns.join(" ")));
        }
        let refs: Vec<&str> = args.iter().map(|s| s.as_str()).collect();
        let res = run_cmd("kdialog", &refs, None, 300000);
        if res.code == 0 {
            return res
                .stdout
                .lines()
                .map(|l| l.trim().to_string())
                .filter(|l| !l.is_empty())
                .collect();
        }
        return Vec::new();
    }

    if has_bin("zenity") {
        let mut args: Vec<String> = vec![
            "--file-selection".into(),
            format!("--title={}", title),
            format!("--filename={}/", start_dir.trim_end_matches('/')),
        ];
        if multiple {
            args.push("--multiple".into());
            args.push("--separator=\n".into());
        }
        if !patterns.is_empty() {
            args.push(format!("--file-filter={} | {}", filter_label, patterns.join(" ")));
        }
        let refs: Vec<&str> = args.iter().map(|s| s.as_str()).collect();
        let res = run_cmd("zenity", &refs, None, 300000);
        if res.code == 0 {
            return res
                .stdout
                .lines()
                .map(|l| l.trim().to_string())
                .filter(|l| !l.is_empty())
                .collect();
        }
    }
    Vec::new()
}

/// Send a short status toast notification to the active Quickshell Metro overlay.
pub fn metro_toast(msg: &str) {
    spawn_detached("qs", &["ipc", "-c", "metro", "call", "metro", "showToast", msg]);
}

/// RFC 3986 percent-encoding (unreserved: A-Z a-z 0-9 - _ . ~).
pub fn url_encode(s: &str) -> String {
    const HEX: [char; 16] = [
        '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
    ];
    let mut out = String::with_capacity(s.len() * 2);
    for &b in s.as_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push('%');
            out.push(HEX[(b >> 4) as usize]);
            out.push(HEX[(b & 0x0f) as usize]);
        }
    }
    out
}

/// Read Wayland text clipboard via `wl-paste` (optionally truncating to `max_chars`).
pub fn read_wayland_clipboard(max_chars: usize) -> String {
    let res = run_cmd("wl-paste", &["--no-newline", "--type", "text/plain"], None, 1500);
    let mut s = if res.code == 0 {
        res.stdout
    } else {
        let res2 = run_cmd("wl-paste", &["--no-newline"], None, 1500);
        if res2.code == 0 {
            res2.stdout
        } else {
            return String::new();
        }
    };
    if max_chars > 0 && s.chars().count() > max_chars {
        s = s.chars().take(max_chars).collect();
    }
    s
}

/// Write UTF-8 text to Wayland clipboard via `wl-copy` with a 2s timeout.
pub fn write_wayland_clipboard(text: &str) -> Result<(), String> {
    let res = run_cmd("wl-copy", &[], Some(text.as_bytes()), 2000);
    if res.code == 0 {
        Ok(())
    } else {
        Err("wl-copy failed".into())
    }
}

/// Sanitize an untrusted upload filename into a safe single basename (UTF-8 char-boundary safe).
pub fn sanitize_filename(raw: &str) -> String {
    let normalized = raw.replace('\\', "/");
    let base = normalized.rsplit('/').next().unwrap_or("").trim();
    let mut clean: String = base
        .chars()
        .map(|c| {
            if c.is_control() || matches!(c, '/' | '\\' | '<' | '>' | ':' | '"' | '|' | '?' | '*' | '\0')
            {
                '_'
            } else {
                c
            }
        })
        .collect();
    clean = clean.trim_matches(|c| c == '.' || c == ' ').to_string();
    if clean.is_empty() {
        return format!("phone-upload-{}.bin", unix_millis());
    }
    if clean.chars().count() > 160 {
        clean = clean.chars().take(160).collect();
    }
    clean
}

/// Save uploaded bytes safely into `dir` with collision deduplication (`name (1).ext`).
pub fn save_uploaded_bytes(dir: &Path, raw_name: &str, data: &[u8]) -> Result<(String, String), String> {
    fs::create_dir_all(dir).map_err(|e| format!("mkdir failed: {}", e))?;
    let clean = sanitize_filename(raw_name);
    let mut candidate = dir.join(&clean);
    let mut final_name = clean.clone();

    if candidate.exists() {
        let (stem, ext) = match clean.rsplit_once('.') {
            Some((s, e)) if !s.is_empty() => (s.to_string(), format!(".{}", e)),
            _ => (clean.clone(), String::new()),
        };
        for idx in 1..1000 {
            let alt = format!("{} ({}){}", stem, idx, ext);
            let p = dir.join(&alt);
            if !p.exists() {
                final_name = alt;
                candidate = p;
                break;
            }
        }
    }

    fs::write(&candidate, data).map_err(|e| format!("write failed: {}", e))?;
    Ok((final_name, candidate.to_string_lossy().into_owned()))
}
