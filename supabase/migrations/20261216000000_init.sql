-- Smart Street Light: telemetry schema
--
-- The ESP32 calls public.ingest_reading() every few seconds with its device
-- key. The app only reads (readings, events, devices) and listens for new
-- rows over Realtime. Nothing can be written directly through the API.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

-- ---------- Devices ----------
create table public.devices (
  id         text primary key,
  name       text not null,
  location   text,
  created_at timestamptz not null default now()
);

-- Device keys live in a schema the API cannot reach. Only the hash is stored.
create table private.device_keys (
  device_id text primary key references public.devices (id) on delete cascade,
  key_hash  text not null
);

-- ---------- Readings ----------
-- lanes: [{ "distance_cm": int, "active": bool, "count": int }]       x3
-- lamps: [{ "name": text, "setting": int, "current_ma": num,
--           "voltage_v": num, "power_mw": num, "energy_wh": num,
--           "fault": "OK" | "NO_CURRENT" | "STUCK_ON" | "SENSOR_MISSING",
--           "glitches": int }]                                         x4
-- Index 3 of lamps is Lamp B, the conventional reference lamp.
create table public.readings (
  id              bigint generated always as identity primary key,
  device_id       text not null references public.devices (id) on delete cascade,
  created_at      timestamptz not null default now(),
  uptime_s        integer not null,
  mode            text not null,
  is_night        boolean not null,
  is_raining      boolean not null,
  rain_level      smallint not null,
  brightness      smallint not null,
  lanes           jsonb not null,
  lamps           jsonb not null,
  smart_wh        double precision not null,
  conventional_wh double precision not null,

  vehicles_total integer generated always as (
    coalesce((lanes -> 0 ->> 'count')::int, 0) +
    coalesce((lanes -> 1 ->> 'count')::int, 0) +
    coalesce((lanes -> 2 ->> 'count')::int, 0)
  ) stored,
  smart_power_mw double precision generated always as (
    coalesce((lamps -> 0 ->> 'power_mw')::float8, 0) +
    coalesce((lamps -> 1 ->> 'power_mw')::float8, 0) +
    coalesce((lamps -> 2 ->> 'power_mw')::float8, 0)
  ) stored,
  reference_power_mw double precision generated always as (
    coalesce((lamps -> 3 ->> 'power_mw')::float8, 0)
  ) stored
);

create index readings_device_time_idx on public.readings (device_id, created_at desc);

-- ---------- Events (faults, recoveries, restarts) ----------
create table public.events (
  id         bigint generated always as identity primary key,
  device_id  text not null references public.devices (id) on delete cascade,
  created_at timestamptz not null default now(),
  kind       text not null check (kind in ('fault', 'recovered', 'boot')),
  lamp       text,
  detail     text
);

create index events_device_time_idx on public.events (device_id, created_at desc);

-- ---------- Row level security: read-only for app clients ----------
alter table public.devices  enable row level security;
alter table public.readings enable row level security;
alter table public.events   enable row level security;

create policy "Anyone can read devices"  on public.devices  for select to anon, authenticated using (true);
create policy "Anyone can read readings" on public.readings for select to anon, authenticated using (true);
create policy "Anyone can read events"   on public.events   for select to anon, authenticated using (true);

