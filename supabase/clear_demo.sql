-- Removes everything seed_demo.sql (or tools/simulate_pole.py) created.
-- Real data from the ESP32 is never marked simulated, so it is kept.
delete from public.events     where simulated;
delete from public.readings   where simulated;
delete from public.lamp_daily where simulated;
