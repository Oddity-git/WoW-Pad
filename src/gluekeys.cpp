// Only file times, the addon's SavedVariables write and the cursor hook are used:
// no game memory is read, nothing is written.
#include <windows.h>
#include <stdio.h>
#include "gluekeys.h"
#include "addonsettings.h"
#include "config.h"
#include "cursorhide.h"
#include "log.h"

namespace {
volatile LONG    g_on      = 0;
bool             g_enabled = false;
CRITICAL_SECTION g_lock;

const DWORD kPollMs = 500;
const char  kHeartbeat[] = "add-on heartbeat (its blank cursor)";

void Set(bool on, const char* why) {
    EnterCriticalSection(&g_lock);
    LONG want = on ? 1 : 0;
    if (InterlockedExchange(&g_on, want) != want)
        Log_Write("Glue keys %s: %s", on ? "on" : "off", why);
    LeaveCriticalSection(&g_lock);
}

bool LogMtime(const wchar_t* name, FILETIME* ft) {
    wchar_t p[MAX_PATH * 2];
    _snwprintf(p, MAX_PATH * 2, L"%lsLogs\\%ls", GameDirW(), name);
    p[MAX_PATH * 2 - 1] = 0;
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (!GetFileAttributesExW(p, GetFileExInfoStandard, &a)) return false;
    *ft = a.ftLastWriteTime;
    return true;
}

bool SameTime(const FILETIME& a, const FILETIME& b) {
    return a.dwLowDateTime == b.dwLowDateTime && a.dwHighDateTime == b.dwHighDateTime;
}

// When a file time happened, on the GetTickCount clock (from its age now).
DWORD TickOf(const FILETIME& ft) {
    FILETIME nowFt;
    GetSystemTimeAsFileTime(&nowFt);
    DWORD now = GetTickCount();
    ULARGE_INTEGER n, f;
    n.LowPart = nowFt.dwLowDateTime; n.HighPart = nowFt.dwHighDateTime;
    f.LowPart = ft.dwLowDateTime;    f.HighPart = ft.dwHighDateTime;
    if (f.QuadPart >= n.QuadPart) return now;
    ULONGLONG ageMs = (n.QuadPart - f.QuadPart) / 10000;
    if (ageMs > 0x7FFFFFFFull) ageMs = 0x7FFFFFFFull;
    return now - (DWORD)ageMs;
}

// a is not older than b (wrapping tick clock)
bool NotOlder(DWORD a, DWORD b) { return (LONG)(a - b) >= 0; }

enum Kind { EV_WORLD = GLUE_EV_WORLD, EV_GLUE = GLUE_EV_GLUE, EV_SAVED = GLUE_EV_SAVED };
typedef GlueEvent Event;

DWORD WINAPI GlueThread(LPVOID) {
    const Config& c = Config_Get();
    FILETIME fx = {}, gx = {}, sv = {}, f;
    bool hasFx = LogMtime(L"FrameXML.log", &fx);
    bool hasGx = LogMtime(L"GlueXML.log", &gx);
    DWORD blankTick = 0;
    LONG  blanks    = CursorHide_BlankCount(&blankTick);
    LONG  saves     = AddonSettings_WriteCount(&sv);
    GlueState st = {};
    st.lastTick = GetTickCount();       // newest sign applied (DLL start = glue)

    for (;;) {
        Sleep(kPollMs);
        Event ev[4];
        int n = 0;
        if (c.glueHeartbeat) {
            LONG b = CursorHide_BlankCount(&blankTick);
            if (b != blanks) { blanks = b; ev[n++] = { blankTick, EV_WORLD, kHeartbeat }; }
        }
        if (LogMtime(L"FrameXML.log", &f) && (!hasFx || !SameTime(f, fx))) {
            hasFx = true; fx = f;
            ev[n++] = { TickOf(f), EV_WORLD, "Logs\\FrameXML.log rewritten (world UI loaded)" };
        }
        if (LogMtime(L"GlueXML.log", &f) && (!hasGx || !SameTime(f, gx))) {
            hasGx = true; gx = f;
            ev[n++] = { TickOf(f), EV_GLUE, "Logs\\GlueXML.log rewritten (login / character screens loaded)" };
        }
        LONG s = AddonSettings_WriteCount(&sv);
        if (s != saves) { saves = s; ev[n++] = { TickOf(sv), EV_SAVED, "WowPad saved settings written" }; }
        GlueKeys_Step(st, ev, n, GetTickCount(), c.glueLogoutWaitMs);
    }
    return 0;
}
} // namespace

