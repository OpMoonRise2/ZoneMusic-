#include <windows.h>
#include <tlhelp32.h>
#include "detours.h"
#include <cstdio>
#include <cstdlib>

static int opened = 0, closed = 0, updated = 0, aborted = 0, row = 0;
static bool active = false;
static LONG beginError = NO_ERROR, updateError = NO_ERROR, commitError = NO_ERROR;
static DWORD openError = NO_ERROR;
static void require(bool ok, const char* message)
{
    if (!ok) { std::fprintf(stderr, "FAIL: %s\n", message); std::exit(1); }
}
static HANDLE FakeSnapshot(DWORD, DWORD) { row = 0; return reinterpret_cast<HANDLE>(1); }
static BOOL fill(THREADENTRY32* entry)
{
    if (row >= 2) { SetLastError(ERROR_NO_MORE_FILES); return FALSE; }
    entry->th32OwnerProcessID = GetCurrentProcessId();
    entry->th32ThreadID = GetCurrentThreadId() + 10 + row++;
    return TRUE;
}
static BOOL FakeFirst(HANDLE, THREADENTRY32* entry) { return fill(entry); }
static BOOL FakeNext(HANDLE, THREADENTRY32* entry) { return fill(entry); }
static HANDLE FakeOpen(DWORD, BOOL, DWORD id)
{
    if (openError != NO_ERROR) { SetLastError(openError); return nullptr; }
    ++opened;
    return reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(id) + 10000);
}
static BOOL FakeClose(HANDLE handle)
{
    require(!active, "handle closed before commit/abort");
    if (handle != reinterpret_cast<HANDLE>(1)) ++closed;
    return TRUE;
}
static LONG FakeBegin() { if (beginError != ERROR_INVALID_OPERATION) active = true; return beginError; }
static LONG FakeUpdate(HANDLE) { return ++updated == 2 ? updateError : NO_ERROR; }
static LONG FakeAbort() { active = false; ++aborted; return NO_ERROR; }
static LONG FakeCommit() { active = false; return commitError; }
#define CreateToolhelp32Snapshot FakeSnapshot
#define Thread32First FakeFirst
#define Thread32Next FakeNext
#define OpenThread FakeOpen
#define CloseHandle FakeClose
#define DetourTransactionBegin FakeBegin
#define DetourUpdateThread FakeUpdate
#define DetourTransactionAbort FakeAbort
#define DetourTransactionCommit FakeCommit
#include "ThreadTransaction.h"

static void reset()
{
    require(opened == closed, "thread handle leaked across scope");
    opened = closed = updated = aborted = 0;
    beginError = updateError = commitError = NO_ERROR;
    openError = NO_ERROR;
    active = false;
}
int main()
{
    for (int cycle = 0; cycle < 100; ++cycle)
    {
        { ThreadTransaction t; require(t.Begin() == NO_ERROR, "begin success");
          require(opened == 2 && closed == 0, "handles retained through transaction");
          require(t.Commit() == NO_ERROR, "commit success"); }
        reset();
    }
    beginError = ERROR_INVALID_OPERATION;
    { ThreadTransaction t; require(t.Begin() == beginError, "begin failure propagated"); }
    reset();
    beginError = ERROR_ACCESS_DENIED;
    { ThreadTransaction t; require(t.Begin() == beginError, "owned begin failure propagated");
      require(aborted == 1 && !active, "begin page-protection failure releases transaction ownership"); }
    reset();
    updateError = ERROR_ACCESS_DENIED;
    { ThreadTransaction t; require(t.Begin() == updateError, "update failure propagated");
      require(aborted == 1, "registration failure aborts before handles close"); }
    reset();
    commitError = ERROR_INVALID_BLOCK;
    { ThreadTransaction t; require(t.Begin() == NO_ERROR, "begin before failed commit");
      require(t.Commit() == commitError, "commit failure propagated"); }
    reset();
    { ThreadTransaction t; require(t.Begin() == NO_ERROR, "begin abandoned transaction"); }
    require(aborted == 1, "scope exit aborts unfinished transaction");
    reset();
    openError = ERROR_ACCESS_DENIED;
    { ThreadTransaction t; require(t.Begin() == openError, "failed OpenThread prevents transaction"); }
    reset();
    openError = ERROR_INVALID_PARAMETER;
    { ThreadTransaction t; require(t.Begin() == NO_ERROR, "exited threads skipped");
      require(t.Commit() == NO_ERROR, "commit with exited threads"); }
    reset();
    std::puts("PASS: repeated success, begin/update/commit failure, abort and exited-thread handle ownership");
    return 0;
}
