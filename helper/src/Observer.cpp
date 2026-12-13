// ZMHelper Windower4 observer; derived from MoonRise ZMHelper1.4.
#include "Observer.h"
#include <windows.h>
#include <tlhelp32.h>
#include <cctype>
#include <cstdint>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <type_traits>

#include "detours.h"
#include "ThreadTransaction.h"

/* ---------------------------------------------------------------------- */
/* signal state                                                            */
/* ---------------------------------------------------------------------- */

static CRITICAL_SECTION g_lock;
static bool             g_lockInit = false;
static int g_latestMusicId=-1;
static DWORD g_latestTick=0;
static bool g_orphaned=false;
static volatile LONG    g_counter = 0;
static bool             g_hooked = false;
static bool             g_sessionActive = false;
static volatile LONG g_generation=0;
static DWORD            g_processId = 0;
static FILETIME         g_processCreated = {};

// Resolved entrypoints initialize Detours original-function pointers.
typedef HANDLE(WINAPI* pFnCreateFileA)(LPCSTR, DWORD, DWORD, LPSECURITY_ATTRIBUTES, DWORD, DWORD, HANDLE);
typedef HANDLE(WINAPI* pFnCreateFileW)(LPCWSTR, DWORD, DWORD, LPSECURITY_ATTRIBUTES, DWORD, DWORD, HANDLE);
static pFnCreateFileA g_realCreateFileA = nullptr;
static pFnCreateFileW g_realCreateFileW = nullptr;

/* Access bits that mean "opened for reading". Pivot often asks for
 * FILE_READ_DATA alone. */
static const DWORD READ_ACCESS_MASK = GENERIC_READ | GENERIC_ALL | FILE_READ_DATA;

/* Repeat-open limit for the same music id, in milliseconds. */
static const DWORD SAME_ID_MIN_INTERVAL_MS = 1000;

/* ---------------------------------------------------------------------- */
/* music path matching                                                     */
/* ---------------------------------------------------------------------- */

/*
 * Returns:
 *   >= 0 : music id parsed from the basename digits (musicNNN.bgw -> NNN)
 *   -2   : a .bgw under a music dir with no parseable number (still music)
 *   -1   : not a music file â€” ignore
 */
static int music_id_from_path(const char* p)
{
    if (p == nullptr)
        return -1;

    const size_t len = strlen(p);
    if (len < 5)
        return -1;

    const char* ext = p + len - 4;
    if (_stricmp(ext, ".bgw") != 0)
        return -1;

    bool musicDirectory=false;
    for (size_t i=0;i+7<=len;++i)
        if ((p[i]=='\\' || p[i]=='/') && _strnicmp(p+i+1,"music",5)==0 && (p[i+6]=='\\' || p[i+6]=='/'))
        { musicDirectory=true;break; }
    if (!musicDirectory)
        return -1;

    int id = 0, mul = 1, digits = 0;
    for (const char* c = ext; c > p && isdigit(static_cast<unsigned char>(c[-1])); )
    {
        --c;
        id += (*c - '0') * mul;
        mul *= 10;
        if (++digits >= 6)
            break;
    }
    return (digits > 0) ? id : -2;
}

/* Pick the folder ZoneMusic actually lives in. Order: VanaCore's Ashita
 * addon folder, a VanaCore-native folder, then standard Ashita. Falls back
 * to standard Ashita when none exists yet. */
static bool  g_haveLastSignal = false;
static int   g_lastSignalId = 0;
static DWORD g_lastSignalTick = 0;

static void record_music(int musicId, LONG generation)
{
    if (!g_lockInit)
        return;

    EnterCriticalSection(&g_lock);

    if (!g_sessionActive || generation != g_generation)
    {
        LeaveCriticalSection(&g_lock);
        return;
    }

    /* The client re-opens a playing track about every 0.2s. Write a new id
     * right away; write a repeat of the same id at most once per second.
     * ZoneMusic reads repeats as "this track is still streaming". */
    const DWORD now = GetTickCount();
    if (g_haveLastSignal && musicId == g_lastSignalId
        && (now - g_lastSignalTick) < SAME_ID_MIN_INTERVAL_MS)
    {
        LeaveCriticalSection(&g_lock);
        return;
    }
    g_haveLastSignal = true;
    g_lastSignalId = musicId;
    g_lastSignalTick = now;

    InterlockedIncrement(&g_counter);
    g_latestMusicId=musicId;g_latestTick=now;

    LeaveCriticalSection(&g_lock);
}

/* ---------------------------------------------------------------------- */
/* hook slots â€” one trampoline per hooked address                          */
/* ---------------------------------------------------------------------- */

