use crate::http_tls::{self, ConnStream};
use crate::json::{self, Json};
use crate::sys;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::os::unix::io::AsRawFd;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const PORT: u16 = 8765;
const LOOPBACK_PORT: u16 = 18765;
const AUTO_OFF_SECONDS: u64 = 1800;
const DEVICE: &str = "/dev/video0";

const CAM_HTML_TMPL: &str = include_str!("assets/cam.html");

struct FrameState {
    frame: Option<Arc<Vec<u8>>>,
    seq: u64,
    running: bool,
}

struct FrameHub {
    state: Mutex<FrameState>,
    cvar: Condvar,
    ff_pid: Mutex<Option<u32>>,
}

impl FrameHub {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            state: Mutex::new(FrameState {
                frame: None,
                seq: 0,
                running: true,
            }),
            cvar: Condvar::new(),
            ff_pid: Mutex::new(None),
        })
    }

    fn is_running(&self) -> bool {
        self.state.lock().unwrap().running
    }

    fn start(self: &Arc<Self>) {
        let hub = Arc::clone(self);
        thread::spawn(move || {
            let mut use_mjpeg = true;
            while hub.is_running() {
                let mut cmd = Command::new("ffmpeg");
                cmd.args(["-hide_banner", "-loglevel", "error", "-f", "v4l2"]);
                if use_mjpeg {
                    cmd.args(["-input_format", "mjpeg"]);
                }
                cmd.args([
                    "-video_size",
                    "1280x720",
                    "-framerate",
                    "15",
                    "-i",
                    DEVICE,
                    "-f",
                    "mjpeg",
                    "-q:v",
                    "6",
                    "pipe:1",
                ])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null());

                let mut child = match cmd.spawn() {
                    Ok(c) => c,
                    Err(_) => {
                        thread::sleep(Duration::from_millis(800));
                        continue;
                    }
                };
                *hub.ff_pid.lock().unwrap() = Some(child.id());

                let mut got_frame = false;
                if let Some(mut out) = child.stdout.take() {
                    let mut buf: Vec<u8> = Vec::with_capacity(131072);
                    let mut chunk = [0u8; 16384];
                    while hub.is_running() {
                        match out.read(&mut chunk) {
                            Ok(0) | Err(_) => break,
                            Ok(n) => {
                                buf.extend_from_slice(&chunk[..n]);
                                loop {
                                    let soi = buf.windows(2).position(|w| w == [0xFF, 0xD8]);
                                    let soi = match soi {
                                        Some(i) => i,
                                        None => {
                                            if buf.len() > 131072 {
                                                buf.clear();
                                            }
                                            break;
                                        }
                                    };
                                    if soi > 0 {
                                        buf.drain(..soi);
                                    }
                                    if buf.len() < 4 {
                                        break;
                                    }
                                    let eoi_rel = buf[2..].windows(2).position(|w| w == [0xFF, 0xD9]);
                                    let eoi = match eoi_rel {
                                        Some(r) => r + 2,
                                        None => break,
                                    };
                                    let jpg = Arc::new(buf[..eoi + 2].to_vec());
                                    buf.drain(..eoi + 2);
                                    got_frame = true;

                                    let mut st = hub.state.lock().unwrap();
                                    st.frame = Some(jpg);
                                    st.seq += 1;
                                    hub.cvar.notify_all();
                                }
                            }
                        }
                    }
                }

                sys::terminate_pid(child.id());
                let _ = child.kill();
                let _ = child.wait();
                *hub.ff_pid.lock().unwrap() = None;

                if !got_frame && use_mjpeg && hub.is_running() {
                    use_mjpeg = false;
                    continue;
                }
                if hub.is_running() {
                    thread::sleep(Duration::from_millis(500));
                }
            }
        });
    }

    fn stop(&self) {
        {
            let mut st = self.state.lock().unwrap();
            st.running = false;
            self.cvar.notify_all();
        }
        if let Some(pid) = self.ff_pid.lock().unwrap().take() {
            sys::terminate_pid(pid);
        }
    }
}

