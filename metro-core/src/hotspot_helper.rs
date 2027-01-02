use crate::http_tls;
use crate::json::{self, Json};
use crate::sys;
use std::collections::HashMap;
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::Path;

fn active_hotspot_iface() -> Option<String> {
    let mode = fs::read_to_string("/run/metro-hotspot/mode")
        .unwrap_or_default()
        .trim()
        .to_string();
    let iface = fs::read_to_string("/run/metro-hotspot/iface")
        .unwrap_or_else(|_| "ap0".to_string())
        .trim()
        .to_string();
    let iface = if iface.is_empty() {
        "ap0".to_string()
    } else {
        iface
    };
    if !Path::new(&format!("/sys/class/net/{}", iface)).exists() {
        return None;
    }
    if mode == "p2p-go" {
        return Some(iface);
    }
    let pid_path = Path::new("/run/metro-hotspot/hostapd.pid");
    if !pid_path.is_file() {
        return None;
    }
    if let Ok(raw) = fs::read_to_string(pid_path) {
        let hpid = raw.trim();
        if !hpid.is_empty() {
            if let Ok(comm) = fs::read_to_string(format!("/proc/{}/comm", hpid)) {
                if comm.trim() == "hostapd" {
                    return Some(iface);
                }
            }
        }
    }
    None
}

fn run_text(prog: &str, args: &[&str]) -> String {
    sys::run_cmd(prog, args, None, 3000).stdout
}

fn parse_iw_ssid(text: &str) -> Option<String> {
    for line in text.lines() {
        let t = line.trim_start();
        if let Some(rest) = t.strip_prefix("ssid ") {
            let s = rest.trim();
            if !s.is_empty() {
                return Some(s.to_string());
            }
        }
    }
    None
}

fn parse_iw_channel(text: &str) -> Option<(i64, i64)> {
    // e.g. "channel 36 (5180 MHz), width: 80 MHz..."
    for line in text.lines() {
        let t = line.trim_start();
        if let Some(rest) = t.strip_prefix("channel ") {
            let mut parts = rest.split_whitespace();
            let ch = parts.next().and_then(|s| s.parse::<i64>().ok())?;
            if let Some(lparen) = rest.find('(') {
                let after = &rest[lparen + 1..];
                let freq = after
                    .split_whitespace()
                    .next()
                    .and_then(|s| s.parse::<i64>().ok())?;
                return Some((ch, freq));
            }
        }
    }
    None
}

fn parse_ipv4_from_ip_addr(text: &str) -> Option<String> {
    let mut parts = text.split_whitespace();
    while let Some(tok) = parts.next() {
        if tok == "inet" {
            if let Some(cidr) = parts.next() {
                let ip = cidr.split('/').next().unwrap_or("").trim();
                if !ip.is_empty() && ip.chars().all(|c| c.is_ascii_digit() || c == '.') {
                    return Some(ip.to_string());
                }
            }
        }
    }
    None
}

fn parse_default_route_dev(text: &str) -> Option<String> {
    let mut parts = text.split_whitespace();
    while let Some(tok) = parts.next() {
        if tok == "dev" {
            if let Some(iface) = parts.next() {
                if !iface.is_empty() {
                    return Some(iface.to_string());
                }
            }
        }
    }
    None
}

fn is_mac17(s: &str) -> bool {
    if s.len() != 17 {
        return false;
    }
    for (i, b) in s.bytes().enumerate() {
        if i % 3 == 2 {
            if b != b':' {
                return false;
            }
        } else if !b.is_ascii_hexdigit() {
            return false;
        }
    }
    true
}

struct ClientInfo {
    mac: String,
    name: String,
    ip: String,
    signal_dbm: i64,
    signal_pct: i64,
    connected_sec: i64,
    down_bytes: i64,
    up_bytes: i64,
    bitrate: String,
}

