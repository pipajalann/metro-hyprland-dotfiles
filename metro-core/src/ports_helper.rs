use crate::json::{self, Json};
use crate::sys;
use std::collections::BTreeMap;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::thread;
use std::time::Duration;

fn is_system_proc(low: &str) -> bool {
    matches!(
        low,
        "systemd-resolve"
            | "systemd-resolved"
            | "avahi-daemon"
            | "kdeconnectd"
            | "tailscaled"
            | "agy"
            | "cupsd"
            | "sshd"
            | "dbus-daemon"
            | "systemd"
            | "rpcbind"
            | "dnsmasq"
            | "networkmanager"
            | "wpa_supplicant"
            | "bluetoothd"
    )
}

fn is_non_http_port(port: u16) -> bool {
    matches!(
        port,
        22 | 53 | 111 | 631 | 1716 | 3306 | 33060 | 5353 | 5355 | 5432 | 6379 | 11211 | 27017
    )
}

fn known_service_name(low: &str) -> Option<&'static str> {
    match low {
        "mysqld" => Some("MySQL"),
        "mariadbd" => Some("MariaDB"),
        "postgres" => Some("PostgreSQL"),
        "redis-server" => Some("Redis"),
        "valkey-server" => Some("Valkey"),
        "mongod" => Some("MongoDB"),
        "nginx" => Some("Nginx"),
        "httpd" | "apache2" => Some("Apache"),
        "caddy" => Some("Caddy"),
        "php" => Some("PHP Server"),
        "php-fpm" => Some("PHP-FPM"),
        "docker-proxy" => Some("Docker"),
        "rootlessport" => Some("Podman"),
        "frankenphp" => Some("FrankenPHP"),
        _ => None,
    }
}

fn is_dev_runtime(low: &str) -> bool {
    matches!(
        low,
        "node"
            | "bun"
            | "deno"
            | "npm"
            | "pnpm"
            | "yarn"
            | "vite"
            | "next-server"
            | "php"
            | "python"
            | "python3"
            | "uvicorn"
            | "gunicorn"
            | "flask"
            | "django"
            | "ruby"
            | "rails"
            | "puma"
            | "go"
            | "air"
            | "cargo"
            | "java"
            | "dotnet"
            | "hugo"
            | "jekyll"
            | "esbuild"
            | "webpack"
            | "nuxt"
            | "astro"
            | "svelte"
    )
}

fn read_proc_info(pid: i32) -> (String, String, bool) {
    if pid <= 1 {
        return (String::new(), String::new(), false);
    }
    let pdir = format!("/proc/{}", pid);
    let meta = match fs::metadata(&pdir) {
        Ok(m) => m,
        Err(_) => return (String::new(), String::new(), false),
    };
    let can_kill = meta.uid() == sys::current_uid();

    let cmdline = fs::read(format!("{}/cmdline", pdir))
        .map(|raw| {
            let s: String = raw
                .into_iter()
                .map(|b| if b == 0 { b' ' } else { b })
                .collect::<Vec<u8>>()
                .pipe_utf8();
            s.split_whitespace().collect::<Vec<_>>().join(" ")
        })
        .unwrap_or_default();

    let cwd = fs::read_link(format!("{}/cwd", pdir))
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default();

    (cmdline, cwd, can_kill)
}

trait VecUtf8 {
    fn pipe_utf8(self) -> String;
}
impl VecUtf8 for Vec<u8> {
    fn pipe_utf8(self) -> String {
        String::from_utf8_lossy(&self).into_owned()
    }
}

fn parse_addr_port(raw_local: &str) -> (String, u16) {
    let idx = match raw_local.rfind(':') {
        Some(i) => i,
        None => return (String::new(), 0),
    };
    let port = match raw_local[idx + 1..].parse::<u16>() {
        Ok(p) => p,
        Err(_) => return (String::new(), 0),
    };
    let addr = raw_local[..idx]
        .split('%')
        .next()
        .unwrap_or("")
        .trim_matches(|c| c == '[' || c == ']');
    (addr.to_string(), port)
}