struct AudioOutInner {
    child: Option<Child>,
    stdin: Option<ChildStdin>,
    last_ts: Option<Instant>,
    running: bool,
}

impl AudioOutInner {
    fn close_proc(&mut self) {
        self.stdin.take();
        if let Some(mut c) = self.child.take() {
            sys::terminate_pid(c.id());
            let _ = c.kill();
            let _ = c.wait();
        }
    }
}

struct AudioOutHub {
    inner: Mutex<AudioOutInner>,
}

impl AudioOutHub {
    fn new() -> Arc<Self> {
        let hub = Arc::new(Self {
            inner: Mutex::new(AudioOutInner {
                child: None,
                stdin: None,
                last_ts: None,
                running: true,
            }),
        });
        let reaper = Arc::clone(&hub);
        thread::spawn(move || loop {
            thread::sleep(Duration::from_millis(500));
            let mut g = reaper.inner.lock().unwrap();
            if !g.running {
                break;
            }
            if g.child.is_some() {
                if let Some(ts) = g.last_ts {
                    if ts.elapsed() > Duration::from_millis(1800) {
                        g.close_proc();
                    }
                }
            }
        });
        hub
    }

    fn write_pcm(&self, raw: &[u8]) -> bool {
        let len = raw.len() & !1;
        if len == 0 {
            return false;
        }
        let pcm = &raw[..len];
        let mut g = self.inner.lock().unwrap();
        if !g.running {
            return false;
        }

        let needs_spawn = match g.child.as_mut() {
            Some(c) => matches!(c.try_wait(), Ok(Some(_)) | Err(_)),
            None => true,
        };

        if needs_spawn {
            g.close_proc();
            sys::spawn_detached("wpctl", &["set-mute", "@DEFAULT_AUDIO_SINK@", "0"]);
            match Command::new("pw-cat")
                .args([
                    "--playback",
                    "--raw",
                    "--rate",
                    "16000",
                    "--channels",
                    "1",
                    "--format",
                    "s16",
                    "--latency",
                    "100ms",
                    "-",
                ])
                .stdin(Stdio::piped())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
            {
                Ok(mut c) => {
                    let sin = c.stdin.take();
                    g.child = Some(c);
                    g.stdin = sin;
                }
                Err(e) => {
                    eprintln!("[cam-stream] pw-cat launch failed: {}", e);
                    return false;
                }
            }
        }

        if let Some(ref mut sin) = g.stdin {
            if sin.write_all(pcm).is_ok() && sin.flush().is_ok() {
                g.last_ts = Some(Instant::now());
                return true;
            }
        }
        g.close_proc();
        false
    }

    fn end_talk(&self) {
        self.inner.lock().unwrap().close_proc();
    }

    fn stop(&self) {
        let mut g = self.inner.lock().unwrap();
        g.running = false;
        g.close_proc();
    }
}

struct RoomMics {
    pids: Mutex<Vec<u32>>,
}

impl RoomMics {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            pids: Mutex::new(Vec::new()),
        })
    }

    fn add(&self, pid: u32) {
        self.pids.lock().unwrap().push(pid);
    }

    fn remove(&self, pid: u32) {
        self.pids.lock().unwrap().retain(|&p| p != pid);
    }

    fn stop_all(&self) {
        let pids: Vec<u32> = std::mem::take(&mut *self.pids.lock().unwrap());
        for pid in pids {
            sys::terminate_pid(pid);
        }
    }
}

fn spawn_detached_sync() {
    let ctl = http_tls::remote_ctl_path();
    let ctl_s = ctl.to_string_lossy();
    sys::spawn_detached(
        "systemd-run",
        &["--user", "--quiet", "--collect", "/bin/bash", &ctl_s, "sync"],
    );
}

fn spawn_detached_cam_stop() {
    let ctl = http_tls::remote_ctl_path();
    let ctl_s = ctl.to_string_lossy();
    sys::spawn_detached(
        "systemd-run",
        &[
            "--user",
            "--quiet",
            "--collect",
            "/bin/bash",
            &ctl_s,
            "cam",
            "stop",
        ],
    );
}

