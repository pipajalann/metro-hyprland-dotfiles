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
use std::time::Duration;

const SSL_FILETYPE_PEM: c_int = 1;

unsafe extern "C" {
    fn TLS_server_method() -> *const c_void;
    fn SSL_CTX_new(meth: *const c_void) -> *mut c_void;
    fn SSL_CTX_free(ctx: *mut c_void);
    fn SSL_CTX_use_certificate_chain_file(ctx: *mut c_void, file: *const c_char) -> c_int;
    fn SSL_CTX_use_PrivateKey_file(ctx: *mut c_void, file: *const c_char, typ: c_int) -> c_int;
    fn SSL_CTX_check_private_key(ctx: *const c_void) -> c_int;
    fn SSL_new(ctx: *mut c_void) -> *mut c_void;
    fn SSL_free(ssl: *mut c_void);
    fn SSL_set_fd(ssl: *mut c_void, fd: c_int) -> c_int;
    fn SSL_accept(ssl: *mut c_void) -> c_int;
    fn SSL_read(ssl: *mut c_void, buf: *mut c_void, num: c_int) -> c_int;
    fn SSL_write(ssl: *mut c_void, buf: *const c_void, num: c_int) -> c_int;
    fn SSL_shutdown(ssl: *mut c_void) -> c_int;
}

pub struct TlsContext {
    ctx: *mut c_void,
}

unsafe impl Send for TlsContext {}
unsafe impl Sync for TlsContext {}

impl TlsContext {
    pub fn from_pem_files(cert_path: &Path, key_path: &Path) -> Result<Self, String> {
        let cert_c = CString::new(cert_path.to_string_lossy().as_bytes())
            .map_err(|_| "invalid cert path")?;
        let key_c = CString::new(key_path.to_string_lossy().as_bytes())
            .map_err(|_| "invalid key path")?;

        unsafe {
            let method = TLS_server_method();
            if method.is_null() {
                return Err("TLS_server_method returned null".into());
            }
            let ctx = SSL_CTX_new(method);
            if ctx.is_null() {
                return Err("SSL_CTX_new failed".into());
            }
            if SSL_CTX_use_certificate_chain_file(ctx, cert_c.as_ptr()) != 1 {
                SSL_CTX_free(ctx);
                return Err("failed to load TLS certificate chain".into());
            }
            if SSL_CTX_use_PrivateKey_file(ctx, key_c.as_ptr(), SSL_FILETYPE_PEM) != 1 {
                SSL_CTX_free(ctx);
                return Err("failed to load TLS private key".into());
            }
            if SSL_CTX_check_private_key(ctx) != 1 {
                SSL_CTX_free(ctx);
                return Err("TLS private key does not match certificate".into());
            }
            Ok(Self { ctx })
        }
    }

    pub fn accept(&self, stream: TcpStream) -> io::Result<TlsStream> {
        let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
        let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
        let fd = stream.as_raw_fd();
        unsafe {
            let ssl = SSL_new(self.ctx);
            if ssl.is_null() {
                return Err(io::Error::new(io::ErrorKind::Other, "SSL_new failed"));
            }
            if SSL_set_fd(ssl, fd) != 1 {
                SSL_free(ssl);
                return Err(io::Error::new(io::ErrorKind::Other, "SSL_set_fd failed"));
            }
            if SSL_accept(ssl) != 1 {
                SSL_free(ssl);
                return Err(io::Error::new(io::ErrorKind::Other, "TLS handshake failed"));
            }
            let _ = stream.set_read_timeout(None);
            let _ = stream.set_write_timeout(None);
            Ok(TlsStream {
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
                SSL_CTX_free(self.ctx);
            }
        }
    }
}

pub struct TlsStream {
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
        let rc = unsafe { SSL_read(self.ssl, buf.as_mut_ptr() as *mut c_void, len) };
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
        let rc = unsafe { SSL_write(self.ssl, buf.as_ptr() as *const c_void, len) };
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
                let _ = SSL_shutdown(self.ssl);
                SSL_free(self.ssl);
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
    let mut out = String::with_capacity((input.len() + 2) / 3 * 4);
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
    let mut out = String::with_capacity((input.len() * 4 + 2) / 3);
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
    let username = "pipa".to_string();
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
) -> io::Result<Option<HttpRequest>> {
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
            Ok(0) => return Ok(None),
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
        _ => return Ok(None),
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
        .unwrap_or(0)
        .min(max_body_bytes);

    let mut body = Vec::with_capacity(content_len);
    if content_len > 0 {
        let take_now = read_buf.len().min(content_len);
        body.extend_from_slice(&read_buf[..take_now]);
        read_buf.drain(..take_now);

        while body.len() < content_len {
            let need = content_len - body.len();
            let mut tmp = vec![0u8; need.min(16384)];
            match stream.read(&mut tmp) {
                Ok(0) => break,
                Ok(n) => body.extend_from_slice(&tmp[..n]),
                Err(e) => return Err(e),
            }
        }
    }

    stream.set_read_timeout(None);
    Ok(Some(HttpRequest {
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
}
