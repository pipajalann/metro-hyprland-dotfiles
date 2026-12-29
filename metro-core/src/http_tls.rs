use crate::json::{self, Json};
use crate::sys;
use std::collections::HashMap;
use std::ffi::{c_char, c_int, c_void, CString};
use std::fs::{self, OpenOptions};
use std::io::{self, Read, Write};
use std::net::TcpStream;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

const SSL_FILETYPE_PEM: c_int = 1;
const RTLD_LAZY: c_int = 0x00001;
const RTLD_LOCAL: c_int = 0x00000;

unsafe extern "C" {
    fn dlopen(filename: *const c_char, flags: c_int) -> *mut c_void;
    fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
}

type FnTlsServerMethod = unsafe extern "C" fn() -> *const c_void;
type FnSslCtxNew = unsafe extern "C" fn(*const c_void) -> *mut c_void;
type FnSslCtxFree = unsafe extern "C" fn(*mut c_void);
type FnSslCtxUseCertChain = unsafe extern "C" fn(*mut c_void, *const c_char) -> c_int;
type FnSslCtxUsePrivKey = unsafe extern "C" fn(*mut c_void, *const c_char, c_int) -> c_int;
type FnSslCtxCheckPrivKey = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnSslNew = unsafe extern "C" fn(*mut c_void) -> *mut c_void;
type FnSslFree = unsafe extern "C" fn(*mut c_void);
type FnSslSetFd = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
type FnSslAccept = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnSslRead = unsafe extern "C" fn(*mut c_void, *mut c_void, c_int) -> c_int;
type FnSslWrite = unsafe extern "C" fn(*mut c_void, *const c_void, c_int) -> c_int;
type FnSslShutdown = unsafe extern "C" fn(*mut c_void) -> c_int;

struct SslApi {
    _handle: *mut c_void,
    tls_server_method: FnTlsServerMethod,
    ssl_ctx_new: FnSslCtxNew,
    ssl_ctx_free: FnSslCtxFree,
    ssl_ctx_use_certificate_chain_file: FnSslCtxUseCertChain,
    ssl_ctx_use_private_key_file: FnSslCtxUsePrivKey,
    ssl_ctx_check_private_key: FnSslCtxCheckPrivKey,
    ssl_new: FnSslNew,
    ssl_free: FnSslFree,
    ssl_set_fd: FnSslSetFd,
    ssl_accept: FnSslAccept,
    ssl_read: FnSslRead,
    ssl_write: FnSslWrite,
    ssl_shutdown: FnSslShutdown,
}

unsafe impl Send for SslApi {}
unsafe impl Sync for SslApi {}

static SSL_API: OnceLock<Result<Arc<SslApi>, String>> = OnceLock::new();

unsafe fn load_sym<T: Copy>(handle: *mut c_void, name: &[u8]) -> Result<T, String> {
    let ptr = dlsym(handle, name.as_ptr() as *const c_char);
    if ptr.is_null() {
        let s = String::from_utf8_lossy(name);
        return Err(format!("missing OpenSSL symbol: {}", s.trim_end_matches('\0')));
    }
    Ok(std::mem::transmute_copy(&ptr))
}

fn load_ssl_api() -> Result<Arc<SslApi>, String> {
    SSL_API
        .get_or_init(|| unsafe {
            let candidates = [
                b"libssl.so\0".as_slice(),
                b"libssl.so.4\0".as_slice(),
                b"libssl.so.3\0".as_slice(),
                b"libssl.so.1.1\0".as_slice(),
            ];
            let mut handle: *mut c_void = std::ptr::null_mut();
            for lib in candidates {
                handle = dlopen(lib.as_ptr() as *const c_char, RTLD_LAZY | RTLD_LOCAL);
                if !handle.is_null() {
                    break;
                }
            }
            if handle.is_null() {
                return Err("could not dlopen libssl.so (tried libssl.so, .4, .3, .1.1)".into());
            }

            Ok(Arc::new(SslApi {
                _handle: handle,
                tls_server_method: load_sym(handle, b"TLS_server_method\0")?,
                ssl_ctx_new: load_sym(handle, b"SSL_CTX_new\0")?,
                ssl_ctx_free: load_sym(handle, b"SSL_CTX_free\0")?,
                ssl_ctx_use_certificate_chain_file: load_sym(
                    handle,
                    b"SSL_CTX_use_certificate_chain_file\0",
                )?,
                ssl_ctx_use_private_key_file: load_sym(handle, b"SSL_CTX_use_PrivateKey_file\0")?,
                ssl_ctx_check_private_key: load_sym(handle, b"SSL_CTX_check_private_key\0")?,
                ssl_new: load_sym(handle, b"SSL_new\0")?,
                ssl_free: load_sym(handle, b"SSL_free\0")?,
                ssl_set_fd: load_sym(handle, b"SSL_set_fd\0")?,
                ssl_accept: load_sym(handle, b"SSL_accept\0")?,
                ssl_read: load_sym(handle, b"SSL_read\0")?,
                ssl_write: load_sym(handle, b"SSL_write\0")?,
                ssl_shutdown: load_sym(handle, b"SSL_shutdown\0")?,
            }))
        })
        .clone()
}

