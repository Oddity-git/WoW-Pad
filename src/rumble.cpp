#include "rumble.h"
#include "controller.h"
#include "log.h"
#include <stdio.h>

// The fixed table (motor speeds 0-65535). Short and few, as the reference consoles do (ui-study/STUDY.md): the strongest is the
// death, the lightest the popup tick. Nothing here can be changed from the add-on, the ini or a saved file.
const RumblePulse kRumblePulses[RUMBLE_KINDS] = {
    /* RUMBLE_NONE    */ { "none",    0,     0,     0   },
    /* RUMBLE_HIT     */ { "hit",     26000, 14000, 160 },
    /* RUMBLE_DEATH   */ { "death",   42000, 30000, 350 },
    /* RUMBLE_CONTROL */ { "control", 14000, 30000, 220 },
    /* RUMBLE_POPUP   */ { "popup",   0,     22000, 120 },
};

namespace {
// the request (written by Rumble_Seen on any thread, taken by the worker)
volatile LONG  g_reqKind  = 0;
volatile DWORD g_reqAt    = 0;
volatile LONG  g_seenKind = 0;
volatile DWORD g_seenAt   = 0;
// the motors (worker thread; the window's UI thread only through Rumble_StopFromWindow, under the lock)
volatile LONG  g_lock     = 0;
volatile bool g_on   = false;   // a pulse of ours is running
volatile bool g_owed = false;   // a stop was refused (or a start failed half way): sent again until it passes
int   g_slot     = -1;      // the pulse's slot
int   g_kind     = 0;
DWORD g_startAt  = 0;
DWORD g_durMs    = 0;
DWORD g_retryAt  = 0;
DWORD g_owedSince = 0;    // when the owed stop was first refused
DWORD g_starts[kRumbleBurst] = {};   // the last pulse starts (0 = none), oldest first
int   g_lastSlot = -1;              // the pad's slot at the last update (an owed stop is also sent there)
bool  g_noApiLogged = false;

void Lock()   { while (InterlockedExchange(&g_lock, 1)) Sleep(0); }
void Unlock() { InterlockedExchange(&g_lock, 0); }

DWORD Now() { DWORD t = GetTickCount(); return t ? t : 1; }

const char* KindName(int k) { return (k > 0 && k < RUMBLE_KINDS) ? kRumblePulses[k].name : "?"; }

// under the lock
void StopLocked(const char* why, bool log) {
    if (!g_on && !g_owed) return;
    const bool wasOn = g_on;
    const DWORD ran = Now() - g_startAt;
    bool ok = Controller_SetVibration(g_slot, 0, 0);
    if (!ok && g_lastSlot >= 0 && g_lastSlot != g_slot) ok = Controller_SetVibration(g_lastSlot, 0, 0);
    g_on = false;
    if (!ok && !g_owed) g_owedSince = Now();
    g_owed = !ok;
    g_retryAt = Now();
    if (!log) return;
    if (ok && wasOn) Log_Write("RUMBLE stop (%s): %s pulse ended after %lu ms", why, KindName(g_kind), (unsigned long)ran);
    else if (ok)     Log_Write("RUMBLE stop sent again (%s): the motors are off", why);
    else             Log_Write("RUMBLE stop (%s): XInputSetState refused it (slot %d); sent again every %lu ms while a pad is connected",
                               why, g_slot, (unsigned long)kRumbleRetryMs);
}

void TimeCheckLocked() {
    if (!g_on) return;
    const DWORD ran = Now() - g_startAt;
    if (ran >= g_durMs) StopLocked("time up", true);
    else if (ran >= kRumbleMaxMs) StopLocked("the 400 ms cap", true);
}

int StartsWithin(DWORD now, DWORD ms) {
    int n = 0;
    for (int i = 0; i < kRumbleBurst; ++i) if (g_starts[i] && now - g_starts[i] < ms) ++n;
    return n;
}
DWORD LastStart() {
    DWORD last = 0;
    for (int i = 0; i < kRumbleBurst; ++i) if (g_starts[i] && (!last || (LONG)(g_starts[i] - last) > 0)) last = g_starts[i];
    return last;
}
void NoteStart(DWORD now) {
    for (int i = 0; i + 1 < kRumbleBurst; ++i) g_starts[i] = g_starts[i + 1];
    g_starts[kRumbleBurst - 1] = now;
}
} // namespace

