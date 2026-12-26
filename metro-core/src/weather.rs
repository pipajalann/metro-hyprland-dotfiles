use crate::json::{self, Json};
use crate::sys;

fn fetch_json(url: &str, post_json: Option<&str>, timeout_s: u64) -> Option<Json> {
    let ts = timeout_s.to_string();
    let res = if let Some(body) = post_json {
        sys::run_cmd(
            "curl",
            &[
                "-fsSL",
                "--max-time",
                &ts,
                "-A",
                "CachyOS-Metro-Weather/1.0",
                "-H",
                "Content-Type: application/json",
                "-X",
                "POST",
                "--data-binary",
                "@-",
                url,
            ],
            Some(body.as_bytes()),
            (timeout_s + 2) * 1000,
        )
    } else {
        sys::run_cmd(
            "curl",
            &[
                "-fsSL",
                "--max-time",
                &ts,
                "-A",
                "CachyOS-Metro-Weather/1.0",
                url,
            ],
            None,
            (timeout_s + 2) * 1000,
        )
    };
    if res.code != 0 || res.stdout.trim().is_empty() {
        return None;
    }
    json::parse(&res.stdout).ok()
}

fn url_encode(s: &str) -> String {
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

fn wmo_to_text(code: i64) -> &'static str {
    match code {
        0 => "Clear Sky",
        1 => "Mainly Clear",
        2 => "Partly Cloudy",
        3 => "Overcast",
        45 => "Fog",
        48 => "Depositing Rime Fog",
        51 => "Light Drizzle",
        53 => "Moderate Drizzle",
        55 => "Dense Drizzle",
        56 => "Freezing Drizzle",
        57 => "Dense Freezing Drizzle",
        61 => "Light Rain",
        63 => "Moderate Rain",
        65 => "Heavy Rain",
        66 => "Freezing Rain",
        67 => "Heavy Freezing Rain",
        71 => "Light Snow",
        73 => "Moderate Snow",
        75 => "Heavy Snow",
        77 => "Snow Grains",
        80 => "Light Rain Showers",
        81 => "Rain Showers",
        82 => "Violent Rain Showers",
        85 => "Snow Showers",
        86 => "Heavy Snow Showers",
        95 => "Thunderstorm",
        96 => "Thunderstorm + Hail",
        99 => "Severe Thunderstorm",
        _ => "Partly Cloudy",
    }
}

fn iso_weekday_short(date_str: &str) -> &'static str {
    // Sakamoto's algorithm for YYYY-MM-DD -> Sun..Sat
    let parts: Vec<&str> = date_str.split('-').collect();
    if parts.len() != 3 {
        return "Day";
    }
    let (y, m, d) = match (
        parts[0].parse::<i32>(),
        parts[1].parse::<i32>(),
        parts[2].parse::<i32>(),
    ) {
        (Ok(y), Ok(m), Ok(d)) if (1..=12).contains(&m) && (1..=31).contains(&d) => (y, m, d),
        _ => return "Day",
    };
    const T: [i32; 12] = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4];
    let yy = if m < 3 { y - 1 } else { y };
    let dow = (yy + yy / 4 - yy / 100 + yy / 400 + T[(m - 1) as usize] + d).rem_euclid(7);
    match dow {
        0 => "Sun",
        1 => "Mon",
        2 => "Tue",
        3 => "Wed",
        4 => "Thu",
        5 => "Fri",
        _ => "Sat",
    }
}

fn resolve_auto_location() -> (Option<f64>, Option<f64>, String) {
    let mut lat: Option<f64> = None;
    let mut lon: Option<f64> = None;
    let mut city = String::new();

    let nm = sys::run_cmd("nmcli", &["-t", "-f", "BSSID,SIGNAL", "dev", "wifi"], None, 4000);
    if nm.code == 0 {
        let mut aps = Vec::new();
        for line in nm.stdout.lines().take(12) {
            let clean = line.replace("\\:", ":");
            if let Some((bssid, _)) = clean.rsplit_once(':') {
                if bssid.len() == 17 {
                    aps.push(Json::obj(vec![("macAddress", Json::Str(bssid.to_lowercase()))]));
                }
            }
        }
        if !aps.is_empty() {
            let payload = Json::obj(vec![("wifiAccessPoints", Json::Array(aps))]).to_string_compact();
            if let Some(loc) = fetch_json("https://api.beacondb.net/v1/geolocate", Some(&payload), 8)
            {
                if let Some(lobj) = loc.get("location") {
                    lat = lobj.get("lat").and_then(|v| v.as_f64());
                    lon = lobj.get("lng").and_then(|v| v.as_f64());
                }
            }
        }
    }

    if lat.is_none() || lon.is_none() {
        if let Some(ipd) = fetch_json("https://ipwho.is/", None, 6) {
            if ipd.get("success").and_then(|v| v.as_bool()) == Some(true) {
                lat = ipd.get("latitude").and_then(|v| v.as_f64());
                lon = ipd.get("longitude").and_then(|v| v.as_f64());
                city = ipd
                    .get("city")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
            }
        }
    }

    if lat.is_none() || lon.is_none() {
        if let Some(ipd2) = fetch_json("https://ipapi.co/json/", None, 6) {
            let la = ipd2.get("latitude").and_then(|v| v.as_f64());
            let lo = ipd2.get("longitude").and_then(|v| v.as_f64());
            if la.is_some() && lo.is_some() {
                lat = la;
                lon = lo;
                city = ipd2
                    .get("city")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
            }
        }
    }

    if let (Some(la), Some(lo)) = (lat, lon) {
        if city.is_empty() {
            let url = format!(
                "https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={}&longitude={}&localityLanguage=en",
                la, lo
            );
            if let Some(rev) = fetch_json(&url, None, 6) {
                city = rev
                    .get("city")
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
                    .or_else(|| rev.get("locality").and_then(|v| v.as_str()).filter(|s| !s.is_empty()))
                    .or_else(|| {
                        rev.get("principalSubdivision")
                            .and_then(|v| v.as_str())
                            .filter(|s| !s.is_empty())
                    })
                    .unwrap_or("")
                    .to_string();
            }
        }
    }

    if city.is_empty() {
        city = "Local".to_string();
    }
    (lat, lon, city)
}