pub struct TlsContext {
    api: Arc<SslApi>,
    ctx: *mut c_void,
}

unsafe impl Send for TlsContext {}
unsafe impl Sync for TlsContext {}

impl TlsContext {
    pub fn from_pem_files(cert_path: &Path, key_path: &Path) -> Result<Self, String> {
        let api = load_ssl_api()?;
        let cert_c = CString::new(cert_path.to_string_lossy().as_bytes())
            .map_err(|_| "invalid cert path")?;
        let key_c = CString::new(key_path.to_string_lossy().as_bytes())
            .map_err(|_| "invalid key path")?;

        unsafe {
            let method = (api.tls_server_method)();
            if method.is_null() {
                return Err("TLS_server_method returned null".into());
            }
            let ctx = (api.ssl_ctx_new)(method);
            if ctx.is_null() {
                return Err("SSL_CTX_new failed".into());
            }
            if (api.ssl_ctx_use_certificate_chain_file)(ctx, cert_c.as_ptr()) != 1 {
                (api.ssl_ctx_free)(ctx);
                return Err("failed to load TLS certificate chain".into());
            }
            if (api.ssl_ctx_use_private_key_file)(ctx, key_c.as_ptr(), SSL_FILETYPE_PEM) != 1 {
                (api.ssl_ctx_free)(ctx);
                return Err("failed to load TLS private key".into());
            }
            if (api.ssl_ctx_check_private_key)(ctx) != 1 {
                (api.ssl_ctx_free)(ctx);
                return Err("TLS private key does not match certificate".into());
            }
            Ok(Self { api, ctx })
        }
    }

    pub fn accept(&self, stream: TcpStream) -> io::Result<TlsStream> {
        let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
        let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
        let fd = stream.as_raw_fd();
        unsafe {
            let ssl = (self.api.ssl_new)(self.ctx);
            if ssl.is_null() {
                return Err(io::Error::other("SSL_new failed"));
            }
            if (self.api.ssl_set_fd)(ssl, fd) != 1 {
                (self.api.ssl_free)(ssl);
                return Err(io::Error::other("SSL_set_fd failed"));
            }
            if (self.api.ssl_accept)(ssl) != 1 {
                (self.api.ssl_free)(ssl);
                return Err(io::Error::other("TLS handshake failed"));
            }
            let _ = stream.set_read_timeout(None);
            let _ = stream.set_write_timeout(None);
            Ok(TlsStream {
                api: Arc::clone(&self.api),
                ssl,
                _stream: stream,
            })
        }
    }
}

impl Drop for TlsContext {
    fn drop(&mut self) {
        unsafe {
            if !self.ctx.is_null() {
                (self.api.ssl_ctx_free)(self.ctx);
            }
        }
    }
}

pub struct TlsStream {
    api: Arc<SslApi>,
    ssl: *mut c_void,
    _stream: TcpStream,
}

unsafe impl Send for TlsStream {}

impl TlsStream {
    pub fn set_nodelay(&self, nodelay: bool) {
        let _ = self._stream.set_nodelay(nodelay);
    }

    pub fn set_read_timeout(&self, dur: Option<Duration>) {
        let _ = self._stream.set_read_timeout(dur);
    }
}

impl Read for TlsStream {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        let len = buf.len().min(c_int::MAX as usize) as c_int;
        let rc = unsafe { (self.api.ssl_read)(self.ssl, buf.as_mut_ptr() as *mut c_void, len) };
        if rc > 0 {
            Ok(rc as usize)
        } else if rc == 0 {
            Ok(0)
        } else {
            Err(io::Error::new(io::ErrorKind::BrokenPipe, "SSL_read failed"))
        }
    }
}