fn cmd_info() {
    let active_if = active_hotspot_iface();
    let active = active_if.is_some();
    let ap_dev = active_if.as_deref().unwrap_or("ap0");
    let mut ssid = String::new();
    let mut channel: i64 = 0;
    let mut freq: i64 = 0;
    let mut band = String::new();
    let mut ip_addr = if active {
        "10.42.0.1".to_string()
    } else {
        String::new()
    };

    if active {
        let ap_info = run_text("iw", &["dev", ap_dev, "info"]);
        if let Some(s) = parse_iw_ssid(&ap_info) {
            ssid = s;
        } else if let Ok(saved) = fs::read_to_string("/run/metro-hotspot/ssid") {
            ssid = saved.trim().to_string();
        }
        if let Some((ch, fq)) = parse_iw_channel(&ap_info) {
            channel = ch;
            freq = fq;
            band = if fq >= 5000 {
                "5 GHz".to_string()
            } else {
                "2.4 GHz".to_string()
            };
        }
        let addr_out = run_text("ip", &["-4", "-o", "addr", "show", "dev", ap_dev]);
        if let Some(ip) = parse_ipv4_from_ip_addr(&addr_out) {
            ip_addr = ip;
        }
    }

    // Upstream interface & name
    let mut upstream_type = String::new();
    let mut upstream_name = String::new();
    let route_out = run_text("ip", &["route", "show", "default"]);
    if let Some(out_if) = parse_default_route_dev(&route_out) {
        if out_if.starts_with("wl") {
            upstream_type = "Wi-Fi".to_string();
            let w_info = run_text("iw", &["dev", &out_if, "info"]);
            upstream_name = parse_iw_ssid(&w_info).unwrap_or(out_if);
        } else if out_if.starts_with("en") || out_if.starts_with("eth") {
            upstream_type = "Ethernet".to_string();
            upstream_name = out_if;
        } else {
            upstream_type = "Network".to_string();
            upstream_name = out_if;
        }
    }

    // DHCP leases: <expiry> <mac> <ip> <hostname> <clientid>
    let mut leases: HashMap<String, (String, String)> = HashMap::new();
    if let Ok(raw) = fs::read_to_string("/run/metro-hotspot/dnsmasq.leases") {
        for line in raw.lines() {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() >= 4 {
                let mac = parts[1].to_lowercase();
                let ip = parts[2].to_string();
                let host = if parts[3] == "*" {
                    String::new()
                } else {
                    parts[3].to_string()
                };
                leases.insert(mac, (ip, host));
            }
        }
    }

    // ARP / neighbor fallback on active AP / P2P-GO interface
    let mut neigh: HashMap<String, String> = HashMap::new();
    if active {
        let n_out = run_text("ip", &["neigh", "show", "dev", ap_dev]);
        for line in n_out.lines() {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() >= 3 && parts[1] == "lladdr" {
                let ip = parts[0];
                if ip.chars().all(|c| c.is_ascii_digit() || c == '.') {
                    neigh.insert(parts[2].to_lowercase(), ip.to_string());
                }
            }
        }
    }

    let mut clients: Vec<ClientInfo> = Vec::new();
    if active {
        let st_out = run_text("iw", &["dev", ap_dev, "station", "dump"]);
        let mut cur: Option<ClientInfo> = None;
        for raw in st_out.lines() {
            let line = raw.trim();
            if let Some(rest) = line.strip_prefix("Station ") {
                if let Some(mac_tok) = rest.split_whitespace().next() {
                    if is_mac17(mac_tok) {
                        if let Some(c) = cur.take() {
                            clients.push(c);
                        }
                        let mac = mac_tok.to_lowercase();
                        let (l_ip, l_name) = leases
                            .get(&mac)
                            .cloned()
                            .unwrap_or_else(|| (String::new(), String::new()));
                        let ip = if !l_ip.is_empty() {
                            l_ip
                        } else {
                            neigh.get(&mac).cloned().unwrap_or_default()
                        };
                        cur = Some(ClientInfo {
                            mac,
                            name: l_name,
                            ip,
                            signal_dbm: -65,
                            signal_pct: 70,
                            connected_sec: 0,
                            down_bytes: 0,
                            up_bytes: 0,
                            bitrate: String::new(),
                        });
                        continue;
                    }
                }
            }
            let Some(c) = cur.as_mut() else { continue };
            if let Some(rest) = line.strip_prefix("signal:") {
                for tok in rest.split_whitespace() {
                    if let Ok(dbm) = tok.parse::<i64>() {
                        c.signal_dbm = dbm;
                        let pct = (((dbm + 90) as f64) * 100.0 / 50.0).round() as i64;
                        c.signal_pct = pct.clamp(0, 100);
                        break;
                    }
                }
            } else if let Some(rest) = line.strip_prefix("connected time:") {
                if let Some(v) = rest.split_whitespace().next().and_then(|s| s.parse::<i64>().ok()) {
                    c.connected_sec = v;
                }
            } else if let Some(rest) = line.strip_prefix("tx bytes:") {
                if let Some(v) = rest.split_whitespace().next().and_then(|s| s.parse::<i64>().ok()) {
                    // AP TX = Client Download
                    c.down_bytes = v;
                }
            } else if let Some(rest) = line.strip_prefix("rx bytes:") {
                if let Some(v) = rest.split_whitespace().next().and_then(|s| s.parse::<i64>().ok()) {
                    // AP RX = Client Upload
                    c.up_bytes = v;
                }
            } else if let Some(rest) = line.strip_prefix("tx bitrate:") {
                let mut parts = rest.split_whitespace();
                if let (Some(num), Some(unit)) = (parts.next(), parts.next()) {
                    c.bitrate = format!("{} {}", num, unit);
                }
            }
        }
        if let Some(c) = cur {
            clients.push(c);
        }
    }

    clients.sort_by(|a, b| b.connected_sec.cmp(&a.connected_sec).then_with(|| a.mac.cmp(&b.mac)));

    let clients_json: Vec<Json> = clients
        .into_iter()
        .map(|c| {
            Json::obj(vec![
                ("mac", Json::Str(c.mac)),
                ("name", Json::Str(c.name)),
                ("ip", Json::Str(c.ip)),
                ("signalDbm", Json::Int(c.signal_dbm)),
                ("signalPct", Json::Int(c.signal_pct)),
                ("connectedSec", Json::Int(c.connected_sec)),
                ("downBytes", Json::Int(c.down_bytes)),
                ("upBytes", Json::Int(c.up_bytes)),
                ("bitrate", Json::Str(c.bitrate)),
            ])
        })
        .collect();

    let out = Json::obj(vec![
        ("active", Json::Bool(active)),
        ("ssid", Json::Str(ssid)),
        ("band", Json::Str(band)),
        ("channel", Json::Int(channel)),
        ("freq", Json::Int(freq)),
        ("ip", Json::Str(ip_addr)),
        ("upstreamType", Json::Str(upstream_type)),
        ("upstreamName", Json::Str(upstream_name)),
        (
            "autoOffActive",
            Json::Bool(Path::new("/run/metro-hotspot/watchdog.pid").is_file()),
        ),
        ("clients", Json::Array(clients_json)),
    ]);
    println!("{}", out.to_string_compact());
}