-- ---------- Ingest: the only write path ----------
create or replace function public.ingest_reading(p_device_id text, p_key text, p jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  prev       public.readings;
  new_uptime integer := (p ->> 'uptime_s')::int;
  i          integer;
  old_fault  text;
  new_fault  text;
begin
  if not exists (
    select 1 from private.device_keys k
    where k.device_id = p_device_id
      and k.key_hash = encode(extensions.digest(p_key, 'sha256'), 'hex')
  ) then
    raise exception 'unknown device or wrong key' using errcode = '28000';
  end if;

  select * into prev
  from public.readings r
  where r.device_id = p_device_id
  order by r.created_at desc
  limit 1;

  insert into public.readings (
    device_id, uptime_s, mode, is_night, is_raining, rain_level, brightness,
    lanes, lamps, smart_wh, conventional_wh
  ) values (
    p_device_id,
    new_uptime,
    p ->> 'mode',
    (p ->> 'is_night')::boolean,
    (p ->> 'is_raining')::boolean,
    (p ->> 'rain_level')::smallint,
    (p ->> 'brightness')::smallint,
    p -> 'lanes',
    p -> 'lamps',
    (p ->> 'smart_wh')::float8,
    (p ->> 'conventional_wh')::float8
  );

  -- Controller restarted (first reading ever, or uptime went backwards)
  if prev.id is null or new_uptime < prev.uptime_s then
    insert into public.events (device_id, kind, detail)
    values (p_device_id, 'boot', 'Controller started');
  end if;

  -- Fault state changes per lamp
  for i in 0 .. jsonb_array_length(p -> 'lamps') - 1 loop
    new_fault := coalesce(p -> 'lamps' -> i ->> 'fault', 'OK');
    old_fault := coalesce(prev.lamps -> i ->> 'fault', 'OK');
    if new_fault is distinct from old_fault then
      if new_fault = 'OK' then
        insert into public.events (device_id, kind, lamp, detail)
        values (p_device_id, 'recovered', p -> 'lamps' -> i ->> 'name', old_fault);
      else
        insert into public.events (device_id, kind, lamp, detail)
        values (p_device_id, 'fault', p -> 'lamps' -> i ->> 'name', new_fault);
      end if;
    end if;
  end loop;
end;
$$;

revoke all on function public.ingest_reading(text, text, jsonb) from public;
grant execute on function public.ingest_reading(text, text, jsonb) to anon, authenticated;

-- ---------- History for charts, averaged into ~120 buckets ----------
create or replace function public.reading_history(p_device_id text, p_hours integer)
returns table (
  bucket             timestamptz,
  brightness         double precision,
  smart_power_mw     double precision,
  reference_power_mw double precision,
  vehicles           integer,
  night_share        double precision,
  rain_share         double precision
)
language sql
stable
security invoker
set search_path = ''
as $$
  with params as (
    select make_interval(secs => (greatest(p_hours, 1) * 30)::float8) as step,
           now() - make_interval(hours => greatest(p_hours, 1))      as since
  ),
  r as (
    select date_bin(params.step, x.created_at, params.since) as bucket,
           x.*,
           -- vehicles that arrived since the previous reading (counter resets on reboot)
           greatest(x.vehicles_total - coalesce(lag(x.vehicles_total) over w, x.vehicles_total), 0)
             * (case when x.uptime_s >= coalesce(lag(x.uptime_s) over w, 0) then 1 else 0 end)
             as new_vehicles
    from public.readings x, params
    where x.device_id = p_device_id
      and x.created_at >= params.since
    window w as (order by x.created_at)
  )
  select bucket,
         avg(brightness)::float8,
         avg(smart_power_mw),
         avg(reference_power_mw),
         sum(new_vehicles)::int,
         avg(is_night::int)::float8,
         avg(is_raining::int)::float8
  from r
  group by bucket
  order by bucket;
$$;

grant execute on function public.reading_history(text, integer) to anon, authenticated;

-- ---------- Realtime ----------
alter publication supabase_realtime add table public.readings, public.events;

-- ---------- Retention: keep 3 days of raw readings ----------
create extension if not exists pg_cron;
select cron.schedule(
  'prune-readings',
  '17 * * * *',
  $$delete from public.readings where created_at < now() - interval '3 days'$$
);

-- ---------- The prototype pole ----------
insert into public.devices (id, name, location)
values ('pole-01', 'Pole 01', 'UNITEN prototype');

-- Hash of the key in smart_street_light/secrets.h. To rotate it:
--   update private.device_keys
--   set key_hash = encode(extensions.digest('<new key>', 'sha256'), 'hex')
--   where device_id = 'pole-01';
insert into private.device_keys (device_id, key_hash)
values ('pole-01', 'd3b8dc3f47ba227ae457a30254b3a22f7e7cd27f341079234246268d54c152f6');