impl Write for TlsStream {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        let len = buf.len().min(c_int::MAX as usize) as c_int;
        let rc = unsafe { (self.api.ssl_write)(self.ssl, buf.as_ptr() as *const c_void, len) };
        if rc > 0 {
            Ok(rc as usize)
        } else {
            Err(io::Error::new(io::ErrorKind::BrokenPipe, "SSL_write failed"))
        }
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

impl Drop for TlsStream {
    fn drop(&mut self) {
        unsafe {
            if !self.ssl.is_null() {
                let _ = (self.api.ssl_shutdown)(self.ssl);
                (self.api.ssl_free)(self.ssl);
            }
        }
    }
}

pub enum ConnStream {
    Plain(TcpStream),
    Tls(TlsStream),
}

impl ConnStream {
    pub fn set_nodelay(&self, nodelay: bool) {
        match self {
            ConnStream::Plain(s) => {
                let _ = s.set_nodelay(nodelay);
            }
            ConnStream::Tls(s) => s.set_nodelay(nodelay),
        }
    }

    pub fn set_read_timeout(&self, dur: Option<Duration>) {
        match self {
            ConnStream::Plain(s) => {
                let _ = s.set_read_timeout(dur);
            }
            ConnStream::Tls(s) => s.set_read_timeout(dur),
        }
    }
}

impl Read for ConnStream {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self {
            ConnStream::Plain(s) => s.read(buf),
            ConnStream::Tls(s) => s.read(buf),
        }
    }
}

impl Write for ConnStream {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        match self {
            ConnStream::Plain(s) => s.write(buf),
            ConnStream::Tls(s) => s.write(buf),
        }
    }

    fn flush(&mut self) -> io::Result<()> {
        match self {
            ConnStream::Plain(s) => s.flush(),
            ConnStream::Tls(s) => s.flush(),
        }
    }
}

