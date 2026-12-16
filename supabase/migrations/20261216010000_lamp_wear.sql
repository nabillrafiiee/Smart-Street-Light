-- Lamp wear tracking, and a flag for simulated (demo) data.
--
-- Readings are only kept for 3 days, so every night the day's readings are
-- rolled up into lamp_daily: how long each lamp was on, and its
-- full-power-equivalent hours (a lamp at 30% for 10 h = 3 h). LED wear grows
-- with drive level, so full-power hours are what the app uses to project when
-- a lamp will need replacing.

-- ---------- Simulated data flag ----------
alter table public.readings add column simulated boolean not null default false;
alter table public.events   add column simulated boolean not null default false;

-- ---------- Daily wear per lamp ----------
create table public.lamp_daily (
  device_id        text not null references public.devices (id) on delete cascade,
  day              date not null,            -- Malaysia local date
  lamp_index       smallint not null,        -- 0-2 smart lamps, 3 = Lamp B
  lamp             text not null,
  on_hours         double precision not null,
  full_power_hours double precision not null,
  energy_wh        double precision not null,
  simulated        boolean not null default false,
  primary key (device_id, day, lamp_index)
);

alter table public.lamp_daily enable row level security;
create policy "Anyone can read lamp_daily" on public.lamp_daily for select to anon, authenticated using (true);

create or replace function private.rollup_lamp_daily(p_day date)
returns void
language sql
security definer
set search_path = ''
as $$
  with r as (
    select x.device_id, x.lamps, x.simulated,
           -- time this reading stands for: until the next one, at most 15 s
           least(extract(epoch from
             coalesce(lead(x.created_at) over (partition by x.device_id order by x.created_at),
                      x.created_at + interval '5 seconds') - x.created_at), 15) as dt_s
    from public.readings x
    where x.created_at >= (p_day::timestamp at time zone 'Asia/Kuala_Lumpur')
      and x.created_at <  ((p_day + 1)::timestamp at time zone 'Asia/Kuala_Lumpur')
  )
  insert into public.lamp_daily as d
    (device_id, day, lamp_index, lamp, on_hours, full_power_hours, energy_wh, simulated)
  select r.device_id,
         p_day,
         (e.ord - 1)::smallint,
         max(e.lamp ->> 'name'),
         sum(case when (e.lamp ->> 'setting')::int > 0 then r.dt_s else 0 end) / 3600.0,
         sum((e.lamp ->> 'setting')::float8 / 100.0 * r.dt_s) / 3600.0,
         sum((e.lamp ->> 'power_mw')::float8 * r.dt_s) / 3.6e6,
         bool_and(r.simulated)
  from r, jsonb_array_elements(r.lamps) with ordinality as e(lamp, ord)
  group by r.device_id, e.ord
  on conflict (device_id, day, lamp_index) do update
    set lamp = excluded.lamp,
        on_hours = excluded.on_hours,
        full_power_hours = excluded.full_power_hours,
        energy_wh = excluded.energy_wh,
        simulated = excluded.simulated;
$$;

revoke all on function private.rollup_lamp_daily(date) from public;

-- 00:10 in Malaysia (UTC+8) = 16:10 UTC: roll up the day that just ended.
select cron.schedule(
  'rollup-lamp-daily',
  '10 16 * * *',
  $$select private.rollup_lamp_daily((now() at time zone 'Asia/Kuala_Lumpur')::date - 1)$$
);

-- ---------- Ingest: also accepts "simulated": true from the demo simulator ----------
create or replace function public.ingest_reading(p_device_id text, p_key text, p jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  prev       public.readings;
  new_uptime integer := (p ->> 'uptime_s')::int;
  sim        boolean := coalesce((p ->> 'simulated')::boolean, false);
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
    lanes, lamps, smart_wh, conventional_wh, simulated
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
    (p ->> 'conventional_wh')::float8,
    sim
  );

  if prev.id is null or new_uptime < prev.uptime_s then
    insert into public.events (device_id, kind, detail, simulated)
    values (p_device_id, 'boot', 'Controller started', sim);
  end if;

  for i in 0 .. jsonb_array_length(p -> 'lamps') - 1 loop
    new_fault := coalesce(p -> 'lamps' -> i ->> 'fault', 'OK');
    old_fault := coalesce(prev.lamps -> i ->> 'fault', 'OK');
    if new_fault is distinct from old_fault then
      if new_fault = 'OK' then
        insert into public.events (device_id, kind, lamp, detail, simulated)
        values (p_device_id, 'recovered', p -> 'lamps' -> i ->> 'name', old_fault, sim);
      else
        insert into public.events (device_id, kind, lamp, detail, simulated)
        values (p_device_id, 'fault', p -> 'lamps' -> i ->> 'name', new_fault, sim);
      end if;
    end if;
  end loop;
end;
$$;

revoke all on function public.ingest_reading(text, text, jsonb) from public;
grant execute on function public.ingest_reading(text, text, jsonb) to anon, authenticated;