fn render_cam_html(start_instant: Instant, is_https: bool) -> String {
    let elapsed_s = start_instant.elapsed().as_secs();
    let rem_s = AUTO_OFF_SECONDS.saturating_sub(elapsed_s);
    let rem_min = ((rem_s / 60) + 1).max(1);
    http_tls::load_web_template("cam.html", CAM_HTML_TMPL)
        .replace("{{ACCENT}}", &http_tls::read_accent_color())
        .replace("{{HOST_NAME}}", &http_tls::machine_hostname())
        .replace("{{TLS_CLS}}", if is_https { "tls" } else { "" })
        .replace("{{TLS_BADGE}}", if is_https { "HTTPS" } else { "HTTP" })
        .replace("{{REM_MIN}}", &rem_min.to_string())
}

fn trigger_shutdown(
    hub: &Arc<FrameHub>,
    audio_out: &Arc<AudioOutHub>,
    room_mics: &Arc<RoomMics>,
    shutdown_flag: &Arc<AtomicBool>,
) {
    if shutdown_flag.swap(true, Ordering::SeqCst) {
        return;
    }
    hub.stop();
    audio_out.stop();
    room_mics.stop_all();
    thread::spawn(|| {
        thread::sleep(Duration::from_millis(600));
        spawn_detached_sync();
        std::process::exit(0);
    });
}