pub fn base64_encode(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((triple >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((triple >> 12) & 0x3F) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[((triple >> 6) & 0x3F) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(TABLE[(triple & 0x3F) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

pub fn base64_url_encode_nopad(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity((input.len() * 4).div_ceil(3));
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((triple >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((triple >> 12) & 0x3F) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[((triple >> 6) & 0x3F) as usize] as char);
        }
        if chunk.len() > 2 {
            out.push(TABLE[(triple & 0x3F) as usize] as char);
        }
    }
    out
}

pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (&x, &y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

pub fn auth_file_path() -> PathBuf {
    sys::home_dir().join(".config/quickshell/metro/cam-auth.json")
}

pub fn remote_ctl_path() -> PathBuf {
    sys::home_dir().join(".config/quickshell/metro/scripts/remote-control.sh")
}

pub fn load_web_template(filename: &str, fallback: &'static str) -> String {
    let custom = sys::home_dir()
        .join(".config/quickshell/metro/web")
        .join(filename);
    if custom.is_file() {
        if let Ok(raw) = fs::read_to_string(&custom) {
            if !raw.trim().is_empty() {
                return raw;
            }
        }
    }
    fallback.to_string()
}

pub fn read_accent_color() -> String {
    let path = sys::home_dir().join(".config/quickshell/metro/state.json");
    if let Ok(raw) = fs::read_to_string(path) {
        if let Ok(parsed) = json::parse(&raw) {
            if let Some(c) = parsed.get("accentColor").and_then(|v| v.as_str()) {
                let s = c.trim();
                if s.len() == 7
                    && s.starts_with('#')
                    && s[1..].bytes().all(|b| b.is_ascii_hexdigit())
                {
                    return s.to_string();
                }
            }
        }
    }
    "#00aba9".to_string()
}

pub fn machine_hostname() -> String {
    fs::read_to_string("/etc/hostname")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "METRO".to_string())
}

pub fn load_tailscale_tls_context(tag: &str) -> Option<Arc<TlsContext>> {
    let cert_dir: PathBuf = sys::home_dir().join(".config/quickshell/metro/certs");
    let cert_file = cert_dir.join("tailscale.crt");
    let key_file = cert_dir.join("tailscale.key");
    if cert_file.is_file() && key_file.is_file() {
        match TlsContext::from_pem_files(&cert_file, &key_file) {
            Ok(ctx) => return Some(Arc::new(ctx)),
            Err(e) => {
                eprintln!("[{}] TLS cert load failed (falling back to HTTP): {}", tag, e);
            }
        }
    }
    None
}

pub fn ensure_auth() -> (String, String) {
    let path = auth_file_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(raw) = fs::read_to_string(&path) {
        if let Ok(parsed) = json::parse(&raw) {
            let u = parsed.get("username").and_then(|v| v.as_str()).unwrap_or("");
            let p = parsed.get("password").and_then(|v| v.as_str()).unwrap_or("");
            if !u.is_empty() && !p.is_empty() {
                let _ = fs::set_permissions(&path, fs::Permissions::from_mode(0o600));
                return (u.to_string(), p.to_string());
            }
        }
    }

    let mut rand_bytes = [0u8; 12];
    if let Ok(mut f) = fs::File::open("/dev/urandom") {
        let _ = f.read_exact(&mut rand_bytes);
    } else {
        let ms = sys::unix_millis();
        rand_bytes[..8].copy_from_slice(&(ms as u64).to_le_bytes());
    }
    let username = std::env::var("USER")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "metro".to_string());
    let password = base64_url_encode_nopad(&rand_bytes);
    let payload = format!(
        "{{\n  \"username\": {},\n  \"password\": {}\n}}\n",
        Json::Str(username.clone()).to_string_compact(),
        Json::Str(password.clone()).to_string_compact()
    );
    if let Ok(mut f) = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&path)
    {
        let _ = f.write_all(payload.as_bytes());
    }
    let _ = fs::set_permissions(&path, fs::Permissions::from_mode(0o600));
    (username, password)
}

pub fn get_tailscale_ip() -> Option<String> {
    let res = sys::run_cmd("tailscale", &["ip", "-4"], None, 3000);
    if res.code == 0 {
        for ln in res.stdout.lines() {
            let ip = ln.trim();
            if ip.starts_with("100.") {
                return Some(ip.to_string());
            }
        }
    }
    None
}

pub struct HttpRequest {
    pub method: String,
    pub path: String,
    pub query: String,
    pub headers: HashMap<String, String>,
    pub body: Vec<u8>,
}

pub enum HttpReadResult {
    Request(HttpRequest),
    Eof,
    PayloadTooLarge,
}

impl HttpRequest {
    pub fn header(&self, name: &str) -> &str {
        self.headers
            .get(&name.to_lowercase())
            .map(|s| s.as_str())
            .unwrap_or("")
    }

    pub fn query_param(&self, key: &str) -> Option<String> {
        for pair in self.query.split('&') {
            if pair.is_empty() {
                continue;
            }
            let (k, v) = match pair.split_once('=') {
                Some((a, b)) => (a, b),
                None => (pair, ""),
            };
            if url_decode(k) == key {
                return Some(url_decode(v));
            }
        }
        None
    }

    pub fn check_basic_auth(&self, expected_token: &str) -> bool {
        let hdr = self.header("authorization");
        if let Some(rest) = hdr.strip_prefix("Basic ") {
            return ct_eq(rest.trim().as_bytes(), expected_token.as_bytes());
        }
        false
    }

    pub fn wants_close(&self) -> bool {
        self.header("connection").eq_ignore_ascii_case("close")
    }
}

pub fn url_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex_str) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(v) = u8::from_str_radix(hex_str, 16) {
                    out.push(v);
                    i += 3;
                    continue;
                }
            }
        } else if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

pub fn read_http_request(
    stream: &mut ConnStream,
    read_buf: &mut Vec<u8>,
    max_body_bytes: usize,
) -> io::Result<HttpReadResult> {
    read_http_request_with_limit(stream, read_buf, |_| max_body_bytes)
}

