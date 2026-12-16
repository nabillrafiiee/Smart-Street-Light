-- Demo data for pole-01. Every row is marked simulated = true.
-- Remove it all with supabase/clear_demo.sql.
--
-- Nothing here is tuned to a result. It replays the firmware's own rules
-- (smart_street_light.ino, "Decide brightness") over modelled conditions:
--   * dark from 19:20 to 07:10 (Malaysia, close to the equator, little seasonal change)
--   * afternoon storms on ~45% of days, occasional showers at other times
--   * traffic: per-lane occupancy by hour of day, lighter at weekends
--   * LED current scales with the PWM setting, 2.5 mA at 100% (bench value)
-- The lamp wear figures follow from how hard each lamp is driven.

select setseed(0.42);

-- Hourly profile: chance that a lane has a vehicle in it (weekday)
create temporary table traffic_profile as
select h, p from unnest(array[
  0.08, 0.05, 0.04, 0.04, 0.06, 0.15, 0.35, 0.60, 0.55, 0.40, 0.35, 0.35,
  0.40, 0.40, 0.35, 0.40, 0.50, 0.65, 0.60, 0.50, 0.40, 0.30, 0.20, 0.12
]) with ordinality as t(p, h1), lateral (select (h1 - 1)::int as h) x;

-- ===================================================================
-- 1. 180 days of lamp wear, from an hour-by-hour model
-- ===================================================================
with days as (
  select d::date as day,
         extract(isodow from d) as dow,
         random() < 0.45 as storm_day
  from generate_series((now() at time zone 'Asia/Kuala_Lumpur')::date - 180,
                       (now() at time zone 'Asia/Kuala_Lumpur')::date - 3,
                       interval '1 day') d
),
hours as (
  select days.day,
         -- fraction of the hour that is dark
         case when tp.h between 20 and 23 or tp.h between 0 and 6 then 1.0
              when tp.h = 19 then 0.67
              when tp.h = 7 then 0.17
              else 0.0 end as dark,
         -- fraction of the hour that it rains
         case when days.storm_day and tp.h between 15 and 17 then 0.6 + random() * 0.4
              when random() < 0.02 then random()
              else 0.0 end as rain,
         least(0.95, tp.p * case when days.dow >= 6 then 0.7 else 1.0 end * (0.85 + random() * 0.3)) as p
  from days cross join traffic_profile tp
),
levels as (
  select hours.*,
         -- expected smart setting at night with no rain: 0..3 busy lanes -> 30/60/80/100 %
         30 * (1 - p) ^ 3 + 60 * 3 * p * (1 - p) ^ 2 + 80 * 3 * p ^ 2 * (1 - p) + 100 * p ^ 3 as night_level
  from hours
),
per_day as (
  select day,
         sum(rain + (1 - rain) * dark)                         as smart_on_h,
         sum((rain * 100 + (1 - rain) * dark * night_level) / 100.0) as smart_full_h,
         sum(dark)                                             as conv_on_h   -- Lamp B: full whenever dark
  from levels
  group by day
)
insert into public.lamp_daily
  (device_id, day, lamp_index, lamp, on_hours, full_power_hours, energy_wh, simulated)
select 'pole-01', day, v.i, v.name,
       on_h, full_h,
       full_h * 8.2 / 1000.0,           -- 8.2 mW at full power
       true
from per_day
cross join lateral (values (0, 'Lamp 1'), (1, 'Lamp 2'), (2, 'Lamp 3'), (3, 'Lamp B')) as v(i, name)
cross join lateral (
  select case when v.i = 3 then conv_on_h else smart_on_h end as on_h,
         case when v.i = 3 then conv_on_h
              else smart_full_h * (1 + (random() - 0.5) * 0.02) end as full_h
) x;