// Oldest first, so the newest sign decides; on EQUAL times a settings write goes BEFORE a world
// sign (a /reload writes the settings, then the world UI loads: the same millisecond must not leave
// the write last and arm the logout wait in the world). A write not newer than the last world sign
// already seen (also one found a poll later with the same time) arms nothing.
static bool Before(const GlueEvent& a, const GlueEvent& b) {
    if (a.tick != b.tick) return !NotOlder(a.tick, b.tick);
    return a.kind == GLUE_EV_SAVED && b.kind != GLUE_EV_SAVED;
}

void GlueKeys_Step(GlueState& st, GlueEvent* ev, int n, DWORD now, int logoutWaitMs) {
    for (int i = 1; i < n; ++i)
        for (int j = i; j > 0 && Before(ev[j], ev[j - 1]); --j) {
            GlueEvent t = ev[j]; ev[j] = ev[j - 1]; ev[j - 1] = t;
        }
    for (int i = 0; i < n; ++i) {
        const GlueEvent& e = ev[i];
        long ago = (long)(now - e.tick);
        if (!NotOlder(e.tick, st.lastTick)) {
            Log_Write("Glue: %s %ld ms ago, older than the last sign: ignored", e.why, ago);
            continue;
        }
        if (e.kind == GLUE_EV_SAVED) {
            if (GlueKeys_IsOn()) {
                Log_Write("Glue: %s %ld ms ago (glue keys already on)", e.why, ago);
            } else if (st.hasWorld && NotOlder(st.lastWorld, e.tick)) {
                Log_Write("Glue: %s %ld ms ago, not after the last world sign: no logout wait", e.why, ago);
            } else {
                st.pending = true;
                st.pendingAt = e.tick;
                Log_Write("Glue: %s %ld ms ago (logout or /reload): glue keys on in %d s unless the world UI comes back",
                          e.why, ago, logoutWaitMs / 1000);
            }
            continue;   // not a sign by itself: lastTick unchanged
        }
        st.lastTick = e.tick;
        if (e.kind == GLUE_EV_WORLD) {
            st.hasWorld = true;
            st.lastWorld = e.tick;
            if (st.pending && NotOlder(e.tick, st.pendingAt)) {
                st.pending = false;
                Log_Write("Glue: world UI back %ld ms after the settings write (a /reload)", (long)(e.tick - st.pendingAt));
            }
            if (GlueKeys_IsOn()) Set(false, e.why);
            else if (e.why != kHeartbeat) Log_Write("Glue: %s (glue keys already off)", e.why);   // the heartbeat repeats while peeking: not logged
        } else {
            st.pending = false;
            if (!GlueKeys_IsOn()) Set(true, e.why);
            else Log_Write("Glue: %s (glue keys already on)", e.why);
        }
    }
    if (st.pending && (long)(now - st.pendingAt) >= (long)logoutWaitMs) {
        st.pending = false;
        st.lastTick = now;
        char why[160];
        snprintf(why, sizeof(why), "WowPad saved its settings %d s ago and the world UI did not come back (logout)",
                 logoutWaitMs / 1000);
        Set(true, why);
    }
}

void GlueKeys_Start() {
    static bool started = false;
    if (started) return;
    started = true;
    InitializeCriticalSection(&g_lock);
    const Config& c = Config_Get();
    g_enabled = c.glueEnabled;
    if (!g_enabled) {
        Log_Write("Glue keys: off in wowpad.ini ([Glue] Enabled=0): the pad behaves as in WowPad 1.4.0 at the login screen");
        return;
    }
    Set(true, "DLL start (the game opens at the login screen)");
    Log_Write("Glue: watching Logs\\FrameXML.log, Logs\\GlueXML.log, WowPad saved settings%s; logout wait %d ms",
              c.glueHeartbeat ? ", add-on heartbeat" : "", c.glueLogoutWaitMs);
    HANDLE t = CreateThread(nullptr, 0, GlueThread, nullptr, 0, nullptr);
    if (t) { SetThreadPriority(t, THREAD_PRIORITY_BELOW_NORMAL); CloseHandle(t); }
    else Log_Write("Glue: could not start its thread: glue keys stay on until LB + RB + Start are held 3 s");
}

bool GlueKeys_IsOn() { return g_on != 0; }

void GlueKeys_TestInit(bool on) {
    static bool init = false;
    if (!init) { InitializeCriticalSection(&g_lock); init = true; }
    g_enabled = true;
    g_on = on ? 1 : 0;
}

void GlueKeys_ForceOff(const char* why) {
    if (!g_enabled) return;
    Set(false, why);
}