pub fn read_http_request_with_limit<F>(
    stream: &mut ConnStream,
    read_buf: &mut Vec<u8>,
    limit_for_path: F,
) -> io::Result<HttpReadResult>
where
    F: Fn(&str) -> usize,
{
    stream.set_read_timeout(Some(Duration::from_secs(15)));

    // 1) Read until "\r\n\r\n"
    let header_end = loop {
        if let Some(pos) = read_buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break pos;
        }
        if read_buf.len() > 32768 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "HTTP headers too large",
            ));
        }
        let mut tmp = [0u8; 4096];
        match stream.read(&mut tmp) {
            Ok(0) => return Ok(HttpReadResult::Eof),
            Ok(n) => read_buf.extend_from_slice(&tmp[..n]),
            Err(e) => return Err(e),
        }
    };

    let header_bytes = read_buf[..header_end].to_vec();
    read_buf.drain(..header_end + 4);

    let header_str = String::from_utf8_lossy(&header_bytes);
    let mut lines = header_str.split("\r\n");
    let req_line = match lines.next() {
        Some(l) if !l.trim().is_empty() => l,
        _ => return Ok(HttpReadResult::Eof),
    };
    let mut parts = req_line.split_whitespace();
    let method = parts.next().unwrap_or("GET").to_uppercase();
    let target = parts.next().unwrap_or("/");
    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p.to_string(), q.to_string()),
        None => (target.to_string(), String::new()),
    };

    let mut headers = HashMap::new();
    for ln in lines {
        if let Some((k, v)) = ln.split_once(':') {
            headers.insert(k.trim().to_lowercase(), v.trim().to_string());
        }
    }

    let content_len: usize = headers
        .get("content-length")
        .and_then(|v| v.parse::<usize>().ok())
        .unwrap_or(0);

    let max_body_bytes = limit_for_path(&path);

    // Reject oversized bodies strictly so keep-alive streams can never desync
    if content_len > max_body_bytes {
        stream.set_read_timeout(None);
        return Ok(HttpReadResult::PayloadTooLarge);
    }

    if content_len > 262144 {
        stream.set_read_timeout(Some(Duration::from_secs(60)));
    }

    let mut body = Vec::with_capacity(content_len.min(1024 * 1024));
    if content_len > 0 {
        let take_now = read_buf.len().min(content_len);
        body.extend_from_slice(&read_buf[..take_now]);
        read_buf.drain(..take_now);

        let mut tmp = vec![0u8; 65536];
        while body.len() < content_len {
            let need = (content_len - body.len()).min(tmp.len());
            match stream.read(&mut tmp[..need]) {
                Ok(0) => break,
                Ok(n) => body.extend_from_slice(&tmp[..n]),
                Err(e) => return Err(e),
            }
        }
    }

    stream.set_read_timeout(None);
    Ok(HttpReadResult::Request(HttpRequest {
        method,
        path,
        query,
        headers,
        body,
    }))
}

pub fn write_response(
    stream: &mut ConnStream,
    status: u16,
    reason: &str,
    content_type: Option<&str>,
    extra_headers: &[(&str, &str)],
    body: &[u8],
    close: bool,
) -> io::Result<()> {
    let mut hdr = format!("HTTP/1.1 {} {}\r\n", status, reason);
    if let Some(ct) = content_type {
        hdr.push_str(&format!("Content-Type: {}\r\n", ct));
    }
    for (k, v) in extra_headers {
        hdr.push_str(&format!("{}: {}\r\n", k, v));
    }
    hdr.push_str("X-Content-Type-Options: nosniff\r\n");
    hdr.push_str("X-Frame-Options: SAMEORIGIN\r\n");
    hdr.push_str(&format!("Content-Length: {}\r\n", body.len()));
    if close {
        hdr.push_str("Connection: close\r\n");
    }
    hdr.push_str("\r\n");
    stream.write_all(hdr.as_bytes())?;
    if !body.is_empty() {
        stream.write_all(body)?;
    }
    stream.flush()
}

pub fn write_401(stream: &mut ConnStream, realm: &str) -> io::Result<()> {
    let www = format!("Basic realm=\"{}\"", realm);
    write_response(
        stream,
        401,
        "Unauthorized",
        Some("text/plain; charset=utf-8"),
        &[("WWW-Authenticate", &www)],
        b"Authentication required",
        true,
    )
}

pub fn write_413(stream: &mut ConnStream) -> io::Result<()> {
    write_response(
        stream,
        413,
        "Payload Too Large",
        Some("text/plain; charset=utf-8"),
        &[],
        b"Payload too large",
        true,
    )
}

pub fn write_chunk(stream: &mut ConnStream, data: &[u8]) -> io::Result<()> {
    if data.is_empty() {
        return Ok(());
    }
    let prefix = format!("{:x}\r\n", data.len());
    stream.write_all(prefix.as_bytes())?;
    stream.write_all(data)?;
    stream.write_all(b"\r\n")?;
    stream.flush()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_base64_and_ct_eq() {
        assert_eq!(base64_encode(b"pipa:secret123"), "cGlwYTpzZWNyZXQxMjM=");
        assert!(ct_eq(b"abc123", b"abc123"));
        assert!(!ct_eq(b"abc123", b"abc124"));
        assert_eq!(url_decode("hello%20world+ok"), "hello world ok");
    }

    #[test]
    fn test_dlopen_openssl_symbols() {
        let api = load_ssl_api().expect("system libssl.so should load via dlopen");
        let meth = unsafe { (api.tls_server_method)() };
        assert!(!meth.is_null(), "TLS_server_method should return non-null");
    }
}