-- ===================================================================
-- 2. The last 72 hours as full readings, every 10 s
-- ===================================================================
with base as (
  select ts, (ts at time zone 'Asia/Kuala_Lumpur') as lt
  from generate_series(date_trunc('second', now()) - interval '72 hours',
                       now() - interval '5 seconds',
                       interval '10 seconds') ts
),
f as (
  select ts, lt,
         extract(hour from lt)::int as h,
         extract(hour from lt) + extract(minute from lt) / 60.0 as hf,
         extract(isodow from lt) as dow,
         lt::date - (now() at time zone 'Asia/Kuala_Lumpur')::date as dd   -- 0 = today, -1 = yesterday
  from base
),
g as (
  select f.*,
         (hf >= 19.33 or hf < 7.17) as dark,
         ((dd = -3 and hf >= 17.0 and hf < 18.0) or
          (dd = -2 and hf >= 16.0 and hf < 17.5) or
          (dd = -1 and hf >= 21.5 and hf < 22.75)) as rain,
         tp.p * case when dow >= 6 then 0.7 else 1.0 end as p,
         -- a loose connector on Lamp 2 for ~18 minutes, early yesterday
         (dd = -1 and hf >= 2.65 and hf < 2.95) as lamp2_fault
  from f join traffic_profile tp on tp.h = f.h
),
lanes as (
  select g.*, random() < p as a1, random() < p as a2, random() < p as a3 from g
),
arrivals as (
  select lanes.*,
         (a1 and not coalesce(lag(a1) over w, false))::int as n1,
         (a2 and not coalesce(lag(a2) over w, false))::int as n2,
         (a3 and not coalesce(lag(a3) over w, false))::int as n3
  from lanes window w as (order by ts)
),
counted as (
  select arrivals.*,
         sum(n1) over w as c1, sum(n2) over w as c2, sum(n3) over w as c3,
         (extract(epoch from ts - min(ts) over ()))::int + 20 as uptime,
         a1::int + a2::int + a3::int as busy
  from arrivals window w as (order by ts)
),
decided as (
  select counted.*,
         case when not dark and not rain then 0
              when rain then 100
              else (array[30, 60, 80, 100])[busy + 1] end as bright,
         case when not dark and not rain then 'DAY - NO RAIN'
              when not dark and rain then 'DAY + RAIN'
              when rain then 'NIGHT + RAIN'
              else (array['NIGHT - LOW TRAFFIC', 'NIGHT - MEDIUM TRAFFIC',
                          'NIGHT - HIGH TRAFFIC', 'NIGHT - VERY HIGH TRAFFIC'])[busy + 1] end as mode
  from counted
),
measured as (
  select decided.*,
         3.29 + (random() - 0.5) * 0.02 as v,
         greatest(0, 2.5 * bright / 100.0 + (random() - 0.5) * 0.06) * (bright > 0)::int as i1,
         case when lamp2_fault then 0.02
              else greatest(0, 2.5 * bright / 100.0 + (random() - 0.5) * 0.06) * (bright > 0)::int end as i2,
         greatest(0, 2.5 * bright / 100.0 + (random() - 0.5) * 0.06) * (bright > 0)::int as i3,
         case when dark then 2.51 + (random() - 0.5) * 0.04 else 0.0 end as ib
  from decided
),
energy as (
  select measured.*,
         sum(i1 * v * 10) over w / 3.6e6 as e1,   -- mW x s -> Wh
         sum(i2 * v * 10) over w / 3.6e6 as e2,
         sum(i3 * v * 10) over w / 3.6e6 as e3,
         sum(ib * v * 10) over w / 3.6e6 as eb
  from measured window w as (order by ts)
)
insert into public.readings
  (device_id, created_at, uptime_s, mode, is_night, is_raining, rain_level, brightness,
   lanes, lamps, smart_wh, conventional_wh, simulated)
select 'pole-01', ts, uptime, mode, dark, rain,
       case when rain then 1300 + (random() * 400)::int else 3950 + (random() * 120)::int end,
       bright,
       jsonb_build_array(
         jsonb_build_object('distance_cm', case when a1 then 8 + (random() * 10)::int else -1 end, 'active', a1, 'count', c1),
         jsonb_build_object('distance_cm', case when a2 then 8 + (random() * 10)::int else -1 end, 'active', a2, 'count', c2),
         jsonb_build_object('distance_cm', case when a3 then 8 + (random() * 10)::int else -1 end, 'active', a3, 'count', c3)
       ),
       jsonb_build_array(
         jsonb_build_object('name', 'Lamp 1', 'setting', bright, 'current_ma', round(i1::numeric, 3), 'voltage_v', round(v::numeric, 3),
                            'power_mw', round((i1 * v)::numeric, 3), 'energy_wh', round(e1::numeric, 6), 'fault', 'OK', 'glitches', 0),
         jsonb_build_object('name', 'Lamp 2', 'setting', bright, 'current_ma', round(i2::numeric, 3), 'voltage_v', round(v::numeric, 3),
                            'power_mw', round((i2 * v)::numeric, 3), 'energy_wh', round(e2::numeric, 6),
                            'fault', case when lamp2_fault then 'NO_CURRENT' else 'OK' end, 'glitches', 0),
         jsonb_build_object('name', 'Lamp 3', 'setting', bright, 'current_ma', round(i3::numeric, 3), 'voltage_v', round(v::numeric, 3),
                            'power_mw', round((i3 * v)::numeric, 3), 'energy_wh', round(e3::numeric, 6), 'fault', 'OK', 'glitches', 0),
         jsonb_build_object('name', 'Lamp B', 'setting', case when dark then 100 else 0 end, 'current_ma', round(ib::numeric, 3),
                            'voltage_v', round(v::numeric, 3), 'power_mw', round((ib * v)::numeric, 3),
                            'energy_wh', round(eb::numeric, 6), 'fault', 'OK', 'glitches', 0)
       ),
       e1 + e2 + e3,
       eb * 3,
       true
from energy;

-- Events that match the readings above
insert into public.events (device_id, created_at, kind, lamp, detail, simulated)
select 'pole-01', min(created_at), 'boot', null, 'Controller started', true
from public.readings where device_id = 'pole-01' and simulated;

insert into public.events (device_id, created_at, kind, lamp, detail, simulated)
select 'pole-01', min(created_at), 'fault', 'Lamp 2', 'NO_CURRENT', true
from public.readings where device_id = 'pole-01' and simulated and lamps -> 1 ->> 'fault' = 'NO_CURRENT';

insert into public.events (device_id, created_at, kind, lamp, detail, simulated)
select 'pole-01', min(created_at), 'recovered', 'Lamp 2', 'NO_CURRENT', true
from public.readings
where device_id = 'pole-01' and simulated and lamps -> 1 ->> 'fault' = 'OK'
  and created_at > (select max(created_at) from public.readings
                    where device_id = 'pole-01' and lamps -> 1 ->> 'fault' = 'NO_CURRENT');

-- The two full days inside the 72-hour window: roll up from the readings,
-- exactly as the nightly job will for real data.
select private.rollup_lamp_daily((now() at time zone 'Asia/Kuala_Lumpur')::date - 2);
select private.rollup_lamp_daily((now() at time zone 'Asia/Kuala_Lumpur')::date - 1);

drop table traffic_profile;
