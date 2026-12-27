use crate::http_tls;
use crate::json::{self, Json};
use crate::sys;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{self, BufRead, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

#[derive(Clone)]
struct SharedItem {
    id: String,
    name: String,
    path: PathBuf,
    size: u64,
}

#[derive(Clone)]
struct IfaceInfo {
    iface: String,
    label: String,
    ip: String,
}

struct ShareState {
    files: Vec<SharedItem>,
    interfaces: Vec<IfaceInfo>,
    current_ip: String,
    port: u16,
    token: String,
    upload_dir: PathBuf,
}

fn rand_bytes(n: usize) -> Vec<u8> {
    let mut buf = vec![0u8; n];
    if let Ok(mut f) = File::open("/dev/urandom") {
        let _ = f.read_exact(&mut buf);
    } else {
        let ms = sys::unix_millis();
        for (i, b) in buf.iter_mut().enumerate() {
            *b = ((ms >> ((i % 8) * 8)) & 0xFF) as u8;
        }
    }
    buf
}

fn rand_hex(nbytes: usize) -> String {
    let b = rand_bytes(nbytes);
    let mut out = String::with_capacity(nbytes * 2);
    for x in b {
        use std::fmt::Write;
        let _ = write!(&mut out, "{:02x}", x);
    }
    out
}

fn detect_interfaces() -> Vec<IfaceInfo> {
    let mut out: Vec<(u8, IfaceInfo)> = Vec::new();
    let res = sys::run_cmd("ip", &["-4", "-o", "addr", "show", "up"], None, 3000);
    if res.code == 0 {
        for line in res.stdout.lines() {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() < 4 {
                continue;
            }
            let iface = parts[1];
            let ip = parts[3].split('/').next().unwrap_or("");
            if iface == "lo" || ip.starts_with("127.") || iface.starts_with("tailscale") {
                continue;
            }
            let (prio, label) = if iface == "ap0" {
                (0, "Hotspot")
            } else if iface.starts_with("wl") {
                (1, "Wi-Fi")
            } else if iface.starts_with("en") || iface.starts_with("eth") {
                (2, "Ethernet")
            } else {
                (3, iface)
            };
            out.push((
                prio,
                IfaceInfo {
                    iface: iface.to_string(),
                    label: label.to_string(),
                    ip: ip.to_string(),
                },
            ));
        }
    }
    out.sort_by_key(|x| x.0);
    out.into_iter().map(|x| x.1).collect()
}

fn make_qr_data_uri(url: &str) -> String {
    if url.is_empty() {
        return String::new();
    }
    let res = sys::run_cmd_bytes(
        "qrencode",
        &["-t", "PNG", "-s", "8", "-m", "4", "-l", "M", "-o", "-"],
        Some(url.as_bytes()),
        4000,
    );
    if res.code == 0 && !res.stdout.is_empty() {
        format!("data:image/png;base64,{}", http_tls::base64_encode(&res.stdout))
    } else {
        String::new()
    }
}

fn sanitize_filename(raw: &str) -> String {
    let normalized = raw.replace('\\', "/");
    let base = normalized.rsplit('/').next().unwrap_or("").trim();
    let mut clean: String = base
        .chars()
        .map(|c| {
            if c.is_control() || matches!(c, '/' | '\\' | '<' | '>' | ':' | '"' | '|' | '?' | '*') {
                '_'
            } else {
                c
            }
        })
        .collect();
    clean = clean.trim_matches(|c| c == '.' || c == ' ').to_string();
    if clean.is_empty() {
        "phone_upload".to_string()
    } else {
        clean.chars().take(180).collect()
    }
}

fn unique_dest_path(upload_dir: &Path, filename: &str) -> PathBuf {
    let _ = fs::create_dir_all(upload_dir);
    let clean = sanitize_filename(filename);
    let mut candidate = upload_dir.join(&clean);
    if !candidate.exists() {
        return candidate;
    }
    let (stem, ext) = match clean.rfind('.') {
        Some(i) if i > 0 => (&clean[..i], &clean[i..]),
        _ => (clean.as_str(), ""),
    };
    let mut n = 1u32;
    while candidate.exists() {
        candidate = upload_dir.join(format!("{}_{}{}", stem, n, ext));
        n += 1;
    }
    candidate
}

fn fmt_size(b: u64) -> String {
    let n = b as f64;
    if n < 1024.0 {
        format!("{} B", b)
    } else if n < 1024.0 * 1024.0 {
        format!("{:.1} KB", n / 1024.0)
    } else if n < 1024.0 * 1024.0 * 1024.0 {
        format!("{:.1} MB", n / (1024.0 * 1024.0))
    } else {
        format!("{:.2} GB", n / (1024.0 * 1024.0 * 1024.0))
    }
}

fn html_escape(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#x27;")
}

fn url_encode_path(s: &str) -> String {
    let mut out = String::new();
    for &b in s.as_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            use std::fmt::Write;
            let _ = write!(&mut out, "%{:02X}", b);
        }
    }
    out
}

