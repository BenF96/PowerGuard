#pragma once

#include <time.h>

// DS3231 real-time clock on the shared I2C bus (GPIO21/22, same as the LCD;
// Wire must already be begun). Its coin cell keeps UTC across power loss, so
// the clock -- and with it schedules -- is valid at boot without WiFi. NTP
// stays the source of truth: cloudTask writes every NTP sync back to the
// chip. Without the chip fitted the device simply waits for NTP as before.
namespace rtc_ds3231 {

// Probes the chip and, if it holds a valid time, sets the system clock from
// it. Returns true if the system clock was set.
bool begin();

// Stores the given UTC time in the chip and clears its oscillator-stop flag.
// No-op (returns false) if begin() didn't find the chip.
bool write(time_t utc);

} // namespace rtc_ds3231
