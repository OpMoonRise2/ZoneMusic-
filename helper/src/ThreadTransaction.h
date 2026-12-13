#pragma once

#include <windows.h>
#include <tlhelp32.h>
#include <memory>
#include <new>
#include <vector>
#include "detours.h"

// Detours borrows thread handles until commit/abort; it never closes them.
// Collect first so vector allocations do not run after threads are suspended.
class ThreadTransaction
{
    struct CloseHandleDeleter
    {
        void operator()(void* handle) const noexcept
        {
            if (handle != nullptr && handle != INVALID_HANDLE_VALUE)
                CloseHandle(handle);
        }
    };
    using Handle = std::unique_ptr<void, CloseHandleDeleter>;
    std::vector<Handle> m_threads;
    LONG m_error = NO_ERROR;
    bool m_active = false;

public:
    ThreadTransaction()
    {
        Handle snapshot(CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0));
        if (snapshot.get() == INVALID_HANDLE_VALUE)
        {
            m_error = GetLastError();
            return;
        }
        THREADENTRY32 entry = {};
        entry.dwSize = sizeof(entry);
        const DWORD process = GetCurrentProcessId();
        const DWORD current = GetCurrentThreadId();
        if (!Thread32First(snapshot.get(), &entry))
        {
            const DWORD error = GetLastError();
            m_error = error == ERROR_NO_MORE_FILES ? NO_ERROR : error;
            return;
        }
        try
        {
            do
            {
                if (entry.th32OwnerProcessID != process || entry.th32ThreadID == current)
                    continue;
                Handle thread(OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_SET_CONTEXT,
                                         FALSE, entry.th32ThreadID));
                if (!thread)
                {
                    const DWORD error = GetLastError();
                    // Threads can exit between the snapshot and OpenThread.
                    if (error == ERROR_INVALID_PARAMETER)
                        continue;
                    m_error = error;
                    return;
                }
                m_threads.push_back(std::move(thread));
            } while (Thread32Next(snapshot.get(), &entry));
            const DWORD error = GetLastError();
            if (error != ERROR_NO_MORE_FILES)
                m_error = error;
        }
        catch (const std::bad_alloc&)
        {
            m_error = ERROR_NOT_ENOUGH_MEMORY;
        }
    }

    ThreadTransaction(const ThreadTransaction&) = delete;
    ThreadTransaction& operator=(const ThreadTransaction&) = delete;

    ~ThreadTransaction()
    {
        if (m_active)
            DetourTransactionAbort();
        // m_threads closes only after the transaction has finished/aborted.
    }

    LONG Begin()
    {
        if (m_error != NO_ERROR)
            return m_error;
        LONG result = DetourTransactionBegin();
        if (result != NO_ERROR)
        {
            // Begin can acquire the transaction and then fail making trampoline
            // pages writable. Abort releases that ownership; it is harmless
            // when Begin failed because another thread owns the transaction.
            DetourTransactionAbort();
            return result;
        }
        m_active = true;
        result = DetourUpdateThread(GetCurrentThread());
        for (const auto& thread : m_threads)
        {
            if (result != NO_ERROR)
                break;
            result = DetourUpdateThread(thread.get());
        }
        if (result != NO_ERROR)
        {
            DetourTransactionAbort();
            m_active = false;
        }
        return result;
    }

    LONG Commit()
    {
        if (!m_active)
            return ERROR_INVALID_OPERATION;
        const LONG result = DetourTransactionCommit();
        // Detours commits or aborts the owned transaction before returning.
        m_active = false;
        return result;
    }
};