void Rumble_Seen(int kind) {
    if (kind <= RUMBLE_NONE || kind >= RUMBLE_KINDS) return;
    const DWORD now = Now();
    const DWORD last = g_seenAt;
    const LONG lastKind = g_seenKind;
    g_seenAt = now;
    InterlockedExchange(&g_seenKind, kind);
    if (last && lastKind == kind && now - last < kRumbleSeenGapMs) return;   // the same mark, set again by the next frame
    g_reqAt = now;
    InterlockedExchange(&g_reqKind, kind);
}

void Rumble_TimeCheck() {
    if (!g_on) return;   // (read without the lock: only this thread starts a pulse)
    Lock();
    TimeCheckLocked();
    Unlock();
}

void Rumble_Update(int slot, bool on, const char* whyNot) {
    Lock();
    if (slot >= 0) g_lastSlot = slot;
    TimeCheckLocked();
    if (g_on && !on) StopLocked("rumble switched off", true);
    if (g_on && whyNot) StopLocked(whyNot, true);
    if (g_on && slot != g_slot) StopLocked(slot < 0 ? "the pad was unplugged" : "the pad changed slot", true);
    const DWORD now = Now();
    // an owed stop: again every kRumbleRetryMs while a pad is connected; with no pad, for kRumbleOwedNoPadMs (a stack that called
    // the pad gone while it was still there would otherwise keep it running until the replug)
    if (!g_on && g_owed && (slot >= 0 || now - g_owedSince < kRumbleOwedNoPadMs) && now - g_retryAt >= kRumbleRetryMs)
        StopLocked("owed", true);
    const LONG kind = InterlockedExchange(&g_reqKind, 0);
    if (kind > RUMBLE_NONE && kind < RUMBLE_KINDS) {
        const RumblePulse& p = kRumblePulses[kind];
        const DWORD age = now - g_reqAt;
        const DWORD last = LastStart();
        const char* drop = nullptr;
        char why[96];
        if (!on) drop = "rumble is off";
        else if (whyNot) drop = whyNot;
        else if (slot < 0) drop = "no pad";
        else if (age > kRumbleStaleMs) { snprintf(why, sizeof why, "its mark was seen %lu ms ago", (unsigned long)age); drop = why; }
        else if (g_on) drop = "a pulse is running";
        else if (g_owed) drop = "a stop is still owed";
        else if (last && now - last < kRumbleGapMs) { snprintf(why, sizeof why, "rate limit: %lu ms after the last pulse", (unsigned long)(now - last)); drop = why; }
        else if (StartsWithin(now, kRumbleBurstMs) >= kRumbleBurst) drop = "rate limit: 4 pulses in 10 s";
        if (drop) {
            Log_Write("RUMBLE request %s dropped (%s)", p.name, drop);
        } else if (!Controller_CanVibrate()) {
            if (!g_noApiLogged) { g_noApiLogged = true; Log_Write("RUMBLE request %s dropped (this XInput has no XInputSetState): rumble unavailable", p.name); }
        } else {
            const DWORD dur = p.ms < kRumbleMaxMs ? p.ms : kRumbleMaxMs;
            g_slot = slot;
            g_kind = (int)kind;
            g_startAt = now;
            g_durMs = dur;
            NoteStart(now);
            if (Controller_SetVibration(slot, p.low, p.high)) {
                g_on = true;
                Log_Write("RUMBLE pulse %s: motors %u / %u for %lu ms (slot %d)", p.name, (unsigned)p.low, (unsigned)p.high,
                          (unsigned long)dur, slot);
            } else {
                // refused: the motors' state is unknown, so a stop is owed (never a motor left on by a half-done call)
                g_owed = true;
                g_owedSince = now;
                g_retryAt = now;
                Log_Write("RUMBLE pulse %s: XInputSetState refused it (slot %d); a stop is sent to be sure", p.name, slot);
                StopLocked("after a refused start", true);
            }
        }
    }
    Unlock();
}

void Rumble_Stop(const char* why) {
    if (!g_on && !g_owed) return;
    Lock();
    StopLocked(why, true);
    Unlock();
}

void Rumble_StopFromWindow(const char* why) {
    if (!g_on) return;   // an owed stop is the worker's (it knows whether a pad is connected)
    Lock();
    StopLocked(why, true);
    Unlock();
}

void Rumble_ExitStop() {
    // Process exit: the other threads are gone (one may have died holding the lock: never wait for it), the loader lock is held.
    // Only for a motor of ours running now (at most 0.4 s of any session): an owed stop (a pad that went away) is no reason to call
    // into xinput under the loader lock at every exit.
    if (!g_on) return;
    Controller_SetVibration(g_slot, 0, 0);
    g_on = false;
}

bool Rumble_MotorOn() { return g_on; }