#[allow(clippy::too_many_arguments)]
fn handle_client(
    mut stream: ConnStream,
    hub: Arc<FrameHub>,
    audio_out: Arc<AudioOutHub>,
    room_mics: Arc<RoomMics>,
    expected_token: Arc<String>,
    start_instant: Instant,
    is_https: bool,
    shutdown_flag: Arc<AtomicBool>,
) {
    let mut read_buf = Vec::new();
    loop {
        if shutdown_flag.load(Ordering::SeqCst) {
            break;
        }
        let req = match http_tls::read_http_request(&mut stream, &mut read_buf, 131072) {
            Ok(http_tls::HttpReadResult::Request(r)) => r,
            Ok(http_tls::HttpReadResult::PayloadTooLarge) => {
                let _ = http_tls::write_413(&mut stream);
                break;
            }
            _ => break,
        };

        if !req.check_basic_auth(&expected_token) {
            let _ = http_tls::write_401(&mut stream, "Metro Camera");
            break;
        }

        let close = req.wants_close();
        match (req.method.as_str(), req.path.as_str()) {
            ("GET", "/") => {
                let html = render_cam_html(start_instant, is_https);
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("text/html; charset=utf-8"),
                    &[("Cache-Control", "no-store")],
                    html.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("GET", "/stream") => {
                stream.set_nodelay(true);
                let hdr = "HTTP/1.1 200 OK\r\n\
                           Cache-Control: no-store, no-cache, must-revalidate, max-age=0\r\n\
                           Pragma: no-cache\r\n\
                           Content-Type: multipart/x-mixed-replace; boundary=frame\r\n\
                           Connection: close\r\n\r\n";
                if stream.write_all(hdr.as_bytes()).is_err() {
                    break;
                }
                let mut last_seq = 0u64;
                while hub.is_running() {
                    let next_frame = {
                        let mut st = hub.state.lock().unwrap();
                        loop {
                            if !st.running {
                                break None;
                            }
                            if st.seq != last_seq {
                                if let Some(ref f) = st.frame {
                                    last_seq = st.seq;
                                    break Some(Arc::clone(f));
                                }
                            }
                            let (g, _) = hub
                                .cvar
                                .wait_timeout(st, Duration::from_secs(2))
                                .unwrap();
                            st = g;
                        }
                    };
                    let jpg = match next_frame {
                        Some(f) => f,
                        None => break,
                    };
                    let part_hdr = format!(
                        "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: {}\r\n\r\n",
                        jpg.len()
                    );
                    if stream.write_all(part_hdr.as_bytes()).is_err()
                        || stream.write_all(&jpg).is_err()
                        || stream.write_all(b"\r\n").is_err()
                        || stream.flush().is_err()
                    {
                        break;
                    }
                }
                break;
            }
            ("GET", "/audio") => {
                stream.set_nodelay(true);
                let mut mic_proc = match Command::new("ffmpeg")
                    .args([
                        "-hide_banner",
                        "-loglevel",
                        "error",
                        "-f",
                        "pulse",
                        "-i",
                        "default",
                        "-ac",
                        "1",
                        "-ar",
                        "24000",
                        "-c:a",
                        "libmp3lame",
                        "-b:a",
                        "48k",
                        "-flush_packets",
                        "1",
                        "-f",
                        "mp3",
                        "pipe:1",
                    ])
                    .stdin(Stdio::null())
                    .stdout(Stdio::piped())
                    .stderr(Stdio::null())
                    .spawn()
                {
                    Ok(c) => c,
                    Err(_) => {
                        let _ = http_tls::write_response(
                            &mut stream,
                            503,
                            "Service Unavailable",
                            None,
                            &[],
                            b"",
                            true,
                        );
                        break;
                    }
                };
                let pid = mic_proc.id();
                room_mics.add(pid);

                let hdr = "HTTP/1.1 200 OK\r\n\
                           Content-Type: audio/mpeg\r\n\
                           Cache-Control: no-store, no-cache, must-revalidate, max-age=0\r\n\
                           Connection: close\r\n\r\n";
                if stream.write_all(hdr.as_bytes()).is_ok() {
                    if let Some(mut out) = mic_proc.stdout.take() {
                        let mut buf = [0u8; 2048];
                        while hub.is_running() {
                            match out.read(&mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(n) => {
                                    if stream.write_all(&buf[..n]).is_err() || stream.flush().is_err() {
                                        break;
                                    }
                                }
                            }
                        }
                    }
                }

                room_mics.remove(pid);
                sys::terminate_pid(pid);
                let _ = mic_proc.kill();
                let _ = mic_proc.wait();
                break;
            }
            ("POST", "/talk-chunk") => {
                let ok = audio_out.write_pcm(&req.body);
                let (status, reason) = if ok {
                    (204, "No Content")
                } else {
                    (500, "Internal Server Error")
                };
                if http_tls::write_response(&mut stream, status, reason, None, &[], b"", close)
                    .is_err()
                {
                    break;
                }
            }
            ("POST", "/talk-end") => {
                audio_out.end_talk();
                if http_tls::write_response(&mut stream, 204, "No Content", None, &[], b"", close)
                    .is_err()
                {
                    break;
                }
            }
            ("POST", "/stop") => {
                let body = b"<!doctype html><html><body style='background:#000;color:#fff;font-family:sans-serif;padding:24px'><h2>Camera stopped</h2></body></html>";
                let _ = http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("text/html; charset=utf-8"),
                    &[],
                    body,
                    true,
                );
                spawn_detached_cam_stop();
                trigger_shutdown(&hub, &audio_out, &room_mics, &shutdown_flag);
                break;
            }
            _ => {
                if http_tls::write_response(
                    &mut stream,
                    404,
                    "Not Found",
                    None,
                    &[],
                    b"",
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
        }

        if close {
            break;
        }
    }
}

pub fn run(args: &[String]) {
    if args.iter().any(|a| a == "--ensure-auth") {
        let (u, p) = http_tls::ensure_auth();
        json::emit(&Json::obj(vec![
            ("username", Json::Str(u)),
            ("password", Json::Str(p)),
        ]));
        return;
    }

    sys::install_stop_handlers();

    let ts_ip = match http_tls::get_tailscale_ip() {
        Some(ip) => ip,
        None => {
            eprintln!("Tailscale IPv4 not available (refusing to bind non-Tailscale interface).");
            std::process::exit(2);
        }
    };

    let (username, password) = http_tls::ensure_auth();
    let expected_token = Arc::new(http_tls::base64_encode(
        format!("{}:{}", username, password).as_bytes(),
    ));
    let tls_ctx = http_tls::load_tailscale_tls_context("cam-stream");
    let is_https = tls_ctx.is_some();

    let bind_addr = format!("{}:{}", ts_ip, PORT);
    let listener = match TcpListener::bind(&bind_addr) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("[cam-stream] bind {} failed: {}", bind_addr, e);
            std::process::exit(1);
        }
    };
    let _ = listener.set_nonblocking(true);

    let hub = FrameHub::new();
    hub.start();
    let audio_out = AudioOutHub::new();
    let room_mics = RoomMics::new();
    let start_instant = Instant::now();
    let shutdown_flag = Arc::new(AtomicBool::new(false));

    // Auto-off timer (30 minutes)
    let hub_auto = Arc::clone(&hub);
    let audio_auto = Arc::clone(&audio_out);
    let mics_auto = Arc::clone(&room_mics);
    let flag_auto = Arc::clone(&shutdown_flag);
    thread::spawn(move || {
        let mut elapsed = 0u64;
        while elapsed < AUTO_OFF_SECONDS
            && !flag_auto.load(Ordering::SeqCst)
            && !sys::STOP_REQUESTED.load(Ordering::SeqCst)
        {
            thread::sleep(Duration::from_secs(1));
            elapsed += 1;
        }
        if !flag_auto.load(Ordering::SeqCst) {
            trigger_shutdown(&hub_auto, &audio_auto, &mics_auto, &flag_auto);
        }
    });

    // Loopback-only listener for single-origin PWA proxy from metro-core companion (:8764)
    if let Ok(lb_listener) = TcpListener::bind(format!("127.0.0.1:{}", LOOPBACK_PORT)) {
        let _ = lb_listener.set_nonblocking(true);
        let hub_lb = Arc::clone(&hub);
        let audio_lb = Arc::clone(&audio_out);
        let mics_lb = Arc::clone(&room_mics);
        let tok_lb = Arc::clone(&expected_token);
        let flag_lb = Arc::clone(&shutdown_flag);
        thread::spawn(move || {
            let lb_fd = lb_listener.as_raw_fd();
            while !flag_lb.load(Ordering::SeqCst) && !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
                if sys::poll_readable(lb_fd, 250) <= 0 {
                    continue;
                }
                match lb_listener.accept() {
                    Ok((tcp, _)) => {
                        let _ = tcp.set_nonblocking(false);
                        let hub_c = Arc::clone(&hub_lb);
                        let audio_c = Arc::clone(&audio_lb);
                        let mics_c = Arc::clone(&mics_lb);
                        let tok_c = Arc::clone(&tok_lb);
                        let flag_c = Arc::clone(&flag_lb);
                        thread::spawn(move || {
                            handle_client(
                                ConnStream::Plain(tcp),
                                hub_c,
                                audio_c,
                                mics_c,
                                tok_c,
                                start_instant,
                                is_https,
                                flag_c,
                            );
                        });
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
                    Err(_) => thread::sleep(Duration::from_millis(50)),
                }
            }
        });
    }

    let listener_fd = listener.as_raw_fd();
    while !shutdown_flag.load(Ordering::SeqCst) && !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        let pr = sys::poll_readable(listener_fd, 250);
        if pr <= 0 {
            continue;
        }
        match listener.accept() {
            Ok((tcp, _)) => {
                let _ = tcp.set_nonblocking(false);
                let tls_c = tls_ctx.clone();
                let hub_c = Arc::clone(&hub);
                let audio_c = Arc::clone(&audio_out);
                let mics_c = Arc::clone(&room_mics);
                let tok_c = Arc::clone(&expected_token);
                let flag_c = Arc::clone(&shutdown_flag);
                thread::spawn(move || {
                    let conn = match tls_c {
                        Some(ctx) => match ctx.accept(tcp) {
                            Ok(ts) => ConnStream::Tls(ts),
                            Err(_) => return,
                        },
                        None => ConnStream::Plain(tcp),
                    };
                    handle_client(
                        conn,
                        hub_c,
                        audio_c,
                        mics_c,
                        tok_c,
                        start_instant,
                        is_https,
                        flag_c,
                    );
                });
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(_) => thread::sleep(Duration::from_millis(50)),
        }
    }

    hub.stop();
    audio_out.stop();
    room_mics.stop_all();
    spawn_detached_sync();
}
