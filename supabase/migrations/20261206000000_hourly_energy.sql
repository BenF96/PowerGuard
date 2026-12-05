-- Hourly consumption breakdown for one local day (Consumption History ->
-- Daily -> tap a day).
--
-- channel_hourly_energy(): kWh per hour (0-23) of one channel on one local
-- day, computed on demand from channel_history like channel_daily_energy().
-- Hour boundaries follow the caller's UTC offset. Each hour costs two index
-- seeks on channel_history_channel_time_idx (first and last reading of the
-- hour), so a whole day is 48 seeks, not a scan of the day's ~43k rows.
--
-- An hour runs from its first reading to the first reading of the next hour,
-- so the energy used in the ~2s between two hours' readings isn't lost and
-- the hours add up to the day's channel_daily_energy total. If the next
-- hour's first reading is more than 5 minutes late (device offline over the
-- boundary), the hour ends at its own last reading instead, so energy used
-- while offline isn't credited to it. The day's last hour always ends at its
-- own last reading, as the daily total does. A drop (PZEM register reset)
-- clamps to 0, the same rule as the daily function.
--
-- Only covers channel_history's 3-month retention window.

create or replace function channel_hourly_energy(
  p_channel_number int,
  p_day date,
  p_utc_offset_minutes int default 0
)
returns table (
  hour int,
  start_energy numeric,
  end_energy numeric,
  consumed_kwh numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  with hours as (
    select h as hour,
           (p_day::timestamp + make_interval(hours => h)
              - make_interval(mins => p_utc_offset_minutes)) at time zone 'UTC' as utc_start
    from generate_series(0, 23) h
  ),
  readings as (
    select hr.hour, hr.utc_start, f.energy as first_energy, f.recorded_at as first_at,
           l.energy as last_energy
    from hours hr
    -- Skip rows recorded while the meter wasn't answering (voltage and energy
    -- both 0), same as channel_daily_energy.
    left join lateral (
      select h.energy, h.recorded_at from channel_history h
      where h.channel_number = p_channel_number
        and h.recorded_at >= hr.utc_start and h.recorded_at < hr.utc_start + interval '1 hour'
        and (h.voltage > 0 or h.energy > 0)
      order by h.recorded_at asc
      limit 1
    ) f on true
    left join lateral (
      select h.energy from channel_history h
      where h.channel_number = p_channel_number
        and h.recorded_at >= hr.utc_start and h.recorded_at < hr.utc_start + interval '1 hour'
        and (h.voltage > 0 or h.energy > 0)
      order by h.recorded_at desc
      limit 1
    ) l on true
  ),
  bounded as (
    select r.hour,
           r.first_energy,
           case
             when r.hour < 23
                  and lead(r.first_at) over w < r.utc_start + interval '65 minutes'
               then lead(r.first_energy) over w
             else r.last_energy
           end as end_energy
    from readings r
    window w as (order by r.hour)
  )
  select
    b.hour,
    b.first_energy,
    b.end_energy,
    case when b.first_energy is null or b.end_energy is null then null
         else greatest(b.end_energy - b.first_energy, 0) end
  from bounded b
  order by b.hour;
$$;

grant execute on function channel_hourly_energy(int, date, int) to authenticated;
