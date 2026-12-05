#include "rtc_ds3231.h"

#include <Arduino.h>
#include <Wire.h>
#include <sys/time.h>

#include "clock_util.h"

namespace rtc_ds3231 {

namespace {

constexpr uint8_t kAddress = 0x68;
constexpr uint8_t kRegSeconds = 0x00; // seconds..year, 7 registers
constexpr uint8_t kRegStatus = 0x0F;
// Set when the oscillator has stopped (coin cell flat/missing, or never
// set): the stored time is meaningless until written again.
constexpr uint8_t kStatusOsf = 0x80;

bool present = false;

uint8_t toBcd(int v) { return (uint8_t)(((v / 10) << 4) | (v % 10)); }
int fromBcd(uint8_t v) { return (v >> 4) * 10 + (v & 0x0F); }

bool readRegs(uint8_t reg, uint8_t *buf, uint8_t len) {
    Wire.beginTransmission(kAddress);
    Wire.write(reg);
    if (Wire.endTransmission(false) != 0) return false;
    if (Wire.requestFrom(kAddress, len) != len) return false;
    for (uint8_t i = 0; i < len; i++) buf[i] = Wire.read();
    return true;
}

bool writeRegs(uint8_t reg, const uint8_t *buf, uint8_t len) {
    Wire.beginTransmission(kAddress);
    Wire.write(reg);
    Wire.write(buf, len);
    return Wire.endTransmission() == 0;
}

// Days since 1970-01-01 for a proleptic Gregorian date (H. Hinnant's
// days_from_civil). Avoids mktime(), which depends on the TZ setting.
int64_t daysFromCivil(int y, unsigned m, unsigned d) {
    y -= m <= 2;
    const int era = (y >= 0 ? y : y - 399) / 400;
    const unsigned yoe = (unsigned)(y - era * 400);
    const unsigned doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1;
    const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return (int64_t)era * 146097 + (int64_t)doe - 719468;
}

} // namespace

bool begin() {
    Wire.beginTransmission(kAddress);
    present = Wire.endTransmission() == 0;
    if (!present) {
        Serial.println("[RTC] DS3231 not found at 0x68, clock waits for NTP");
        return false;
    }

    uint8_t status;
    uint8_t r[7];
    if (!readRegs(kRegStatus, &status, 1) || !readRegs(kRegSeconds, r, sizeof(r))) {
        Serial.println("[RTC] DS3231 read failed, clock waits for NTP");
        return false;
    }
    if (status & kStatusOsf) {
        Serial.println("[RTC] DS3231 time invalid (never set or coin cell flat), clock waits for NTP");
        return false;
    }

    const int sec = fromBcd(r[0] & 0x7F);
    const int min = fromBcd(r[1] & 0x7F);
    int hour;
    if (r[2] & 0x40) { // 12-hour mode (write() always uses 24-hour)
        hour = fromBcd(r[2] & 0x1F) % 12 + ((r[2] & 0x20) ? 12 : 0);
    } else {
        hour = fromBcd(r[2] & 0x3F);
    }
    const int day = fromBcd(r[4] & 0x3F);
    const int month = fromBcd(r[5] & 0x1F);
    const int year = 2000 + fromBcd(r[6]);
    const time_t utc = (time_t)(daysFromCivil(year, month, day) * 86400 + hour * 3600 + min * 60 + sec);
    if (utc <= kMinValidEpoch) {
        Serial.printf("[RTC] DS3231 time implausible (%04d-%02d-%02d), clock waits for NTP\n", year, month, day);
        return false;
    }

    struct timeval tv = {utc, 0};
    settimeofday(&tv, nullptr);
    char when[40];
    formatLocalTime(utc, when, sizeof(when));
    Serial.printf("[RTC] Clock set from DS3231: %s\n", when);
    return true;
}

bool write(time_t utc) {
    if (!present) return false;

    struct tm t;
    gmtime_r(&utc, &t);
    const uint8_t r[7] = {
        toBcd(t.tm_sec),
        toBcd(t.tm_min),
        toBcd(t.tm_hour), // bit 6 clear = 24-hour mode
        (uint8_t)(t.tm_wday + 1),
        toBcd(t.tm_mday),
        toBcd(t.tm_mon + 1), // century bit left clear: years 2000-2099
        toBcd(t.tm_year % 100),
    };
    uint8_t status;
    if (!writeRegs(kRegSeconds, r, sizeof(r)) || !readRegs(kRegStatus, &status, 1)) {
        Serial.println("[RTC] DS3231 write failed");
        return false;
    }
    if (status & kStatusOsf) {
        status &= ~kStatusOsf;
        if (!writeRegs(kRegStatus, &status, 1)) {
            Serial.println("[RTC] DS3231 write failed");
            return false;
        }
    }
    return true;
}

} // namespace rtc_ds3231