fn emit_files(state: &Mutex<ShareState>) {
    let lst: Vec<Json> = {
        let g = state.lock().unwrap();
        g.files
            .iter()
            .map(|f| {
                Json::obj(vec![
                    ("id", Json::Str(f.id.clone())),
                    ("name", Json::Str(f.name.clone())),
                    ("size", Json::Int(f.size as i64)),
                ])
            })
            .collect()
    };
    json::emit(&Json::obj(vec![
        ("event", Json::Str("files".into())),
        ("files", Json::Array(lst)),
    ]));
}

fn emit_ready(state: &Mutex<ShareState>, ip: String) {
    let (port, token, ifaces, upload_dir) = {
        let mut g = state.lock().unwrap();
        g.current_ip = ip.clone();
        (
            g.port,
            g.token.clone(),
            g.interfaces.clone(),
            g.upload_dir.to_string_lossy().into_owned(),
        )
    };
    let url = if !ip.is_empty() {
        format!("http://{}:{}/{}/", ip, port, token)
    } else {
        String::new()
    };
    let qr = make_qr_data_uri(&url);
    let iface_json: Vec<Json> = ifaces
        .into_iter()
        .map(|i| {
            Json::obj(vec![
                ("iface", Json::Str(i.iface)),
                ("label", Json::Str(i.label)),
                ("ip", Json::Str(i.ip)),
            ])
        })
        .collect();
    json::emit(&Json::obj(vec![
        ("event", Json::Str("ready".into())),
        ("ip", Json::Str(ip)),
        ("port", Json::Int(port as i64)),
        ("url", Json::Str(url)),
        ("qrData", Json::Str(qr)),
        ("interfaces", Json::Array(iface_json)),
        ("uploadDir", Json::Str(upload_dir)),
    ]));
}

fn add_shared_path(state: &Mutex<ShareState>, raw_path: &str) {
    let mut p = raw_path.trim().to_string();
    if let Some(rest) = p.strip_prefix("file://") {
        p = http_tls::url_decode(rest);
    }
    let path = Path::new(&p);
    if p.is_empty() || !path.is_file() {
        return;
    }
    let rp = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let sz = match fs::metadata(&rp) {
        Ok(m) => m.len(),
        Err(_) => return,
    };
    let name = rp
        .file_name()
        .and_then(|x| x.to_str())
        .unwrap_or("file")
        .to_string();
    {
        let mut g = state.lock().unwrap();
        if g.files.iter().any(|f| f.path == rp) {
            return;
        }
        g.files.push(SharedItem {
            id: rand_hex(6),
            name,
            path: rp,
            size: sz,
        });
    }
    emit_files(state);
}

