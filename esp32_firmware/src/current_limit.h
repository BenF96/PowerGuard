#pragma once

// The overcurrent trip threshold, set from the app's Settings page
// (devices.current_limit_a). cloudTask fetches it with the schedules and
// keeps the last value in flash (NVS), so the device trips at the configured
// limit from boot, even with no network. config::kCurrentLimitA is only the
// fallback until a value has ever been fetched.
namespace current_limit {

// Loads the saved value from flash. Call once from setup() before any task
// reads get().
void begin();

// Safe from any task.
float get();

// Applies a newly fetched value and saves it to flash if it changed. A value
// outside (0, 100] A is ignored. Call from cloudTask only.
void set(float amps);

} // namespace current_limit