typedef errno_t(__cdecl* pFnFOpenS)(FILE**, const char*, const char*);
typedef FILE*(__cdecl* pFnFOpen)(const char*, const char*);
typedef FILE*(__cdecl* pFnFsOpen)(const char*, const char*, int);

#define MAX_SLOTS 4

static pFnFOpenS g_fopen_s_real[MAX_SLOTS] = { 0 };
static pFnFOpen  g_fopen_real[MAX_SLOTS]   = { 0 };
static pFnFsOpen g_fsopen_real[MAX_SLOTS]  = { 0 };
static int g_fopen_s_count = 0, g_fopen_count = 0, g_fsopen_count = 0;

static bool read_mode(const char* mode)
{
    return mode && (mode[0]=='r' || strchr(mode,'+')!=nullptr);
}
/* fopen_s detours */
#define DEF_FOPEN_S(i)                                                              \
    static errno_t __cdecl dFOpenS##i(FILE** f, const char* path, const char* mode) \
    {                                                                               \
        const LONG generation=InterlockedCompareExchange(&g_generation,0,0); const int id = music_id_from_path(path);                                    \
        const errno_t r = g_fopen_s_real[i](f, path, mode);                         \
        if (id != -1 && read_mode(mode) && r == 0 && f != nullptr && *f != nullptr)                    \
            record_music(id,generation);                                                       \
        return r;                                                                   \
    }
DEF_FOPEN_S(0) DEF_FOPEN_S(1) DEF_FOPEN_S(2) DEF_FOPEN_S(3)
static const PVOID g_fopen_s_thunks[MAX_SLOTS] = { (PVOID)dFOpenS0, (PVOID)dFOpenS1, (PVOID)dFOpenS2, (PVOID)dFOpenS3 };

/* fopen detours */
#define DEF_FOPEN(i)                                                    \
    static FILE* __cdecl dFOpen##i(const char* path, const char* mode)  \
    {                                                                   \
        const LONG generation=InterlockedCompareExchange(&g_generation,0,0); const int id = music_id_from_path(path);                        \
        FILE* r = g_fopen_real[i](path, mode);                          \
        if (id != -1 && read_mode(mode) && r != nullptr)                                   \
            record_music(id,generation);                                           \
        return r;                                                       \
    }
DEF_FOPEN(0) DEF_FOPEN(1) DEF_FOPEN(2) DEF_FOPEN(3)
static const PVOID g_fopen_thunks[MAX_SLOTS] = { (PVOID)dFOpen0, (PVOID)dFOpen1, (PVOID)dFOpen2, (PVOID)dFOpen3 };

/* _fsopen detours */
#define DEF_FSOPEN(i)                                                              \
    static FILE* __cdecl dFsOpen##i(const char* path, const char* mode, int sh)    \
    {                                                                              \
        const LONG generation=InterlockedCompareExchange(&g_generation,0,0); const int id = music_id_from_path(path);                                   \
        FILE* r = g_fsopen_real[i](path, mode, sh);                                \
        if (id != -1 && read_mode(mode) && r != nullptr)                                              \
            record_music(id,generation);                                                      \
        return r;                                                                  \
    }
DEF_FSOPEN(0) DEF_FSOPEN(1) DEF_FSOPEN(2) DEF_FSOPEN(3)
static const PVOID g_fsopen_thunks[MAX_SLOTS] = { (PVOID)dFsOpen0, (PVOID)dFsOpen1, (PVOID)dFsOpen2, (PVOID)dFsOpen3 };

/* CreateFileA detour (kernel32 â€” single canonical address) */
static pFnCreateFileA g_createfile_real = nullptr;
static HANDLE WINAPI dCreateFileA(LPCSTR path, DWORD access, DWORD share,
                                  LPSECURITY_ATTRIBUTES sa, DWORD disp,
                                  DWORD flags, HANDLE tmpl)
{
    const LONG generation=InterlockedCompareExchange(&g_generation,0,0); const int id = music_id_from_path(path);
    const HANDLE h = g_createfile_real(path, access, share, sa, disp, flags, tmpl);
    if (id != -1 && h != INVALID_HANDLE_VALUE && (access & READ_ACCESS_MASK) != 0)
        record_music(id,generation);
    return h;
}

/* CreateFileW detour (kernel32). Converts the path and reuses the same
 * .bgw matcher. */
static int music_id_from_path_w(LPCWSTR p)
{
    if (p == nullptr)
        return -1;

    char buf[4096];
    const int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, p, -1, buf, sizeof(buf), nullptr, nullptr);
    if (n <= 0)
        return -1;
    return music_id_from_path(buf);
}

