# Smart Street Light

Adaptive street lighting prototype (ESP32) with a Flutter app for monitoring it live.

```
ESP32 ──every 5 s──▶ Supabase (rpc ingest_reading) ──Realtime──▶ Flutter app
```

| Folder | What it is |
| --- | --- |
| `smart_street_light/` | ESP32 firmware (Arduino). Dims 3 smart lamps by traffic, rain and daylight, measures every lamp with an INA219 and uploads a snapshot to Supabase. |
| `supabase/migrations/` | Database: `devices`, `readings`, `events`, the `ingest_reading` and `reading_history` functions, and row level security. |
| `lib/` | Flutter app: Live, History, Maintenance and Alerts tabs. |
| `tools/simulate_pole.py` | Stand-in for the ESP32 during demos. |

## Database

Apply `supabase/migrations/20261216000000_init.sql` to a Supabase project (SQL editor, or `supabase db push`).

- The app can only **read**. Nothing can be inserted through the API directly.
- The ESP32 writes through `ingest_reading`, which checks the device key against a SHA-256 hash in `private.device_keys`.
- `events` gets a row whenever a lamp goes into or out of a fault, and when the controller restarts.
- Raw readings older than 3 days are deleted every hour by a `pg_cron` job.
- Every night at 00:10 (Malaysia time) the day's readings are rolled up into `lamp_daily`: hours on and
  full-power-equivalent hours per lamp. This is what the Maintenance tab uses.

### Demo data

`supabase/seed_demo.sql` fills the database with 180 days of lamp wear and the last 72 hours of readings.
It replays the firmware's own brightness rules over modelled darkness, rain and traffic; nothing is set to
a target result. Every row is marked `simulated = true` and the app shows a **Simulated data** label.
Remove it with `supabase/clear_demo.sql` (real ESP32 data is kept).

For a live demo without the board, `python tools/simulate_pole.py` posts a simulated reading every 5 s
through the same endpoint as the firmware (`--night` / `--rain` to force conditions).
If Python reports `CERTIFICATE_VERIFY_FAILED`, set `SSL_CERT_FILE` to a CA bundle such as
`C:/Program Files/Git/mingw64/etc/ssl/certs/ca-bundle.crt`.

## Firmware

1. Copy `smart_street_light/secrets.example.h` to `secrets.h` and fill in WiFi, the Supabase URL, the publishable key and the device key. `secrets.h` is git-ignored.
2. Board: **DOIT ESP32 DEVKIT V1**. Library: **Adafruit INA219**.
3. Upload, open the Serial monitor at 115200, and check for `Supabase : last HTTP 204`.

Uploading runs in its own FreeRTOS task on core 0, so slow WiFi never delays vehicle detection or dimming.
TLS uses `setInsecure()` (no certificate check), which is fine for the prototype but should be replaced with the Supabase root CA before a real deployment.

## App

```
flutter run --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_KEY=sb_publishable_...
```

or put the two values in `lib/config.dart` as defaults. `flutter test` runs the model and screen tests.

- **Live**: smart lamp output and *why* the controller chose it, ambient/rain/traffic, each lamp's current, voltage and power, lane counts, energy saved against the conventional Lamp B baseline, and CO₂ avoided. The pole is marked offline when no reading has arrived for 20 s.
- **History**: output, power (smart vs conventional × 3) and vehicles over 1 h to 3 days, with dark periods shaded.
- **Maintenance**: expected lamp life at current use, smart vs conventional, from full-power-equivalent hours
  (10 h at 30% counts as 3 h) against a 50,000 h L70 rating (`AppConfig.ratedLifeHours`).
- **Alerts**: current lamp faults and a log of faults, recoveries and restarts.