fn classify_scope(addr: &str) -> &'static str {
    if addr == "127.0.0.1" || addr == "::1" || addr.starts_with("127.") {
        "localhost"
    } else if addr.starts_with("100.") || addr.starts_with("fd7a:115c:a1e0:") {
        "tailscale"
    } else if addr == "0.0.0.0" || addr == "::" || addr == "*" {
        "all interfaces"
    } else {
        "LAN"
    }
}

fn derive_label(proc_name: &str, cmdline: &str, cwd: &str, port: u16) -> (String, String) {
    let low_cmd = cmdline.to_lowercase();
    let low_proc = proc_name.to_lowercase();

    if low_cmd.contains("cam-stream") {
        let sub = if low_cmd.contains("metro-core") {
            "metro-core"
        } else {
            "cam-stream.py"
        };
        return ("Metro Camera".into(), sub.into());
    }
    if low_cmd.contains("screen-stream") {
        let sub = if low_cmd.contains("metro-core") {
            "metro-core"
        } else {
            "screen-stream.py"
        };
        return ("Metro Screen View".into(), sub.into());
    }
    let home = sys::home_dir().to_string_lossy().into_owned();
    if let Some(nice) = known_service_name(&low_proc) {
        let sub = if !cwd.is_empty() && cwd != "/" && cwd != home {
            Path::new(cwd)
                .file_name()
                .and_then(|x| x.to_str())
                .unwrap_or(proc_name)
                .to_string()
        } else {
            proc_name.to_string()
        };
        return (nice.into(), sub);
    }

    let frameworks = [
        ("vite", "Vite"),
        ("next", "Next.js"),
        ("nuxt", "Nuxt"),
        ("astro", "Astro"),
        ("artisan serve", "Laravel"),
        ("manage.py runserver", "Django"),
        ("uvicorn", "Uvicorn"),
        ("gunicorn", "Gunicorn"),
        ("flask", "Flask"),
        ("http.server", "Python HTTP"),
        ("php -s", "PHP Server"),
        ("live-server", "Live Server"),
        ("storybook", "Storybook"),
        ("webpack", "Webpack"),
    ];
    let framework = frameworks
        .iter()
        .find(|(kw, _)| low_cmd.contains(*kw))
        .map(|(_, nice)| *nice)
        .unwrap_or("");

    let folder = if !cwd.is_empty()
        && cwd != "/"
        && cwd != home
        && cwd != "/tmp"
        && cwd != "/var"
        && cwd != "/usr"
    {
        Path::new(cwd.trim_end_matches('/'))
            .file_name()
            .and_then(|x| x.to_str())
            .unwrap_or("")
            .to_string()
    } else {
        String::new()
    };

    if !folder.is_empty() && !framework.is_empty() {
        return (folder, format!("{} ({})", framework, proc_name));
    }
    if !folder.is_empty() {
        let sub = if !proc_name.is_empty() {
            proc_name.to_string()
        } else {
            format!("port {}", port)
        };
        return (folder, sub);
    }
    if !framework.is_empty() {
        return (framework.into(), proc_name.into());
    }
    if !proc_name.is_empty() {
        return (proc_name.into(), format!("port {}", port));
    }
    if port == 53 {
        return ("DNS Resolver".into(), "systemd-resolved".into());
    }
    if port == 5355 {
        return ("LLMNR".into(), "systemd-resolved".into());
    }
    (format!("Port {}", port), "system".into())
}

fn is_dev_port(proc_name: &str, cmdline: &str, port: u16, scope: &str, can_kill: bool) -> bool {
    let low_proc = proc_name.to_lowercase();
    let low_cmd = cmdline.to_lowercase();
    if is_system_proc(&low_proc) {
        return false;
    }
    if low_cmd.contains("cam-stream") || low_cmd.contains("screen-stream") {
        return true;
    }
    if matches!(port, 53 | 5353 | 5355 | 1716 | 46381) && !can_kill {
        return false;
    }
    if scope == "tailscale" && !can_kill && !matches!(port, 8765 | 8766) {
        return false;
    }
    if proc_name.is_empty() && !can_kill && port >= 32768 {
        return false;
    }
    if is_dev_runtime(&low_proc) || known_service_name(&low_proc).is_some() {
        return true;
    }
    if can_kill {
        return true;
    }
    matches!(
        port,
        80 | 443
            | 3000
            | 3001
            | 3306
            | 4000
            | 4200
            | 4321
            | 5000
            | 5173
            | 5432
            | 6379
            | 8000
            | 8080
            | 8081
            | 8443
            | 8888
            | 9000
            | 27017
    )
}

