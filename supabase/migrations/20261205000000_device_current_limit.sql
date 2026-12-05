-- Configurable overcurrent limit.
--
-- The trip threshold used to be hardcoded (1 A) in both the firmware
-- (config::kCurrentLimitA) and the app. It now lives on the device row so an
-- admin can change it from the app's Settings page. The firmware fetches it
-- periodically and keeps the last value in flash, so it still trips at the
-- right limit while offline.
alter table devices
  add column if not exists current_limit_a numeric not null default 1.0;

alter table devices drop constraint if exists devices_current_limit_a_check;
alter table devices add constraint devices_current_limit_a_check
  check (current_limit_a > 0 and current_limit_a <= 100);

-- Authenticated users may change only this one column; everything else on
-- devices stays firmware-owned (service_role).
revoke update on devices from authenticated;
grant update (current_limit_a) on devices to authenticated;

drop policy if exists "devices_update_limit_authenticated" on devices;
create policy "devices_update_limit_authenticated" on devices
  for update to authenticated using (true) with check (true);
