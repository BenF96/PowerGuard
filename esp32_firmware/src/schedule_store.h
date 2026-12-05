#pragma once

#include <vector>

#include "scheduler.h"

// Keeps the last fetched off_schedules list in flash (NVS), so after a
// reboot schedules work before -- or without -- reaching Supabase.
//
// Not thread-safe: call load() from setup() before cloudTask starts, and
// save() from cloudTask only.
namespace schedule_store {

// The list saved by the last save(); empty if none was saved or it can't be
// read.
std::vector<ScheduleEntry> load();

// Writes the list to flash, but only if it differs from what is stored
// (schedules are re-fetched every kScheduleRefreshMs; this keeps flash
// writes down to real changes).
void save(const std::vector<ScheduleEntry> &schedules);

} // namespace schedule_store