fn parse_proc_pid(rest: &str) -> (String, i32) {
    // Pattern: ("procname",pid=1234
    if let Some(start) = rest.find("(\"") {
        let after = &rest[start + 2..];
        if let Some(end_q) = after.find("\",pid=") {
            let proc_name = &after[..end_q];
            let pid_part = &after[end_q + 6..];
            let digits: String = pid_part.chars().take_while(|c| c.is_ascii_digit()).collect();
            if let Ok(pid) = digits.parse::<i32>() {
                return (proc_name.to_string(), pid);
            }
        }
    }
    (String::new(), 0)
}

struct PortEntry {
    port: u16,
    pid: i32,
    proc_name: String,
    label: String,
    subtitle: String,
    scope: String,
    cwd: String,
    url: String,
    is_http: bool,
    is_dev: bool,
    can_kill: bool,
}

impl PortEntry {
    fn to_json(&self) -> Json {
        Json::obj(vec![
            ("port", Json::Int(self.port as i64)),
            ("pid", Json::Int(self.pid as i64)),
            ("proc", Json::Str(self.proc_name.clone())),
            ("label", Json::Str(self.label.clone())),
            ("subtitle", Json::Str(self.subtitle.clone())),
            ("scope", Json::Str(self.scope.clone())),
            ("cwd", Json::Str(self.cwd.clone())),
            ("url", Json::Str(self.url.clone())),
            ("isHttp", Json::Bool(self.is_http)),
            ("isDev", Json::Bool(self.is_dev)),
            ("canKill", Json::Bool(self.can_kill)),
        ])
    }
}

fn collect_ports() -> Vec<PortEntry> {
    let res = sys::run_cmd("ss", &["-tlpnH"], None, 3000);
    if res.code != 0 {
        return Vec::new();
    }

    let home = sys::home_dir().to_string_lossy().into_owned();
    let mut by_key: BTreeMap<(u16, String), PortEntry> = BTreeMap::new();

    for line in res.stdout.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() < 4 {
            continue;
        }
        let (addr, port) = parse_addr_port(parts[3]);
        if port == 0 {
            continue;
        }
        let rest = if parts.len() > 5 {
            parts[5..].join(" ")
        } else {
            String::new()
        };
        let (proc_name, pid) = parse_proc_pid(&rest);
        let scope = classify_scope(&addr);
        let dedup_id = if pid > 0 {
            format!("p:{}", pid)
        } else {
            format!("n:{}", proc_name)
        };
        let key = (port, dedup_id);

        if let Some(existing) = by_key.get_mut(&key) {
            if existing.scope == "tailscale" && scope != "tailscale" {
                existing.scope = scope.to_string();
            }
            continue;
        }

        let (cmdline, cwd, mut can_kill) = read_proc_info(pid);
        let low_proc = proc_name.to_lowercase();
        if is_system_proc(&low_proc) {
            can_kill = false;
        }

        let is_dev = is_dev_port(&proc_name, &cmdline, port, scope, can_kill);
        let (mut label, mut subtitle) = derive_label(&proc_name, &cmdline, &cwd, port);

        let is_https = matches!(port, 443 | 8443 | 8765 | 8766)
            && (matches!(port, 443 | 8443)
                || sys::home_dir()
                    .join(".config/quickshell/metro/certs/tailscale.crt")
                    .is_file());
        let is_http = !is_non_http_port(port)
            && !matches!(
                low_proc.as_str(),
                "mysqld"
                    | "mariadbd"
                    | "postgres"
                    | "redis-server"
                    | "valkey-server"
                    | "mongod"
                    | "sshd"
                    | "kdeconnectd"
                    | "agy"
            )
            && !(scope == "tailscale" && !can_kill && !matches!(port, 8765 | 8766));

        if scope == "tailscale" && proc_name.is_empty() {
            label = "Tailscale".into();
            subtitle = "peer-api".into();
        }

        let scheme = if is_https { "https" } else { "http" };
        let host = if scope == "tailscale" && !addr.is_empty() && !addr.contains(':') {
            addr.as_str()
        } else {
            "localhost"
        };
        let url = format!("{}://{}:{}", scheme, host, port);

        let short_cwd = if cwd.starts_with(&home) {
            format!("~{}", &cwd[home.len()..])
        } else {
            cwd
        };

        by_key.insert(
            key,
            PortEntry {
                port,
                pid,
                proc_name: if proc_name.is_empty() {
                    "system".into()
                } else {
                    proc_name
                },
                label,
                subtitle,
                scope: scope.into(),
                cwd: short_cwd,
                url,
                is_http,
                is_dev,
                can_kill,
            },
        );
    }

    let mut items: Vec<PortEntry> = by_key.into_values().collect();
    items.sort_by(|a, b| {
        let da = if a.is_dev { 0 } else { 1 };
        let db = if b.is_dev { 0 } else { 1 };
        da.cmp(&db)
            .then_with(|| a.port.cmp(&b.port))
            .then_with(|| a.pid.cmp(&b.pid))
    });
    items
}