fn render_mobile_html(state: &Mutex<ShareState>) -> String {
    let (token, files) = {
        let g = state.lock().unwrap();
        (g.token.clone(), g.files.clone())
    };
    let mut rows = String::new();
    if files.is_empty() {
        rows.push_str("<div class=\"empty\">No files added on laptop yet.<br>Add files on laptop or upload from phone below.</div>");
    } else {
        for f in &files {
            rows.push_str(&format!(
                "<a class=\"row\" href=\"/{}/dl/{}\" download>\
                 <div class=\"meta\"><div class=\"name\">{}</div><div class=\"sub\">{}</div></div>\
                 <div class=\"btn\">GET</div></a>\n",
                token,
                f.id,
                html_escape(&f.name),
                html_escape(&fmt_size(f.size))
            ));
        }
    }
    format!(
        r#"<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Metro File Drop</title>
<style>
*{{box-sizing:border-box;border-radius:0!important}}
body{{margin:0;background:#000;color:#fff;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;padding:22px 18px;max-width:520px;margin-inline:auto}}
h1{{margin:0 0 4px;font-weight:300;font-size:32px;letter-spacing:-.5px}}
.subhead{{color:#999;font-size:13px;margin:0 0 22px}}
.sec{{font-size:11px;letter-spacing:1.2px;color:#888;font-weight:600;margin:22px 0 10px}}
.row{{display:flex;align-items:center;gap:12px;background:#141414;padding:14px;margin-bottom:8px;text-decoration:none;color:#fff}}
.row:active{{background:#00aba9}}
.meta{{flex:1;min-width:0}}
.name{{font-size:15px;font-weight:500;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}}
.sub{{font-size:12px;color:#999;margin-top:2px}}
.btn{{background:#00aba9;color:#fff;font-size:11px;font-weight:700;letter-spacing:.8px;padding:8px 14px}}
.empty{{background:#111;color:#888;padding:18px;font-size:13px;line-height:1.5}}
.upbox{{background:#141414;padding:16px}}
input[type=file]{{display:none}}
.pick{{display:block;width:100%;background:#00aba9;color:#fff;border:0;padding:14px;font-size:14px;font-weight:600;text-align:center;cursor:pointer}}
.status{{margin-top:12px;font-size:13px;color:#00aba9;min-height:18px}}
.barwrap{{height:4px;background:#262626;margin-top:10px;display:none}}
.bar{{height:4px;background:#00aba9;width:0%}}
</style>
</head>
<body>
<h1>file drop</h1>
<div class="subhead">Direct LAN transfer with laptop</div>
<div class="sec">FROM LAPTOP</div>
<div id="flist">{rows}</div>
<div class="sec">SEND TO LAPTOP</div>
<div class="upbox">
  <label class="pick" for="finput">CHOOSE FILES FROM PHONE</label>
  <input id="finput" type="file" multiple>
  <div class="barwrap" id="bw"><div class="bar" id="bar"></div></div>
  <div class="status" id="st">Saved directly to ~/Downloads/PhoneDrop</div>
</div>
<script>
const finput = document.getElementById('finput');
const st = document.getElementById('st');
const bw = document.getElementById('bw');
const bar = document.getElementById('bar');
finput.addEventListener('change', async () => {{
  const files = Array.from(finput.files || []);
  if (!files.length) return;
  bw.style.display = 'block';
  let ok = 0;
  for (let i = 0; i < files.length; i++) {{
    const f = files[i];
    st.textContent = `Uploading ${{i+1}}/${{files.length}}: ${{f.name}}...`;
    bar.style.width = '0%';
    await new Promise((resolve) => {{
      const xhr = new XMLHttpRequest();
      xhr.open('POST', '/{token}/upload?name=' + encodeURIComponent(f.name));
      xhr.upload.onprogress = (e) => {{
        if (e.lengthComputable) bar.style.width = Math.round(e.loaded * 100 / e.total) + '%';
      }};
      xhr.onload = () => {{ if (xhr.status === 200) ok++; resolve(); }};
      xhr.onerror = () => resolve();
      xhr.send(f);
    }});
  }}
  bar.style.width = '100%';
  st.textContent = `Sent ${{ok}}/${{files.length}} file(s) to laptop!`;
  finput.value = '';
}});
</script>
</body>
</html>"#
    )
}

fn write_simple(stream: &mut TcpStream, status: u16, reason: &str, ct: &str, body: &[u8]) {
    let hdr = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nCache-Control: no-store\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        status,
        reason,
        ct,
        body.len()
    );
    let _ = stream.write_all(hdr.as_bytes());
    if !body.is_empty() {
        let _ = stream.write_all(body);
    }
    let _ = stream.flush();
}

fn handle_client(mut stream: TcpStream, state: Arc<Mutex<ShareState>>) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(30)));
    let mut read_buf = Vec::new();
    let header_end = loop {
        if let Some(pos) = read_buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break pos;
        }
        if read_buf.len() > 32768 {
            return;
        }
        let mut tmp = [0u8; 4096];
        match stream.read(&mut tmp) {
            Ok(0) | Err(_) => return,
            Ok(n) => read_buf.extend_from_slice(&tmp[..n]),
        }
    };

    let header_str = String::from_utf8_lossy(&read_buf[..header_end]).into_owned();
    read_buf.drain(..header_end + 4);

    let mut lines = header_str.split("\r\n");
    let req_line = match lines.next() {
        Some(l) => l,
        None => return,
    };
    let mut parts = req_line.split_whitespace();
    let method = parts.next().unwrap_or("GET").to_uppercase();
    let target = parts.next().unwrap_or("/");
    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p, q),
        None => (target, ""),
    };

    let mut headers: HashMap<String, String> = HashMap::new();
    for ln in lines {
        if let Some((k, v)) = ln.split_once(':') {
            headers.insert(k.trim().to_lowercase(), v.trim().to_string());
        }
    }

    let token = state.lock().unwrap().token.clone();
    let prefix = format!("/{}", token);
    if !(path == prefix || path.starts_with(&format!("{}/", prefix))) {
        write_simple(&mut stream, 403, "Forbidden", "text/plain", b"Forbidden");
        return;
    }
    let sub = &path[prefix.len()..];

    if method == "GET" {
        if sub.is_empty() || sub == "/" {
            let html = render_mobile_html(&state);
            write_simple(
                &mut stream,
                200,
                "OK",
                "text/html; charset=utf-8",
                html.as_bytes(),
            );
            return;
        }
        if let Some(fid) = sub.strip_prefix("/dl/") {
            let fid = fid.trim_matches('/');
            let item = state
                .lock()
                .unwrap()
                .files
                .iter()
                .find(|f| f.id == fid)
                .cloned();
            let item = match item {
                Some(it) if it.path.is_file() => it,
                _ => {
                    write_simple(&mut stream, 404, "Not Found", "text/plain", b"Not found");
                    return;
                }
            };
            let sz = match fs::metadata(&item.path) {
                Ok(m) => m.len(),
                Err(_) => {
                    write_simple(&mut stream, 404, "Not Found", "text/plain", b"Not found");
                    return;
                }
            };
            let quoted = url_encode_path(&item.name);
            let hdr = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''{}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                quoted, sz
            );
            if stream.write_all(hdr.as_bytes()).is_err() {
                return;
            }
            if let Ok(mut f) = File::open(&item.path) {
                let mut buf = [0u8; 65536];
                loop {
                    match f.read(&mut buf) {
                        Ok(0) => break,
                        Ok(n) => {
                            if stream.write_all(&buf[..n]).is_err() {
                                return;
                            }
                        }
                        Err(_) => return,
                    }
                }
                let _ = stream.flush();
                json::emit(&Json::obj(vec![
                    ("event", Json::Str("downloaded".into())),
                    ("name", Json::Str(item.name)),
                ]));
            }
            return;
        }
        write_simple(&mut stream, 404, "Not Found", "text/plain", b"Not found");
        return;
    }

    if method == "POST" && sub == "/upload" {
        let mut raw_name = "upload.bin".to_string();
        for pair in query.split('&') {
            if let Some((k, v)) = pair.split_once('=') {
                if http_tls::url_decode(k) == "name" {
                    raw_name = http_tls::url_decode(v);
                    break;
                }
            }
        }
        let length = headers
            .get("content-length")
            .and_then(|v| v.parse::<u64>().ok())
            .unwrap_or(0);
        if length == 0 || length > 4u64 * 1024 * 1024 * 1024 {
            write_simple(&mut stream, 400, "Bad Request", "text/plain", b"Bad request");
            return;
        }

        let upload_dir = state.lock().unwrap().upload_dir.clone();
        let dest = unique_dest_path(&upload_dir, &raw_name);
        let tmp = PathBuf::from(format!("{}.part", dest.to_string_lossy()));

        let _ = stream.set_read_timeout(Some(Duration::from_secs(120)));
        let mut written: u64 = 0;
        let write_ok = (|| -> io::Result<()> {
            let mut out = File::create(&tmp)?;
            let take_now = (read_buf.len() as u64).min(length) as usize;
            if take_now > 0 {
                out.write_all(&read_buf[..take_now])?;
                written += take_now as u64;
            }
            let mut buf = [0u8; 65536];
            while written < length {
                let need = ((length - written) as usize).min(buf.len());
                let n = stream.read(&mut buf[..need])?;
                if n == 0 {
                    break;
                }
                out.write_all(&buf[..n])?;
                written += n as u64;
            }
            out.flush()?;
            Ok(())
        })();

        if write_ok.is_ok() && written == length
            && fs::rename(&tmp, &dest).is_ok() {
                let name = dest
                    .file_name()
                    .and_then(|x| x.to_str())
                    .unwrap_or("upload")
                    .to_string();
                json::emit(&Json::obj(vec![
                    ("event", Json::Str("uploaded".into())),
                    ("name", Json::Str(name)),
                    ("size", Json::Int(written as i64)),
                    ("path", Json::Str(dest.to_string_lossy().into_owned())),
                ]));
                write_simple(&mut stream, 200, "OK", "application/json", b"{\"ok\":true}");
                return;
            }
        let _ = fs::remove_file(&tmp);
        write_simple(&mut stream, 500, "Error", "text/plain", b"Error");
        return;
    }

    write_simple(&mut stream, 403, "Forbidden", "text/plain", b"Forbidden");
}

pub fn run() {
    sys::install_stop_handlers();
    let ifaces = detect_interfaces();

    let mut listener_opt = None;
    let mut bound_port = 0u16;
    for port in 1755u16..=1764u16 {
        if let Ok(l) = TcpListener::bind(("0.0.0.0", port)) {
            let _ = l.set_nonblocking(true);
            listener_opt = Some(l);
            bound_port = port;
            break;
        }
    }
    let listener = match listener_opt {
        Some(l) => l,
        None => {
            json::emit(&Json::obj(vec![
                ("event", Json::Str("error".into())),
                ("message", Json::Str("No free port in 1755-1764".into())),
            ]));
            std::process::exit(1);
        }
    };

    let first_ip = ifaces.first().map(|i| i.ip.clone()).unwrap_or_default();
    let state = Arc::new(Mutex::new(ShareState {
        files: Vec::new(),
        interfaces: ifaces,
        current_ip: first_ip.clone(),
        port: bound_port,
        token: http_tls::base64_url_encode_nopad(&rand_bytes(12)),
        upload_dir: sys::home_dir().join("Downloads/PhoneDrop"),
    }));
    let shutdown = Arc::new(AtomicBool::new(false));

    emit_ready(&state, first_ip);

    // Stdin command loop
    let state_in = Arc::clone(&state);
    let shut_in = Arc::clone(&shutdown);
    thread::spawn(move || {
        let stdin = io::stdin();
        for line in stdin.lock().lines().map_while(Result::ok) {
            let cmd = line.trim();
            if cmd.is_empty() {
                continue;
            }
            if cmd == "quit" {
                break;
            } else if cmd == "pick" {
                let st_pick = Arc::clone(&state_in);
                thread::spawn(move || {
                    let home = sys::home_dir().to_string_lossy().into_owned();
                    let r = sys::run_cmd(
                        "kdialog",
                        &[
                            "--title",
                            "Select files to share with phone",
                            "--getopenfilename",
                            "--multiple",
                            "--separate-output",
                            &home,
                        ],
                        None,
                        300000,
                    );
                    if r.code == 0 {
                        for ln in r.stdout.lines() {
                            if !ln.trim().is_empty() {
                                add_shared_path(&st_pick, ln);
                            }
                        }
                    }
                });
            } else if let Some(rest) = cmd.strip_prefix("add ") {
                add_shared_path(&state_in, rest);
            } else if let Some(rest) = cmd.strip_prefix("remove ") {
                let fid = rest.trim();
                {
                    let mut g = state_in.lock().unwrap();
                    g.files.retain(|f| f.id != fid);
                }
                emit_files(&state_in);
            } else if let Some(rest) = cmd.strip_prefix("switch_ip ") {
                emit_ready(&state_in, rest.trim().to_string());
            } else if cmd == "refresh_ifaces" {
                let new_if = detect_interfaces();
                let next_ip = {
                    let mut g = state_in.lock().unwrap();
                    let cur = g.current_ip.clone();
                    g.interfaces = new_if.clone();
                    if new_if.iter().any(|i| i.ip == cur) {
                        cur
                    } else {
                        new_if.first().map(|i| i.ip.clone()).unwrap_or_default()
                    }
                };
                emit_ready(&state_in, next_ip);
            }
        }
        shut_in.store(true, Ordering::SeqCst);
    });

    let fd = listener.as_raw_fd();
    while !shutdown.load(Ordering::SeqCst) && !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        if sys::poll_readable(fd, 250) <= 0 {
            continue;
        }
        match listener.accept() {
            Ok((tcp, _)) => {
                let _ = tcp.set_nonblocking(false);
                let st_c = Arc::clone(&state);
                thread::spawn(move || handle_client(tcp, st_c));
            }
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => continue,
            Err(_) => thread::sleep(Duration::from_millis(50)),
        }
    }
}
