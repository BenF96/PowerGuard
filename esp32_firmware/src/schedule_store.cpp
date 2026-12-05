#include "schedule_store.h"

#include <ArduinoJson.h>
#include <Preferences.h>

namespace schedule_store {

namespace {

constexpr const char *kNamespace = "powerguard";
constexpr const char *kKey = "schedules";

// What is currently in flash, so save() can skip unchanged lists.
String stored;
bool storedKnown = false;

String serialise(const std::vector<ScheduleEntry> &schedules) {
    JsonDocument doc;
    JsonArray arr = doc.to<JsonArray>();
    for (const auto &s : schedules) {
        JsonObject o = arr.add<JsonObject>();
        o["id"] = s.id;
        o["ch"] = s.channel;
        o["en"] = s.enabled;
        o["t"] = s.offTime;
        JsonArray days = o["d"].to<JsonArray>();
        for (const auto &d : s.days) days.add(d);
    }
    String out;
    serializeJson(doc, out);
    return out;
}

} // namespace

std::vector<ScheduleEntry> load() {
    std::vector<ScheduleEntry> result;
    Preferences prefs;
    if (!prefs.begin(kNamespace, true)) { // fails until the first save()
        Serial.println("[SCHED] No saved schedules in flash");
        return result;
    }
    String json;
    if (prefs.isKey(kKey)) {
        const size_t len = prefs.getBytesLength(kKey);
        std::vector<char> buf(len + 1, '\0');
        if (prefs.getBytes(kKey, buf.data(), len) == len) json = buf.data();
    }
    prefs.end();

    JsonDocument doc;
    if (json.isEmpty() || deserializeJson(doc, json) != DeserializationError::Ok || !doc.is<JsonArray>()) {
        Serial.println("[SCHED] No readable saved schedules in flash");
        return result;
    }
    for (JsonObject o : doc.as<JsonArray>()) {
        ScheduleEntry e;
        e.id = o["id"] | "";
        e.channel = o["ch"] | 0;
        e.enabled = o["en"] | false;
        e.offTime = o["t"] | "";
        for (JsonVariant d : o["d"].as<JsonArray>()) e.days.push_back(d | "");
        result.push_back(e);
    }
    stored = json;
    storedKnown = true;
    Serial.printf("[SCHED] Loaded %u schedule(s) from flash\n", (unsigned)result.size());
    return result;
}

void save(const std::vector<ScheduleEntry> &schedules) {
    const String json = serialise(schedules);
    if (storedKnown && json == stored) return;

    Preferences prefs;
    if (!prefs.begin(kNamespace, false)) {
        Serial.println("[SCHED] Can't open flash to save schedules");
        return;
    }
    const size_t written = prefs.putBytes(kKey, json.c_str(), json.length());
    prefs.end();
    if (written != json.length()) {
        Serial.println("[SCHED] Saving schedules to flash failed");
        return;
    }
    stored = json;
    storedKnown = true;
    Serial.printf("[SCHED] Saved %u schedule(s) to flash\n", (unsigned)schedules.size());
}

} // namespace schedule_store