fn kill_pid(pid: i32) -> Json {
    if pid <= 1 {
        return Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Invalid PID".into())),
        ]);
    }
    let pdir = format!("/proc/{}", pid);
    let meta = match fs::metadata(&pdir) {
        Ok(m) => m,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            return Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("msg", Json::Str("Already stopped".into())),
            ]);
        }
        Err(e) => {
            return Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str(e.to_string())),
            ]);
        }
    };

    if meta.uid() != sys::current_uid() {
        return Json::obj(vec![
            ("ok", Json::Bool(false)),
            (
                "error",
                Json::Str("System process (not owned by user)".into()),
            ),
        ]);
    }

    if let Ok(comm) = fs::read_to_string(format!("{}/comm", pdir)) {
        let low = comm.trim().to_lowercase();
        if is_system_proc(&low) || low == "quickshell" || low == "hyprland" {
            return Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str(format!("Protected process: {}", low))),
            ]);
        }
    }

    // SIGTERM = 15, SIGKILL = 9
    if sys::kill_pid_sig(pid, 15) != 0 {
        if !Path::new(&pdir).exists() {
            return Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("msg", Json::Str("Stopped".into())),
            ]);
        }
        return Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Failed to signal process".into())),
        ]);
    }

    for _ in 0..10 {
        thread::sleep(Duration::from_millis(80));
        if !Path::new(&pdir).exists() {
            return Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("msg", Json::Str(format!("Stopped PID {}", pid))),
            ]);
        }
    }

    let _ = sys::kill_pid_sig(pid, 9);
    thread::sleep(Duration::from_millis(80));
    Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("msg", Json::Str(format!("Force-stopped PID {}", pid))),
    ])
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("list");
    match action {
        "list" => {
            let ports = collect_ports();
            let dev_count = ports.iter().filter(|p| p.is_dev).count() as i64;
            let total_count = ports.len() as i64;
            json::emit(&Json::obj(vec![
                ("devCount", Json::Int(dev_count)),
                ("totalCount", Json::Int(total_count)),
                (
                    "ports",
                    Json::Array(ports.iter().map(|p| p.to_json()).collect()),
                ),
            ]));
        }
        "count" => {
            let ports = collect_ports();
            let dev_count = ports.iter().filter(|p| p.is_dev).count() as i64;
            json::emit(&Json::obj(vec![
                ("devCount", Json::Int(dev_count)),
                ("totalCount", Json::Int(ports.len() as i64)),
            ]));
        }
        "kill" if args.len() >= 2 => {
            let pid = match args[1].parse::<i32>() {
                Ok(p) => p,
                Err(_) => {
                    json::emit(&Json::obj(vec![
                        ("ok", Json::Bool(false)),
                        ("error", Json::Str("Invalid PID".into())),
                    ]));
                    return;
                }
            };
            json::emit(&kill_pid(pid));
        }
        "open" if args.len() >= 2 => {
            let url = args[1].trim();
            if url.starts_with("http://") || url.starts_with("https://") {
                sys::spawn_detached("xdg-open", &[url]);
                json::emit(&Json::obj(vec![("ok", Json::Bool(true))]));
            } else {
                json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("error", Json::Str("Invalid URL".into())),
                ]));
            }
        }
        _ => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Unknown action".into())),
            ]));
        }
    }
}
