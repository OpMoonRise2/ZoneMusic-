// Disposable self-process test: transaction bookkeeping cannot need its heap.
#include <windows.h>
#include <cstdio>
#include "ThreadTransaction.h"
static HANDLE lock_now,locked,release_heap;
static bool did_lock=false;
static DWORD WINAPI worker(void*)
{
    WaitForSingleObject(lock_now,INFINITE);
    did_lock=HeapLock(GetProcessHeap())!=FALSE;
    SetEvent(locked);
    if (did_lock) {WaitForSingleObject(release_heap,10000);HeapUnlock(GetProcessHeap());}
    return 0;
}
#pragma optimize("",off)
__declspec(noinline) static int target(int n) {return n*2+1;}
#pragma optimize("",on)
static int (*original)(int)=target;
static int hook(int n) {return original(n)+10;}
int main()
{
    lock_now=CreateEventW(nullptr,TRUE,FALSE,nullptr);
    locked=CreateEventW(nullptr,TRUE,FALSE,nullptr);
    release_heap=CreateEventW(nullptr,TRUE,FALSE,nullptr);
    HANDLE thread=CreateThread(nullptr,0,worker,nullptr,0,nullptr);
    LONG result=NO_ERROR;bool skip=false;DWORD elapsed=0;
    {
        ThreadTransaction transaction; // Allocate its vector before locking.
        SetEvent(lock_now);WaitForSingleObject(locked,INFINITE);
        skip=!did_lock;
        const DWORD start=GetTickCount();
        if (!skip) {
            result=transaction.Begin();
            if (result==NO_ERROR) result=DetourAttach((PVOID*)&original,(PVOID)hook);
            if (result==NO_ERROR) result=transaction.Commit();
        }
        elapsed=GetTickCount()-start;
        SetEvent(release_heap);WaitForSingleObject(thread,INFINITE);
    }
    CloseHandle(thread);CloseHandle(lock_now);CloseHandle(locked);CloseHandle(release_heap);
    if (skip) {std::puts("SKIP process heap locking unsupported");return 77;}
    if (result!=NO_ERROR || elapsed>=5000 || target(2)!=15) {
        std::fprintf(stderr,"FAIL transaction under suspended heap owner: %ld / %lu ms\n",result,elapsed);return 1;
    }
    {
        ThreadTransaction transaction;
        if (transaction.Begin()!=NO_ERROR || DetourDetach((PVOID*)&original,(PVOID)hook)!=NO_ERROR || transaction.Commit()!=NO_ERROR) return 1;
    }
    if (target(2)!=5) return 1;
    std::puts("PASS attach/commit while another suspended thread owns the process heap; detach restored target");return 0;
}
