#!/usr/bin/env python3
import datetime
import json
import subprocess
import sys
import urllib.parse
import urllib.request

UA = {"User-Agent": "CachyOS-Metro-Weather/1.0"}


def fetch_json(url, data=None, timeout=8):
    headers = dict(UA)
    body = None
    if data is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(data).encode("utf-8")
    req = urllib.request.Request(url, data=body, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def wmo_to_text(code):
    mapping = {
        0: "Clear Sky",
        1: "Mainly Clear",
        2: "Partly Cloudy",
        3: "Overcast",
        45: "Fog",
        48: "Depositing Rime Fog",
        51: "Light Drizzle",
        53: "Moderate Drizzle",
        55: "Dense Drizzle",
        56: "Freezing Drizzle",
        57: "Dense Freezing Drizzle",
        61: "Light Rain",
        63: "Moderate Rain",
        65: "Heavy Rain",
        66: "Freezing Rain",
        67: "Heavy Freezing Rain",
        71: "Light Snow",
        73: "Moderate Snow",
        75: "Heavy Snow",
        77: "Snow Grains",
        80: "Light Rain Showers",
        81: "Rain Showers",
        82: "Violent Rain Showers",
        85: "Snow Showers",
        86: "Heavy Snow Showers",
        95: "Thunderstorm",
        96: "Thunderstorm + Hail",
        99: "Severe Thunderstorm",
    }
    return mapping.get(int(code), "Partly Cloudy")


def resolve_auto_location():
    lat = lon = None
    city = ""
    try:
        out = subprocess.check_output(
            ["nmcli", "-t", "-f", "BSSID,SIGNAL", "dev", "wifi"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=4,
        )
        aps = []
        for line in out.splitlines()[:12]:
            clean = line.replace("\\:", ":")
            parts = clean.rsplit(":", 1)
            if len(parts) == 2 and len(parts[0]) == 17:
                aps.append({"macAddress": parts[0].lower()})
        if aps:
            loc = fetch_json(
                "https://api.beacondb.net/v1/geolocate",
                data={"wifiAccessPoints": aps},
                timeout=8,
            )
            lobj = loc.get("location") or {}
            lat, lon = lobj.get("lat"), lobj.get("lng")
    except Exception:
        pass

    if lat is None or lon is None:
        try:
            ipd = fetch_json("https://ipwho.is/", timeout=6)
            if ipd.get("success") is True:
                lat, lon = ipd.get("latitude"), ipd.get("longitude")
                city = ipd.get("city") or ""
        except Exception:
            pass

    if lat is None or lon is None:
        try:
            ipd2 = fetch_json("https://ipapi.co/json/", timeout=6)
            if ipd2.get("latitude") is not None and ipd2.get("longitude") is not None:
                lat, lon = ipd2.get("latitude"), ipd2.get("longitude")
                city = ipd2.get("city") or ""
        except Exception:
            pass

    if lat is not None and lon is not None and not city:
        try:
            rev = fetch_json(
                f"https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={lat}&longitude={lon}&localityLanguage=en",
                timeout=6,
            )
            city = rev.get("city") or rev.get("locality") or rev.get("principalSubdivision") or ""
        except Exception:
            pass

    return lat, lon, city or "Local"


def resolve_city(name):
    q = urllib.parse.quote(name)
    res = fetch_json(
        f"https://geocoding-api.open-meteo.com/v1/search?name={q}&count=1&language=en&format=json",
        timeout=8,
    )
    items = res.get("results") or []
    if not items:
        return None, None, name
    it = items[0]
    return it.get("latitude"), it.get("longitude"), it.get("name") or name


def main():
    manual_city = sys.argv[1].strip() if len(sys.argv) > 1 else ""
    if manual_city:
        lat, lon, city = resolve_city(manual_city)
    else:
        lat, lon, city = resolve_auto_location()

    if lat is None or lon is None:
        print(json.dumps({"ok": False}))
        return

    wx = fetch_json(
        f"https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}"
        "&current=temperature_2m,weather_code,is_day"
        "&daily=weather_code,temperature_2m_max,temperature_2m_min"
        "&timezone=auto&forecast_days=3",
        timeout=8,
    )

    cur = wx.get("current") or {}
    temp = round(float(cur.get("temperature_2m", 0)))
    wmo_code = int(cur.get("weather_code", 2))
    is_day = int(cur.get("is_day", 1)) == 1
    cond = wmo_to_text(wmo_code)

    daily = wx.get("daily") or {}
    times = daily.get("time") or []
    tmax = daily.get("temperature_2m_max") or []
    tmin = daily.get("temperature_2m_min") or []

    forecast = []
    for i in range(min(3, len(times), len(tmax), len(tmin))):
        avg_t = round((float(tmax[i]) + float(tmin[i])) / 2.0)
        if i == 0:
            label = "Today"
        elif i == 1:
            label = "Tomorrow"
        else:
            dt = datetime.date.fromisoformat(times[i])
            label = dt.strftime("%a")
        forecast.append({"day": label, "temp": f"{avg_t}°"})

    print(
        json.dumps(
            {
                "ok": True,
                "city": city,
                "temp": f"{temp}°",
                "condition": cond,
                "wmoCode": wmo_code,
                "isDay": is_day,
                "forecast": forecast,
            },
            ensure_ascii=False,
        )
    )


if __name__ == "__main__":
    try:
        main()
    except Exception:
        print(json.dumps({"ok": False}))