static pFnCreateFileW g_createfilew_real = nullptr;
static HANDLE WINAPI dCreateFileW(LPCWSTR path, DWORD access, DWORD share,
                                  LPSECURITY_ATTRIBUTES sa, DWORD disp,
                                  DWORD flags, HANDLE tmpl)
{
    const LONG generation=InterlockedCompareExchange(&g_generation,0,0); const int id = music_id_from_path_w(path);
    const HANDLE h = g_createfilew_real(path, access, share, sa, disp, flags, tmpl);
    if (id != -1 && h != INVALID_HANDLE_VALUE && (access & READ_ACCESS_MASK) != 0)
        record_music(id,generation);
    return h;
}

/* ---------------------------------------------------------------------- */
/* thread-safe detour transactions                                         */
/* ---------------------------------------------------------------------- */

/*
 * Detours requires EVERY thread that might be executing inside a target
 * function to be registered with DetourUpdateThread so its instruction
 * pointer can be adjusted when the patch lands. v1.0 only updated the
 * current thread â€” patching CreateFileA mid-game while loader threads were
 * inside it crashed on zone-in. This walks the whole process.
 */
// ThreadTransaction owns all enumerated handles through commit/abort.

/* ---------------------------------------------------------------------- */
/* plugin                                                                  */
/* ---------------------------------------------------------------------- */

