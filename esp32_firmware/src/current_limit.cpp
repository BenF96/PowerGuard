#include "current_limit.h"

#include <Arduino.h>
#include <Preferences.h>
#include <atomic>

#include "config.h"

namespace current_limit {

namespace {

constexpr const char *kNamespace = "powerguard";
constexpr const char *kKey = "limitA";
// Matches the devices.current_limit_a check constraint.
constexpr float kMaxA = 100.0f;

std::atomic<float> limitA{config::kCurrentLimitA};

bool valid(float amps) { return amps > 0.0f && amps <= kMaxA; }

} // namespace

void begin() {
    Preferences prefs;
    if (prefs.begin(kNamespace, true)) { // fails until something was saved
        const float saved = prefs.getFloat(kKey, NAN);
        prefs.end();
        if (valid(saved)) {
            limitA = saved;
            Serial.printf("[LIMIT] Loaded current limit %.2f A from flash\n", saved);
            return;
        }
    }
    Serial.printf("[LIMIT] No saved current limit, using default %.2f A\n", config::kCurrentLimitA);
}

float get() { return limitA.load(); }

void set(float amps) {
    if (!valid(amps)) {
        Serial.printf("[LIMIT] Ignoring invalid current limit %.2f A\n", amps);
        return;
    }
    if (fabsf(amps - limitA.load()) < 0.001f) return; // unchanged: no flash write
    limitA = amps;

    Preferences prefs;
    if (!prefs.begin(kNamespace, false) || prefs.putFloat(kKey, amps) != sizeof(float)) {
        Serial.println("[LIMIT] Saving current limit to flash failed");
    }
    prefs.end();
    Serial.printf("[LIMIT] Current limit set to %.2f A\n", amps);
}

} // namespace current_limit
