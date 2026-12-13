# Local transaction allocation patch

The original Microsoft Detours copyright and MIT license remain unchanged.

Windower ZMHelper adds class-local allocation/deallocation operators to the internal DetourThread and DetourOperation bookkeeping structures. They use VirtualAlloc/VirtualFree instead of the CRT/process heap. Detours allocates thread nodes while suspending additional threads and deletes operation nodes before resuming them; a suspended thread can own the process heap lock. No exported API, instruction patching logic, trampoline allocator or structure data fields are changed.

The native suspended_heap_owner test constructs its handle/vector owner first, then holds the process heap from a worker while attaching/committing a self-process detour. It verifies completion without waiting for that heap lock, then releases the worker and verifies clean detachment. This does not establish client compatibility or eliminate all third-party hook interactions.