fn resolve_city(name: &str) -> (Option<f64>, Option<f64>, String) {
    let url = format!(
        "https://geocoding-api.open-meteo.com/v1/search?name={}&count=1&language=en&format=json",
        url_encode(name)
    );
    if let Some(res) = fetch_json(&url, None, 8) {
        if let Some(first) = res
            .get("results")
            .and_then(|v| v.as_array())
            .and_then(|a| a.first())
        {
            let lat = first.get("latitude").and_then(|v| v.as_f64());
            let lon = first.get("longitude").and_then(|v| v.as_f64());
            let nm = first
                .get("name")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .unwrap_or(name)
                .to_string();
            return (lat, lon, nm);
        }
    }
    (None, None, name.to_string())
}

pub fn run(args: &[String]) {
    let manual_city = args.first().map(|s| s.trim()).unwrap_or("");
    let (lat, lon, city) = if !manual_city.is_empty() {
        resolve_city(manual_city)
    } else {
        resolve_auto_location()
    };

    let (lat, lon) = match (lat, lon) {
        (Some(a), Some(b)) => (a, b),
        _ => {
            json::emit(&Json::obj(vec![("ok", Json::Bool(false))]));
            return;
        }
    };

    let url = format!(
        "https://api.open-meteo.com/v1/forecast?latitude={}&longitude={}&current=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=3",
        lat, lon
    );
    let wx = match fetch_json(&url, None, 8) {
        Some(v) => v,
        None => {
            json::emit(&Json::obj(vec![("ok", Json::Bool(false))]));
            return;
        }
    };

    let cur = wx.get("current");
    let temp = cur
        .and_then(|c| c.get("temperature_2m"))
        .and_then(|v| v.as_f64())
        .unwrap_or(0.0)
        .round() as i64;
    let wmo_code = cur
        .and_then(|c| c.get("weather_code"))
        .and_then(|v| v.as_i64())
        .unwrap_or(2);
    let is_day = cur
        .and_then(|c| c.get("is_day"))
        .and_then(|v| v.as_i64())
        .unwrap_or(1)
        == 1;
    let cond = wmo_to_text(wmo_code);

    let daily = wx.get("daily");
    let times = daily
        .and_then(|d| d.get("time"))
        .and_then(|v| v.as_array())
        .unwrap_or(&[]);
    let tmax = daily
        .and_then(|d| d.get("temperature_2m_max"))
        .and_then(|v| v.as_array())
        .unwrap_or(&[]);
    let tmin = daily
        .and_then(|d| d.get("temperature_2m_min"))
        .and_then(|v| v.as_array())
        .unwrap_or(&[]);

    let n = times.len().min(tmax.len()).min(tmin.len()).min(3);
    let mut forecast = Vec::with_capacity(n);
    for i in 0..n {
        let hi = tmax[i].as_f64().unwrap_or(0.0);
        let lo = tmin[i].as_f64().unwrap_or(0.0);
        let avg_t = ((hi + lo) / 2.0).round() as i64;
        let label = if i == 0 {
            "Today"
        } else if i == 1 {
            "Tomorrow"
        } else {
            iso_weekday_short(times[i].as_str().unwrap_or(""))
        };
        forecast.push(Json::obj(vec![
            ("day", Json::Str(label.to_string())),
            ("temp", Json::Str(format!("{}°", avg_t))),
        ]));
    }

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("city", Json::Str(city)),
        ("temp", Json::Str(format!("{}°", temp))),
        ("condition", Json::Str(cond.to_string())),
        ("wmoCode", Json::Int(wmo_code)),
        ("isDay", Json::Bool(is_day)),
        ("forecast", Json::Array(forecast)),
    ]));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_iso_weekday_short() {
        assert_eq!(iso_weekday_short("2026-12-26"), "Sat");
        assert_eq!(iso_weekday_short("2026-12-28"), "Mon");
        assert_eq!(iso_weekday_short("2026-01-01"), "Thu");
    }
}