static SRWLOCK g_lifecycle = SRWLOCK_INIT;
static uint64_t g_owner = 0;
static bool g_pinned = false;
static LONG g_error = NO_ERROR;
static char g_message[256] = {};
#ifdef ZMHELPER_TESTING
static bool g_failStop=false;
#endif
struct LifecycleLock
{
    LifecycleLock() { AcquireSRWLockExclusive(&g_lifecycle); }
    ~LifecycleLock() { ReleaseSRWLockExclusive(&g_lifecycle); }
};
static bool failure(const char* action, LONG code)
{
    g_error = code;
    _snprintf_s(g_message, sizeof(g_message), _TRUNCATE, "%s (error %ld)", action, code);
    return false;
}
static LONG enlist(bool attach)
{
    LONG result = NO_ERROR;
    auto hook = [&](PVOID* pointer, PVOID observer)
    {
        if (result == NO_ERROR)
            result = attach ? DetourAttach(pointer, observer) : DetourDetach(pointer, observer);
    };
    for (int i=0; i<g_fopen_s_count; ++i) hook((PVOID*)&g_fopen_s_real[i],g_fopen_s_thunks[i]);
    for (int i=0; i<g_fsopen_count; ++i) hook((PVOID*)&g_fsopen_real[i],g_fsopen_thunks[i]);
    for (int i=0; i<g_fopen_count; ++i) hook((PVOID*)&g_fopen_real[i],g_fopen_thunks[i]);
    if (g_createfile_real) hook((PVOID*)&g_createfile_real,(PVOID)dCreateFileA);
    if (g_createfilew_real) hook((PVOID*)&g_createfilew_real,(PVOID)dCreateFileW);
    return result;
}
static bool stop_locked(uint64_t owner)
{
    if (g_owner && owner != g_owner) return failure("helper belongs to another Lua owner", ERROR_ACCESS_DENIED);
    if (g_lockInit)
    {
        EnterCriticalSection(&g_lock);
        if (g_sessionActive) { InterlockedIncrement(&g_counter);g_latestMusicId=-1;g_latestTick=GetTickCount(); }
        g_sessionActive=false;InterlockedIncrement(&g_generation);
        LeaveCriticalSection(&g_lock);
    }
    #ifdef ZMHELPER_TESTING
    if (g_failStop) {g_failStop=false;return failure("injected test-only detach failure",ERROR_ACCESS_DENIED);}
    #endif
    // Hooks and their trampolines remain valid until process exit. Stop only
    // deactivates observation; an in-flight callback can safely finish.
    g_owner=0;g_orphaned=false;g_error=NO_ERROR;g_message[0]='\0';
    return true;
}
bool ZMObserver::Start(uint64_t owner)
{
    LifecycleLock lifecycle;
    if (!owner) return failure("missing owner",ERROR_INVALID_PARAMETER);
    if (g_hooked)
    {
        if (g_owner && owner!=g_owner && !g_orphaned)
            return failure("observer already owned",ERROR_BUSY);
        g_owner=owner;g_orphaned=false;
        EnterCriticalSection(&g_lock);
        if (!g_sessionActive) {
            InterlockedIncrement(&g_generation);g_haveLastSignal=false;
            g_latestMusicId=-1;g_latestTick=GetTickCount();InterlockedIncrement(&g_counter);
        }
        g_sessionActive=true;
        LeaveCriticalSection(&g_lock);
        g_error=0;g_message[0]='\0';return true;
    }
    if (!g_lockInit) {InitializeCriticalSection(&g_lock);g_lockInit=true;}
    if (!g_pinned)
    {
        HMODULE module=nullptr;
        if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
            reinterpret_cast<LPCSTR>(&ZMObserver::Start),&module))
            return failure("cannot retain observer module",GetLastError());
        g_pinned=true;
    }
    g_processId=GetCurrentProcessId();FILETIME exited,kernel,user;
    if (!GetProcessTimes(GetCurrentProcess(),&g_processCreated,&exited,&kernel,&user))
        return failure("cannot identify current process",GetLastError());
    HMODULE k32=GetModuleHandleA("kernel32.dll");
    g_realCreateFileA=(pFnCreateFileA)GetProcAddress(k32,"CreateFileA");
    g_realCreateFileW=(pFnCreateFileW)GetProcAddress(k32,"CreateFileW");
    g_createfile_real=g_realCreateFileA;g_createfilew_real=g_realCreateFileW;
    if (!g_realCreateFileA || !g_realCreateFileW) return failure("file APIs unavailable",ERROR_PROC_NOT_FOUND);
    EnterCriticalSection(&g_lock);
    g_sessionActive=false;g_haveLastSignal=false;
    LeaveCriticalSection(&g_lock);
    g_fopen_s_count=g_fopen_count=g_fsopen_count=0;
    const char* crts[]={"msvcrt.dll","ucrtbase.dll","msvcr70.dll","msvcr71.dll","msvcr80.dll","msvcr90.dll",
        "msvcr100.dll","msvcr110.dll","msvcr120.dll","api-ms-win-crt-stdio-l1-1-0.dll"};
    for (const char* name:crts)
    {
        HMODULE mod=GetModuleHandleA(name);if (!mod) continue;
        auto collect=[&](auto* slots,int& count,const char* symbol)
        {
            auto address=GetProcAddress(mod,symbol);if (!address || count>=MAX_SLOTS) return;
            for (int i=0;i<count;++i) if ((FARPROC)slots[i]==address) return;
              // Resolve forwarders to their owning image and retain it for the
              // process lifetime, matching this observer's pinned lifetime.
              HMODULE retained=nullptr;
              if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                  reinterpret_cast<LPCSTR>(address), &retained)) return;
              slots[count++]=reinterpret_cast<std::remove_reference_t<decltype(slots[0])>>(address);
        };
        collect(g_fopen_s_real,g_fopen_s_count,"fopen_s");
        collect(g_fsopen_real,g_fsopen_count,"_fsopen");
        collect(g_fopen_real,g_fopen_count,"fopen");
    }
    LONG attach_result;
    {
        ThreadTransaction transaction;
        attach_result=transaction.Begin();
        if (attach_result==NO_ERROR) attach_result=enlist(true);
        if (attach_result==NO_ERROR) attach_result=transaction.Commit();
    }
    if (attach_result!=NO_ERROR) return failure("attaching observer failed",attach_result);
    g_hooked=true;g_owner=owner;
    EnterCriticalSection(&g_lock);
    InterlockedIncrement(&g_generation);g_sessionActive=true;g_latestMusicId=-1;g_latestTick=GetTickCount();InterlockedIncrement(&g_counter);
    LeaveCriticalSection(&g_lock);
    g_error=NO_ERROR;g_message[0]='\0';return true;
}
bool ZMObserver::Stop(uint64_t owner)
{
    LifecycleLock lifecycle;return stop_locked(owner);
}
ZMObserver::Snapshot ZMObserver::Status()
{
    LifecycleLock lifecycle;
    if (g_lockInit) EnterCriticalSection(&g_lock);
    Snapshot result={g_hooked && g_sessionActive,g_hooked,g_processId,
        g_processCreated.dwHighDateTime,g_processCreated.dwLowDateTime,g_error,g_counter,g_latestMusicId,g_latestTick,g_orphaned,{}};
    strcpy_s(result.message,g_message);
    if (g_lockInit) LeaveCriticalSection(&g_lock);
    return result;
}


void ZMObserver::Abandon(uint64_t owner)
{
    LifecycleLock lifecycle;
    if (g_owner==owner) {
        EnterCriticalSection(&g_lock);
        g_sessionActive=false;InterlockedIncrement(&g_generation);
        g_latestMusicId=-1;g_latestTick=GetTickCount();InterlockedIncrement(&g_counter);
        LeaveCriticalSection(&g_lock);
        g_orphaned=true;
    }
}
#ifdef ZMHELPER_TESTING
void ZMObserver::FailNextStop()
{
    LifecycleLock lifecycle;g_failStop=true;
}
#endif
