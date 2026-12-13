#pragma once
#include <windows.h>
#include <cstdint>

namespace ZMObserver
{
struct Snapshot
{
    bool active, hooked;
    DWORD pid, creation_high, creation_low;
    LONG error;
    LONG counter;
    int music_id;
    DWORD tick_ms;
    bool orphaned;
    char message[256];
};
bool Start(uint64_t owner);
bool Stop(uint64_t owner);
void Abandon(uint64_t owner);
Snapshot Status();
#ifdef ZMHELPER_TESTING
void FailNextStop();
#endif
}
