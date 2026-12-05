#pragma once

#include <stdio.h>
#include <time.h>

#include "config.h"

// 2023-11-14. Any clock reading at or before this was never set.
constexpr time_t kMinValidEpoch = 1700000000;

// The ESP32 has no RTC battery, so before NTP (or the optional DS3231, see
// rtc_ds3231.h) sets it, time() counts up from 1970. Anything derived from
// the wall clock (schedules, upload timestamps, TLS certificate validity)
// must wait until this is true.
inline bool clockIsSet() {
    return time(nullptr) > kMinValidEpoch;
}

// "2026-10-14 20:04:09 (UTC+8)": a UTC time shown in the device's local time
// (config::kUtcOffsetSeconds), for log lines.
inline void formatLocalTime(time_t utc, char *out, size_t len) {
    const time_t local = utc + config::kUtcOffsetSeconds;
    struct tm t;
    gmtime_r(&local, &t);
    const int32_t offsetMin = config::kUtcOffsetSeconds / 60;
    const int32_t absMin = offsetMin < 0 ? -offsetMin : offsetMin;
    char zone[12];
    if (absMin % 60 == 0) {
        snprintf(zone, sizeof(zone), "UTC%c%d", offsetMin < 0 ? '-' : '+', (int)(absMin / 60));
    } else {
        snprintf(zone, sizeof(zone), "UTC%c%d:%02d", offsetMin < 0 ? '-' : '+', (int)(absMin / 60),
                 (int)(absMin % 60));
    }
    snprintf(out, len, "%04d-%02d-%02d %02d:%02d:%02d (%s)", t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour,
             t.tm_min, t.tm_sec, zone);
}
