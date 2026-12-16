"""Stand-in for the ESP32 during demos: posts a simulated reading every 5 s.

It uses the same endpoint, key and payload as the firmware, and applies the
firmware's brightness rules, so the app behaves exactly as it will with the
real pole. Every reading is sent with "simulated": true, so the app labels it
and supabase/clear_demo.sql removes it.

    python tools/simulate_pole.py            # until Ctrl+C
    python tools/simulate_pole.py --night    # force night, to show dimming

Reads SUPABASE_URL, SUPABASE_KEY, DEVICE_ID and DEVICE_KEY from
smart_street_light/secrets.h. Standard library only.
"""

import argparse
import json
import random
import re
import time
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

SECRETS = Path(__file__).resolve().parent.parent / "smart_street_light" / "secrets.h"
MYT = timezone(timedelta(hours=8))

# Chance a lane has a vehicle in it, by hour (same profile as seed_demo.sql)
TRAFFIC = [0.08, 0.05, 0.04, 0.04, 0.06, 0.15, 0.35, 0.60, 0.55, 0.40, 0.35, 0.35,
           0.40, 0.40, 0.35, 0.40, 0.50, 0.65, 0.60, 0.50, 0.40, 0.30, 0.20, 0.12]
LEVELS = [30, 60, 80, 100]
NIGHT_MODES = ["NIGHT - LOW TRAFFIC", "NIGHT - MEDIUM TRAFFIC",
               "NIGHT - HIGH TRAFFIC", "NIGHT - VERY HIGH TRAFFIC"]


def secrets() -> dict:
    text = SECRETS.read_text(encoding="utf-8")
    return dict(re.findall(r'#define\s+(\w+)\s+"([^"]*)"', text))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--night", action="store_true", help="always dark")
    ap.add_argument("--rain", action="store_true", help="always raining")
    ap.add_argument("--interval", type=float, default=5.0)
    args = ap.parse_args()

    s = secrets()
    url = s["SUPABASE_URL"] + "/rest/v1/rpc/ingest_reading"
    headers = {"apikey": s["SUPABASE_KEY"], "Content-Type": "application/json"}

    start = time.monotonic()
    counts = [0, 0, 0]
    was_active = [False, False, False]
    energy = [0.0, 0.0, 0.0, 0.0]
    last = time.monotonic()

    print(f"Posting to {url} every {args.interval:g} s as {s['DEVICE_ID']}. Ctrl+C to stop.")
    while True:
        now = datetime.now(MYT)
        hf = now.hour + now.minute / 60
        night = args.night or hf >= 19.33 or hf < 7.17
        rain = args.rain
        p = TRAFFIC[now.hour] * (0.7 if now.isoweekday() >= 6 else 1.0)

        active = [random.random() < p for _ in range(3)]
        for i, a in enumerate(active):
            if a and not was_active[i]:
                counts[i] += 1
        was_active = active
        busy = sum(active)

        if not night and not rain:
            bright, mode = 0, "DAY - NO RAIN"
        elif rain:
            bright, mode = 100, "DAY + RAIN" if not night else "NIGHT + RAIN"
        else:
            bright, mode = LEVELS[busy], NIGHT_MODES[busy]

        settings = [bright, bright, bright, 100 if night else 0]
        t = time.monotonic()
        dt, last = t - last, t
        lamps = []
        for i, setting in enumerate(settings):
            v = 3.29 + random.uniform(-0.01, 0.01)
            ma = 0.0 if setting == 0 else max(0.0, 2.5 * setting / 100 + random.uniform(-0.03, 0.03))
            energy[i] += v * ma * dt / 3.6e6
            lamps.append({
                "name": ["Lamp 1", "Lamp 2", "Lamp 3", "Lamp B"][i],
                "setting": setting, "current_ma": round(ma, 3), "voltage_v": round(v, 3),
                "power_mw": round(v * ma, 3), "energy_wh": round(energy[i], 6),
                "fault": "OK", "glitches": 0,
            })

        payload = {
            "p_device_id": s["DEVICE_ID"],
            "p_key": s["DEVICE_KEY"],
            "p": {
                "simulated": True,
                "uptime_s": int(t - start),
                "mode": mode, "is_night": night, "is_raining": rain,
                "rain_level": random.randint(1300, 1700) if rain else random.randint(3950, 4070),
                "brightness": bright,
                "smart_wh": round(sum(energy[:3]), 6),
                "conventional_wh": round(energy[3] * 3, 6),
                "lanes": [{"distance_cm": random.randint(8, 18) if a else -1, "active": a, "count": c}
                          for a, c in zip(active, counts)],
                "lamps": lamps,
            },
        }
        req = urllib.request.Request(url, json.dumps(payload).encode(), headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                status = r.status
        except urllib.error.HTTPError as e:
            status = f"{e.code} {e.read().decode(errors='replace')}"
        except OSError as e:
            status = f"network error: {e}"
            if "CERTIFICATE_VERIFY_FAILED" in str(e):
                status += ("\n  This Python has no CA bundle. Point it at one, e.g. Git's:\n"
                           '  SSL_CERT_FILE="C:/Program Files/Git/mingw64/etc/ssl/certs/ca-bundle.crt" '
                           "python tools/simulate_pole.py")
        print(f"{now:%H:%M:%S}  {mode:<26} {bright:>3}%  lanes {''.join('#' if a else '.' for a in active)}  -> {status}")
        time.sleep(args.interval)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
