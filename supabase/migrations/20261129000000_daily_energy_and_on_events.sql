-- Daily/weekly consumption history + ON events in History.
--
-- 1. channel_daily_energy(): per-day kWh for one channel, computed on demand
--    from channel_history. Day boundaries follow the caller's UTC offset so
--    a "day" is the app user's local day, not a UTC one. Each day costs two
--    index seeks on channel_history_channel_time_idx (first and last reading
--    of the day), not a scan of the day's ~43k rows. Weekly totals are summed
--    from these days in the app, so a mid-week PZEM register reset only loses
--    the one day it lands in rather than the whole week. Only covers
--    channel_history's 3-month retention window.
--
-- 2. History follows each channel's status: off_logs gains 'Turned On' and
--    'Turned Off' reasons, written by triggers on channels whenever a
--    channel's reported breaker_status changes (the firmware derives it from
--    what the meter measures). A firmware-caused off keeps its specific
--    reason instead of a duplicate 'Turned Off'. No firmware change needed.
--    The table keeps its off_logs name since the firmware writes to it.

create or replace function channel_daily_energy(
  p_channel_number int,
  p_days int default 7,
  p_utc_offset_minutes int default 0
)
returns table (
  day date,
  start_energy numeric,
  end_energy numeric,
  consumed_kwh numeric
)
language sql
stable
security invoker
set search_path = public
as $$
  with params as (
    select make_interval(mins => p_utc_offset_minutes) as off,
           least(greatest(p_days, 1), 120) as n
  ),
  days as (
    select g::date as day,
           (g - p.off) at time zone 'UTC' as utc_start,
           (g + interval '1 day' - p.off) at time zone 'UTC' as utc_end
    from params p,
         generate_series(
           date_trunc('day', (now() at time zone 'UTC') + p.off) - (p.n - 1) * interval '1 day',
           date_trunc('day', (now() at time zone 'UTC') + p.off),
           interval '1 day'
         ) g
  )
  select
    d.day,
    f.energy,
    l.energy,
    case when f.energy is null or l.energy is null then null
         else greatest(l.energy - f.energy, 0) end
  from days d
  -- Skip rows recorded while the meter wasn't answering (voltage and energy
  -- both 0), same as SupabaseService.monthStartEnergy.
  left join lateral (
    select h.energy from channel_history h
    where h.channel_number = p_channel_number
      and h.recorded_at >= d.utc_start and h.recorded_at < d.utc_end
      and (h.voltage > 0 or h.energy > 0)
    order by h.recorded_at asc
    limit 1
  ) f on true
  left join lateral (
    select h.energy from channel_history h
    where h.channel_number = p_channel_number
      and h.recorded_at >= d.utc_start and h.recorded_at < d.utc_end
      and (h.voltage > 0 or h.energy > 0)
    order by h.recorded_at desc
    limit 1
  ) l on true
  order by d.day desc;
$$;

grant execute on function channel_daily_energy(int, int, int) to authenticated;

alter table off_logs drop constraint if exists off_logs_reason_check;
alter table off_logs add constraint off_logs_reason_check
  check (reason in ('Manual Off', 'Scheduled Off', 'Overcurrent', 'Turned On', 'Turned Off'));

drop trigger if exists channels_log_turned_on on channels;
drop function if exists log_channel_turned_on();

-- Mirrors every breaker_status change on channels into off_logs, so History
-- follows each channel's status exactly: 'Turned On' on OFF -> ON (or a
-- channel first appearing as ON), 'Turned Off' on ON -> OFF. All timestamps
-- are the database's now() -- the firmware's own off_logs rows take the
-- column default too -- so the two sources share one clock.
--
-- An ON -> OFF that the firmware caused itself (Manual / Scheduled /
-- Overcurrent) is already logged by the firmware with its reason, so no
-- generic 'Turned Off' is added if such a row arrived in the last 2 minutes
-- and is newer than the channel's last 'Turned On'. When the firmware's row
-- arrives *after* the status change instead (its log is queued and
-- retried), log_firmware_off_replaces_status() below removes the generic one.
create or replace function log_channel_status_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  last_on timestamptz;
begin
  if new.breaker_status = 'ON' then
    insert into off_logs (device_id, channel, reason, voltage, current, power, triggered_by)
    values (new.device_id, new.channel_number, 'Turned On', new.voltage, new.current,
            new.power, 'device');
    return new;
  end if;

  -- new.breaker_status = 'OFF'
  select max(timestamp) into last_on
  from off_logs
  where device_id = new.device_id and channel = new.channel_number
    and reason = 'Turned On';

  if exists (
    select 1 from off_logs
    where device_id = new.device_id and channel = new.channel_number
      and reason in ('Manual Off', 'Scheduled Off', 'Overcurrent')
      and timestamp >= now() - interval '2 minutes'
      and (last_on is null or timestamp > last_on)
  ) then
    return new;
  end if;

  insert into off_logs (device_id, channel, reason, voltage, current, power, triggered_by)
  values (new.device_id, new.channel_number, 'Turned Off', new.voltage, new.current,
          new.power, 'device');
  return new;
end;
$$;

drop trigger if exists channels_log_status_change on channels;
create trigger channels_log_status_change
  after update of breaker_status on channels
  for each row
  when (old.breaker_status is distinct from new.breaker_status)
  execute function log_channel_status_change();

drop trigger if exists channels_log_first_on on channels;
create trigger channels_log_first_on
  after insert on channels
  for each row
  when (new.breaker_status = 'ON')
  execute function log_channel_status_change();

-- A firmware off (Manual / Scheduled / Overcurrent) that lands after the
-- status already went OFF replaces the generic 'Turned Off' it caused: only
-- when that 'Turned Off' is the channel's latest status event and is less
-- than 2 minutes old, so an unrelated earlier off is never touched.
create or replace function log_firmware_off_replaces_status()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from off_logs
  where id = (
    select id from off_logs
    where device_id = new.device_id and channel = new.channel
      and reason in ('Turned On', 'Turned Off')
      and id <> new.id
    order by timestamp desc
    limit 1
  )
  and reason = 'Turned Off'
  and timestamp >= now() - interval '2 minutes';
  return new;
end;
$$;

drop trigger if exists off_logs_firmware_off_replaces_status on off_logs;
create trigger off_logs_firmware_off_replaces_status
  after insert on off_logs
  for each row
  when (new.reason in ('Manual Off', 'Scheduled Off', 'Overcurrent'))
  execute function log_firmware_off_replaces_status();