fn escape_wifi_qr(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '\\' | ';' | ',' | ':' | '"' => {
                out.push('\\');
                out.push(ch);
            }
            _ => out.push(ch),
        }
    }
    out
}

fn cmd_qr() {
    let stdin = io::stdin();
    let mut lines = stdin.lock().lines();
    let ssid = lines
        .next()
        .and_then(|r| r.ok())
        .unwrap_or_default()
        .trim_end_matches(&['\r', '\n'][..])
        .to_string();
    let pw = lines
        .next()
        .and_then(|r| r.ok())
        .unwrap_or_default()
        .trim_end_matches(&['\r', '\n'][..])
        .to_string();
    if ssid.is_empty() {
        std::process::exit(1);
    }
    let payload = format!(
        "WIFI:T:WPA;S:{};P:{};H:false;;",
        escape_wifi_qr(&ssid),
        escape_wifi_qr(&pw)
    );
    let res = sys::run_cmd_bytes(
        "qrencode",
        &["-t", "PNG", "-s", "8", "-m", "4", "-l", "M", "-o", "-"],
        Some(payload.as_bytes()),
        4000,
    );
    if res.code == 0 && !res.stdout.is_empty() {
        let mut out = io::stdout().lock();
        let _ = write!(
            out,
            "data:image/png;base64,{}",
            http_tls::base64_encode(&res.stdout)
        );
    } else {
        std::process::exit(1);
    }
}

fn cmd_tailscale_fqdn() {
    let res = sys::run_cmd("tailscale", &["status", "--json"], None, 4000);
    if res.code != 0 || res.stdout.trim().is_empty() {
        return;
    }
    if let Ok(parsed) = json::parse(&res.stdout) {
        if let Some(dns) = parsed
            .get("Self")
            .and_then(|s| s.get("DNSName"))
            .and_then(|d| d.as_str())
        {
            let clean = dns.trim().trim_end_matches('.');
            if !clean.is_empty() {
                println!("{}", clean);
            }
        }
    }
}

pub fn run(args: &[String]) {
    let cmd = args.first().map(|s| s.as_str()).unwrap_or("info");
    match cmd {
        "info" => cmd_info(),
        "qr" => cmd_qr(),
        "tailscale-fqdn" => cmd_tailscale_fqdn(),
        _ => {
            eprintln!("Usage: metro-core hotspot-helper <info|qr|tailscale-fqdn>");
            std::process::exit(1);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_escape_wifi_qr_and_parsers() {
        assert_eq!(escape_wifi_qr(r#"a;b,c:d"e\f"#), r#"a\;b\,c\:d\"e\\f"#);
        assert_eq!(
            parse_iw_channel("  channel 36 (5180 MHz), width: 80 MHz"),
            Some((36, 5180))
        );
        assert_eq!(
            parse_ipv4_from_ip_addr("4: ap0    inet 10.42.0.1/24 brd 10.42.0.255 scope global ap0"),
            Some("10.42.0.1".to_string())
        );
        assert_eq!(
            parse_default_route_dev("default via 192.168.1.1 dev wlan0 proto dhcp"),
            Some("wlan0".to_string())
        );
        assert!(is_mac17("aa:bb:cc:dd:ee:ff"));
        assert!(!is_mac17("not-a-mac"));
    }
}
