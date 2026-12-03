// dllmain.cpp - DllMain only spawns the worker thread. No other work here:
// we are under the loader lock, so no LoadLibrary, no waiting, no logging.
#include <windows.h>
#include "worker.h"
#include "rumble.h"

extern "C" BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) {
    switch (reason) {
    case DLL_PROCESS_ATTACH: {
        DisableThreadLibraryCalls(hinst);
        HANDLE t = CreateThread(nullptr, 0, Worker_Main, nullptr, 0, nullptr);
        if (t) CloseHandle(t);
        break;
    }
    case DLL_PROCESS_DETACH:
        // Process exit (reserved != NULL): threads are already gone, do nothing.
        // FreeLibrary: just signal; never wait under the loader lock.
        if (!reserved) Worker_RequestStop();
        // no wait, no log, nothing else (only when a motor of ours is running; otherwise nothing at all). The game
        // window's WM_DESTROY has normally stopped it already (cursorhide.cpp). Unproven on Windows (xinput may be detached first).
        else Rumble_ExitStop();
        break;
    }
    return TRUE;
}
