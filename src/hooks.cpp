// hooks.cpp - LL keyboard/mouse hooks that notice real (non-WowPad) input.
// facts (a key or button is held, when the last one moved), never which key was typed, never in a file or log.
// (Hooks_ConfirmNow: a tagged F24 key-up must be seen by it first; no grace, not even at startup) and put in again on
// its own thread when it is lost (the system removed it or timed it out): ReinstallHooks, one log line each time.
// so inject.cpp can check each press at its delivery (it must be seen during its own SendInput); a press the hook did not
// see, or saw too late, is let go at once and marks input monitoring lost (Hooks_PressUnconfirmed). The probe itself is no
// confirmation either when its SendInput was slow (the hook may have been timed out: QA's probe-timeout case).
// ours it passes on; the game window takes one per stamped key down it receives, and drops one that has none
// (Hooks_ReceiveDrop, hooks.h): a key of ours that slipped past a hook that was gone never reaches a chat box.
// every key down of ours that it lets through (the key down itself still reaches the game, for its binding): no pad key
// ever types, whatever has the keyboard. Real keys are never touched.
#include <windows.h>
#include <stdlib.h>
#include "hooks.h"
#include "inject.h"
#include "log.h"
#ifndef WM_UNICHAR
#define WM_UNICHAR 0x0109
#endif
#ifndef WM_IME_CHAR
#define WM_IME_CHAR 0x0286
#endif
#ifndef UNICODE_NOCHAR
#define UNICODE_NOCHAR 0xFFFF
#endif

namespace {
volatile LONG g_realPress  = 0;
volatile LONG g_realTravel = 0;
volatile LONG g_realKeyTick = 0;
volatile LONG g_realKeySeen = 0;
volatile LONG g_kbOk = 0;
// a real keyboard key went down (not a mouse button), a real mouse button is held now (bits L R M X),
// and when the real mouse last moved.
volatile LONG g_realKeyPress = 0;
volatile LONG g_realButtons  = 0;
volatile LONG g_realMoveTick = 0;
volatile LONG g_realMoveSeen = 0;
volatile LONG g_realInputs   = 0;   // real key downs + mouse button downs / wheel steps (a counter, never which)
volatile LONG g_realButtonTick = 0;
// (a held Shift or a held W must not get our signals in the middle). Never logged, never written anywhere.
volatile LONG g_realDown[8]  = {};
POINT g_lastPt = { LONG_MIN, LONG_MIN };
volatile LONG g_staleDropped = 0;
// (2n counted our tagged keys instead, for its "3 of ours in a second and none seen" rule: gone with that rule)
volatile LONG g_probeSeen = 0;
volatile LONG g_hookThread = 0;
volatile LONG g_installs   = 0;
HHOOK   g_kbHook = nullptr;
HHOOK   g_msHook = nullptr;
HMODULE g_self   = nullptr;
const UINT kMsgReinstall = WM_APP + 0x57;   // a thread message to the hook thread: put the hooks in again
const UINT kMsgDebugDrop = WM_APP + 0x58;   // [Debug] DropKeyboardHookAfterS: take our keyboard hook out silently (rig test)
volatile LONG g_debugDropAck = 0;
// desktop mode they wake it): only that fact, never which key
volatile LONG g_realWakeKey = 0;
volatile LONG g_realOwnKey = 0;
bool (*g_isOwnKey)(BYTE vk) = nullptr;
volatile LONG g_realWakeTick = 0;
// steps; passed on or swallowed): a count, nothing else. inject.cpp reads it around each press's SendInput.
volatile LONG g_oursSeen = 0;
// keyboard hook passed on and the game window has not received yet, and when the last was given. Counts and times only.
volatile LONG g_credit[256]   = {};
volatile LONG g_creditAt[256] = {};
volatile LONG g_creditsGiven  = 0;   // all credits given so far
volatile LONG g_windowSeen    = 0;   // stamped key downs of ours the game window received with our tag
volatile LONG g_windowDropped = 0;   // ... dropped there (no credit)
volatile LONG g_inertSaid     = 0;
// the game thread's own (the window procedure): the character TranslateMessage made of a dropped key down
bool   g_dropChar   = false;
LPARAM g_dropCharLp = 0;
// control character: Enter / Esc / Tab are keys the game acts on, not text), and the characters dropped so far
bool   g_dropCharOurs = false;
volatile LONG g_charsDropped = 0;
void GiveCredit(DWORD vk) {
    vk &= 0xFF;
    DWORD now = GetTickCount();
    if (g_credit[vk] > 0 && now - (DWORD)g_creditAt[vk] > kCreditMaxMs) InterlockedExchange(&g_credit[vk], 0);   // void: old
    InterlockedExchange(&g_creditAt[vk], (LONG)now);
    InterlockedIncrement(&g_credit[vk]);
    LONG n = InterlockedIncrement(&g_creditsGiven);
    if (n == kInertAfter && g_windowSeen == 0 && !InterlockedExchange(&g_inertSaid, 1))
        Log_Write("RECEIVE check: %ld key presses of ours passed the hook and not one reached the game window with our tag: "
                  "the receive check cannot work here (the hook's own checks remain)", (long)n);
}
bool TakeCredit(DWORD vk, bool* tooOld) {   // tooOld: there was one, given more than kCreditMaxMs ago (now void)
    vk &= 0xFF;
    *tooOld = false;
    for (;;) {
        LONG n = g_credit[vk];
        if (n <= 0) return false;
        if (GetTickCount() - (DWORD)g_creditAt[vk] > kCreditMaxMs) { InterlockedExchange(&g_credit[vk], 0); *tooOld = true; return false; }
        if (InterlockedCompareExchange(&g_credit[vk], n - 1, n) == n) return true;
    }
}

bool IsOurs(ULONG_PTR extra, bool injected) {
    return extra == WOWPAD_INPUT_TAG || (extra & WOWPAD_STAMP_MASK) == WOWPAD_STAMP_TAG   // 2n: stamped
        || (extra & WOWPAD_STAMP_MASK) == WOWPAD_PROBE_TAG || injected;                    // 2p: the probe
}

// was allowed under (inject.cpp stamps it when the press gate said yes). The hooks see every event in the order
// it reaches the game, so a stamped press whose generation is not the current one comes AFTER a real key or click
// that the gate never saw (it arrived between the gate and SendInput): it is swallowed here, never delivered.
// Releases always pass (nothing may stay pressed).
bool StaleStamp(ULONG_PTR extra) {
    if ((extra & WOWPAD_STAMP_MASK) != WOWPAD_STAMP_TAG) return false;
    if ((LONG)(extra & 0xFFFF) == (g_realInputs & 0xFFFF)) return false;
    InterlockedIncrement(&g_staleDropped);
    return true;
}

LRESULT CALLBACK KbProc(int code, WPARAM wp, LPARAM lp) {
    if (code == HC_ACTION) {
        auto* k = (KBDLLHOOKSTRUCT*)lp;
        if ((k->dwExtraInfo & WOWPAD_STAMP_MASK) == WOWPAD_PROBE_TAG && k->vkCode == VK_F24)
            InterlockedExchange(&g_probeSeen, (LONG)(k->dwExtraInfo & 0xFFFF));
    }
    if (code == HC_ACTION && (wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN)) {
        auto* k = (KBDLLHOOKSTRUCT*)lp;
        if (!IsOurs(k->dwExtraInfo, k->flags & LLKHF_INJECTED)) {
            InterlockedExchange(&g_realPress, 1);
            InterlockedExchange(&g_realKeyPress, 1);
            InterlockedIncrement(&g_realInputs);
            if (k->vkCode == VK_F6) {
                InterlockedExchange(&g_realWakeTick, (LONG)GetTickCount());
                InterlockedExchange(&g_realWakeKey, 1);
            } else if (g_isOwnKey && g_isOwnKey((BYTE)k->vkCode)) {
                InterlockedExchange(&g_realOwnKey, 1);
            }
        } else {
            if ((k->dwExtraInfo & WOWPAD_STAMP_MASK) == WOWPAD_STAMP_TAG) InterlockedIncrement(&g_oursSeen);
            if (StaleStamp(k->dwExtraInfo)) return 1;
            if ((k->dwExtraInfo & WOWPAD_STAMP_MASK) == WOWPAD_STAMP_TAG) GiveCredit(k->vkCode);
        }
    }
    if (code == HC_ACTION && (wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN || wp == WM_KEYUP || wp == WM_SYSKEYUP)) {
        auto* k = (KBDLLHOOKSTRUCT*)lp;
        if (!IsOurs(k->dwExtraInfo, k->flags & LLKHF_INJECTED)) {
            InterlockedExchange(&g_realKeyTick, (LONG)GetTickCount());
            InterlockedExchange(&g_realKeySeen, 1);
            DWORD vk = k->vkCode & 0xFF;
            LONG bit = (LONG)(1u << (vk & 31));
            volatile LONG* w = &g_realDown[vk >> 5];
            bool down = wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN;
            LONG old, want;
            do { old = *w; want = down ? (old | bit) : (old & ~bit); }
            while (InterlockedCompareExchange(w, want, old) != old);
        }
    }
    return CallNextHookEx(nullptr, code, wp, lp);
}

LRESULT CALLBACK MsProc(int code, WPARAM wp, LPARAM lp) {
    if (code == HC_ACTION) {
        auto* m = (MSLLHOOKSTRUCT*)lp;
        if (!IsOurs(m->dwExtraInfo, m->flags & LLMHF_INJECTED)) {
            switch (wp) {
            case WM_MOUSEMOVE:
                if (g_lastPt.x != LONG_MIN)
                    InterlockedExchangeAdd(&g_realTravel, labs(m->pt.x - g_lastPt.x) + labs(m->pt.y - g_lastPt.y));
                g_lastPt = m->pt;
                InterlockedExchange(&g_realMoveTick, (LONG)GetTickCount());
                InterlockedExchange(&g_realMoveSeen, 1);
                break;
            case WM_LBUTTONDOWN: case WM_RBUTTONDOWN: case WM_MBUTTONDOWN:
            case WM_XBUTTONDOWN: case WM_MOUSEWHEEL: case WM_MOUSEHWHEEL:
                InterlockedExchange(&g_realPress, 1);
                InterlockedIncrement(&g_realInputs);
                break;
            }
            LONG bit = (wp == WM_LBUTTONDOWN || wp == WM_LBUTTONUP) ? 1 : (wp == WM_RBUTTONDOWN || wp == WM_RBUTTONUP) ? 2
                     : (wp == WM_MBUTTONDOWN || wp == WM_MBUTTONUP) ? 4 : (wp == WM_XBUTTONDOWN || wp == WM_XBUTTONUP) ? 8 : 0;
            if (bit) {
                InterlockedExchange(&g_realButtonTick, (LONG)GetTickCount());
                bool down = wp == WM_LBUTTONDOWN || wp == WM_RBUTTONDOWN || wp == WM_MBUTTONDOWN || wp == WM_XBUTTONDOWN;
                LONG old, want;
                do { old = g_realButtons; want = down ? (old | bit) : (old & ~bit); }
                while (InterlockedCompareExchange(&g_realButtons, want, old) != old);
            }
        } else if (wp == WM_MOUSEMOVE) {
            g_lastPt = m->pt; // our motion moves the pointer too; don't count it later
        } else if (wp == WM_LBUTTONDOWN || wp == WM_RBUTTONDOWN || wp == WM_MOUSEWHEEL) {
            if ((m->dwExtraInfo & WOWPAD_STAMP_MASK) == WOWPAD_STAMP_TAG) InterlockedIncrement(&g_oursSeen);
            if (StaleStamp(m->dwExtraInfo)) return 1;
        }
    }
    return CallNextHookEx(nullptr, code, wp, lp);
}

// through that thread's message loop). A hook the system removed is unhooked again first (that fails, harmlessly).
// The probe serial seen so far stays: only a probe sent after this can confirm the new hook (Hooks_ConfirmNow).
void ReinstallHooks() {
    if (g_kbHook) UnhookWindowsHookEx(g_kbHook);
    if (g_msHook) UnhookWindowsHookEx(g_msHook);
    g_kbHook = SetWindowsHookExW(WH_KEYBOARD_LL, KbProc, g_self, 0);
    g_msHook = SetWindowsHookExW(WH_MOUSE_LL, MsProc, g_self, 0);
    InterlockedExchange(&g_kbOk, g_kbHook ? 1 : 0);
    LONG n = InterlockedIncrement(&g_installs);
    if (n == 1)
        Log_Write("HOOK keyboard LL %s, mouse LL %s", g_kbHook ? "installed" : "FAILED", g_msHook ? "installed" : "FAILED");
    else
        Log_Write("HOOK reinstalled (%ld) after input monitoring was lost: keyboard LL %s, mouse LL %s; pad presses wait until "
                  "our probe is seen", (long)(n - 1), g_kbHook ? "installed" : "FAILED", g_msHook ? "installed" : "FAILED");
}

bool HookThreadMessage(UINT m) {
    if (m == kMsgReinstall) { ReinstallHooks(); return true; }
    if (m == kMsgDebugDrop) {   // the rig's way to provoke a hook removal under Wine (it never removes one by itself)
        if (g_kbHook) UnhookWindowsHookEx(g_kbHook);   // g_kbOk and g_kbHook left as they were: a SILENT removal
        Log_Write("DEBUG keyboard hook taken out on purpose ([Debug] DropKeyboardHookAfterS): the next pad press must be refused, "
                  "the hook put in again and confirmed by our probe before presses come back");
        InterlockedExchange(&g_debugDropAck, 1);
        return true;
    }
    return false;
}

DWORD WINAPI HookThread(LPVOID) {
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       (LPCWSTR)(void*)&KbProc, &g_self);
    ReinstallHooks();   // the first install (its log line as before 2p)
    // The thread's message queue exists from SetWindowsHookExW on; its id is published only now.
    InterlockedExchange(&g_hookThread, (LONG)GetCurrentThreadId());
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        if (!msg.hwnd && HookThreadMessage(msg.message)) continue;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}

bool  g_confirmed     = false;   // the last probe was seen
bool  g_unseenSaid    = false;   // "not seen" logged for this episode
DWORD g_lostProbeAt   = 0;       // last probe sent while not confirmed
DWORD g_lostProbeEvery = 0;      // the wait before the next one while not confirmed (0.25 s, doubling up to 4 s)
DWORD g_askAt         = 0;       // last reinstall request
DWORD g_askEvery      = 0;       // the wait before the next one (2 s, doubling up to 32 s; 0 = ask at once)
DWORD g_confirmedAt   = 0;       // first confirmation (the debug drop counts from there)
DWORD g_debugDropMs   = 0;       // [Debug] DropKeyboardHookAfterS in ms (0 = never)
bool  g_debugDropDone = false;
bool  g_debugAtProbe  = false;
bool  g_debugArmed    = false;
const DWORD kProbeWaitMs      = 15;    // SendInput returns after the hooks ran (Wine waits for the hook's reply); a margin
const DWORD kLostProbeEveryMs = 250;   // not confirmed: at most one probe this often at first (a refused press sends nothing more)
const DWORD kLostProbeMaxMs   = 4000;  // ... then less and less often, up to one every 4 s while it does not come back
const DWORD kAskFirstMs       = 2000;
const DWORD kAskMaxMs         = 32000;

void AskReinstall(DWORD now) {
    if (!g_hookThread) return;   // no hook thread (CreateThread failed): fail closed, nothing to ask
    if (g_askAt && now - g_askAt < g_askEvery) return;
    g_askAt = now ? now : 1;
    g_askEvery = !g_askEvery ? kAskFirstMs : (g_askEvery < kAskMaxMs ? g_askEvery * 2 : kAskMaxMs);
    if (!PostThreadMessageW((DWORD)g_hookThread, kMsgReinstall, 0, 0))
        Log_Write("HOOK reinstall request not delivered to the hook thread (asked again later)");
}
} // namespace

void Hooks_Start() {
    HANDLE t = CreateThread(nullptr, 0, HookThread, nullptr, 0, nullptr);
    if (t) CloseHandle(t);
}

bool Hooks_TakeRealPress()       { return InterlockedExchange(&g_realPress, 0) != 0; }
long Hooks_TakeRealMouseTravel() { return InterlockedExchange(&g_realTravel, 0); }

bool Hooks_LastRealKey(unsigned long* tick) {
    if (!g_realKeySeen) return false;
    *tick = (unsigned long)(DWORD)g_realKeyTick;
    return true;
}
bool Hooks_KeyboardOk() { return g_kbOk != 0; }

bool Hooks_TakeRealKey()       { return InterlockedExchange(&g_realKeyPress, 0) != 0; }
LONG Hooks_RealInputCount()    { return g_realInputs; }

// (GetAsyncKeyState) and that we did not press counts, whether the mouse hook saw it or not (a hook that failed
// or dropped the event); a bit the hook set but the system says is up is a button-up the hook missed: forgotten.
// The hook runs before the system updates its own state: a bit set less than kFreshMs ago is trusted as it is.
const LONG kFreshMs = 100;
bool Hooks_RealButtonHeld() {
    static const int kVk[4] = { VK_LBUTTON, VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1 };
    bool held = false;
    bool fresh = (LONG)(GetTickCount() - (DWORD)g_realButtonTick) < kFreshMs;
    for (int i = 0; i < 4; ++i) {
        bool sys = (GetAsyncKeyState(kVk[i]) & 0x8000) != 0 || (i == 3 && (GetAsyncKeyState(VK_XBUTTON2) & 0x8000) != 0);
        bool ours = (i == 0 && Inject_ButtonHeld(MOUSE_LEFT)) || (i == 1 && Inject_ButtonHeld(MOUSE_RIGHT));
        LONG bit = 1 << i;
        if (sys && (!ours || (g_realButtons & bit))) held = true;   // a person's (or the person's and ours)
        if (!sys && (g_realButtons & bit) && fresh) held = true;      // just pressed: the system may not know yet
        if (!sys && (g_realButtons & bit) && !fresh) {
            LONG old, want;
            do { old = g_realButtons; want = old & ~bit; } while (InterlockedCompareExchange(&g_realButtons, want, old) != old);
        }
    }
    return held;
}

// after 5 s and the deferred mode signal went out under it). A key the hook saw go down counts until the hook
// sees it go up, or until the system's own state (GetAsyncKeyState) says it is up (a key-up the hook missed: a
// slow hook skipped by the system, or the key let go while another window had the keyboard). Shift, Ctrl, Alt
// and the Windows keys also count when only the system saw them go down (held when the game came to the front).
bool Hooks_RealKeyHeld() {
    bool any = false;
    bool fresh = g_realKeySeen && (LONG)(GetTickCount() - (DWORD)g_realKeyTick) < kFreshMs;
    for (int i = 0; i < 8; ++i) {
        LONG bits = g_realDown[i];
        for (int b = 0; bits && b < 32; ++b) {
            LONG bit = (LONG)(1u << b);
            if (!(bits & bit)) continue;
            bits &= ~bit;
            int vk = i * 32 + b;
            if (fresh || (GetAsyncKeyState(vk) & 0x8000) || Inject_IsHeld((BYTE)vk)) { any = true; continue; }
            volatile LONG* w = &g_realDown[i];
            LONG old, want;
            do { old = *w; want = old & ~bit; } while (InterlockedCompareExchange(w, want, old) != old);
        }
    }
    if (any) return true;
    // whatever the hook remembered (a key-down the hook missed: the hook removed, timed out or skipped). Our own
    // keys are left out: held by us, or pressed / let go by us in the last kFreshMs (the system's state may still
    // show our release a moment). Mouse buttons are Hooks_RealButtonHeld's. (Wine answers GetAsyncKeyState from a
    // per-thread copy refreshed about every 50 ms, so the 240 questions per call cost little.)
    for (int vk = 0x08; vk <= 0xFE; ++vk) {
        if (vk == VK_XBUTTON1 || vk == VK_XBUTTON2 || vk == 0xE7 /* VK_PACKET */) continue;
        if (!(GetAsyncKeyState(vk) & 0x8000)) continue;
        if (Inject_IsHeld((BYTE)vk) || Inject_KeyRecent((BYTE)vk, (DWORD)kFreshMs)) continue;
        return true;
    }
    return false;
}

// let presses through between a removal and its detection, and with no limit before the hook had seen one of ours):
// asked by the press gate before EVERY press of ours (mapper.cpp PadMayPress). A tagged key-UP of F24 (a key the game
// never receives; never a press) goes out first; true only if the keyboard hook saw THAT probe (SendInput returns after
// the low-level hooks were called: Wine's send_hardware_message waits for the hook's reply; a short wait as a margin).
// No grace: at startup nothing is allowed before a probe was seen. Not seen = the hook is gone (removed or timed out
// by the system, or never called): false (no press: fail closed), logged once per episode, and the hook thread is asked
// to put the hooks in again (at once, then after 2, 4, 8... up to 32 s while that does not help); presses come back only
// when a later probe is seen ("confirmed", logged). While not confirmed, at most one probe every 0.25 s, then 0.5, 1, 2,
// 4 s (a hook that never comes back costs one key-up every 4 s while the pad or the owed "desktop" asks).
bool Hooks_ConfirmNow() {
    DWORD now = GetTickCount();
    if (!g_confirmed && g_lostProbeAt && now - g_lostProbeAt < g_lostProbeEvery) { AskReinstall(now); return false; }
    DWORD sentAt = GetTickCount();
    LONG serial = g_kbOk ? Inject_ProbeRelease() : 0;
    DWORD took = GetTickCount() - sentAt;
    static DWORD s_slowestProbe = 0;          // ... the slowest so far, logged at each new maximum from 50 ms on
    if (serial && took >= 50 && took > s_slowestProbe) {
        s_slowestProbe = took;
        Log_Write("HOOK keyboard: our probe took %lu ms to pass the hooks (the slowest so far; above %lu ms it is no confirmation)",
                  (unsigned long)took, (unsigned long)kSlowSendMs);
    }
    bool seen = serial != 0 && g_probeSeen == serial;
    for (DWORD w = 0; serial && !seen && w < kProbeWaitMs; ++w) { Sleep(1); seen = g_probeSeen == serial; }
    // nothing: the hook saw it, but its call may have been timed out (the system then removes the hook, or passes events on
    // without its verdict), so the next press could reach the game unchecked (kSlowSendMs: inject.h)
    bool slow = seen && took > kSlowSendMs;
    if (slow) seen = false;
    if (seen && g_debugArmed) {
        g_debugArmed = false;
        InterlockedExchange(&g_debugDropAck, 0);
        PostThreadMessageW((DWORD)g_hookThread, kMsgDebugDrop, 0, 0);
        for (DWORD w = 0; !g_debugDropAck && w < 200; ++w) Sleep(1);
        Log_Write("DEBUG ([Debug] DropKeyboardHookAtProbe) the keyboard hook was taken out right after our probe was seen (%s): the "
                  "press that follows passes no hook; the delivery check must let it go at once", g_debugDropAck ? "done" : "not confirmed in 200 ms");
    }
    if (seen) {
        if (!g_confirmed) {
            Log_Write("HOOK keyboard: our probe was seen: input monitoring confirmed, pad presses allowed");
            if (!g_confirmedAt) g_confirmedAt = now ? now : 1;
        }
        g_confirmed = true;
        g_unseenSaid = false;
        g_lostProbeAt = 0;
        g_lostProbeEvery = 0;
        g_askAt = 0; g_askEvery = 0;
        return true;
    }
    if (g_confirmed || !g_unseenSaid) {
        if (slow)
            Log_Write("HOOK keyboard: our probe (an F24 key-up) took %lu ms to pass the hooks (more than %lu ms: the hook may have "
                      "been timed out): input monitoring %s, no pad presses (fail closed)", (unsigned long)took,
                      (unsigned long)kSlowSendMs, g_confirmed ? "lost" : "not confirmed");
        else
            Log_Write("HOOK keyboard: our probe (an F24 key-up) was %s: input monitoring %s, no pad presses (fail closed)",
                      serial ? "not seen by the hook" : "not sent (no hook installed or SendInput refused)",
                      g_confirmed ? "lost" : "not confirmed");
    }
    g_confirmed = false;
    g_unseenSaid = true;
    g_lostProbeAt = now ? now : 1;
    g_lostProbeEvery = !g_lostProbeEvery ? kLostProbeEveryMs : (g_lostProbeEvery < kLostProbeMaxMs ? g_lostProbeEvery * 2 : kLostProbeMaxMs);
    AskReinstall(now);
    return false;
}

bool Hooks_MonitoringOk() { return g_kbOk != 0 && g_confirmed; }

// that the hooks did not see during its own SendInput (the hook was removed or skipped between our probe and that press) or
// saw only after a slow call (it may have been timed out: its verdict did not count) reached the game UNCHECKED. inject.cpp
// has let it go already; here: input monitoring is lost from now on (no press until a NEW probe is seen, the first one not
// before kLostProbeEveryMs), one log line per lost episode, and the hook thread is asked at once to put the hooks in again.
LONG Hooks_OursSeen() { return g_oursSeen; }
void Hooks_PressUnconfirmed(const char* what, DWORD tookMs, bool seen) {
    DWORD now = GetTickCount();
    if (g_confirmed || !g_unseenSaid) {
        if (seen)
            Log_Write("HOOK delivery: %s of ours took %lu ms to pass the hooks (more than %lu ms: the hook may have been timed "
                      "out): let go at once; input monitoring lost, no pad presses until our probe is seen again",
                      what ? what : "a press", (unsigned long)tookMs, (unsigned long)kSlowSendMs);
        else
            Log_Write("HOOK delivery: %s of ours was NOT seen by the hook when it was delivered (the hook is gone): let go at "
                      "once; input monitoring lost, no pad presses until our probe is seen again", what ? what : "a press");
    }
    g_confirmed = false;
    g_unseenSaid = true;
    g_lostProbeAt = now ? now : 1;
    g_lostProbeEvery = kLostProbeEveryMs;
    g_askAt = 0; g_askEvery = 0;   // ask the hook thread at once (then 2, 4, 8 ... s while it does not help)
    AskReinstall(now);
    for (int i = 0; i < 256; ++i) InterlockedExchange(&g_credit[i], 0);
}

// procedure (cursorhide.cpp), for keyboard messages only.
// are acted on as keys; a dead key always prepares text)
bool IsTextChar(UINT msg, WPARAM wp) {
    if (msg == WM_DEADCHAR || msg == WM_SYSDEADCHAR) return true;
    if (msg == WM_UNICHAR && wp == UNICODE_NOCHAR) return false;   // the system asking whether WM_UNICHAR is understood
    return wp >= 0x20 && wp != 0x7F;
}
bool Hooks_ReceiveDrop(UINT msg, WPARAM wp, LPARAM lp, ULONG_PTR extra) {
    if (msg == WM_CHAR || msg == WM_SYSCHAR || msg == WM_DEADCHAR || msg == WM_SYSDEADCHAR || msg == WM_UNICHAR || msg == WM_IME_CHAR) {
        // the character of a key down of ours: its lParam's high word is that key down's (scan code and flags; the WM_CHAR
        // documentation: it "applies only to the most recent WM_KEYDOWN message that precedes the posting")
        if (!g_dropChar || ((DWORD)lp >> 16) != ((DWORD)g_dropCharLp >> 16)) return false;
        if (g_dropCharOurs && !IsTextChar(msg, wp)) return false;
        if (g_dropCharOurs && InterlockedIncrement(&g_charsDropped) == 1)
            Log_Write("TEXT check: the character of a key of ours was dropped at the game window (pad keys never type; the key "
                      "itself still reached the game)");
        return true;
    }
    if (msg != WM_KEYDOWN && msg != WM_SYSKEYDOWN) {
        if (msg == WM_KEYUP || msg == WM_SYSKEYUP) g_dropChar = false;   // key-ups always pass
        return false;
    }
    g_dropChar = false;
    g_dropCharOurs = false;
    if ((extra & WOWPAD_STAMP_MASK) != WOWPAD_STAMP_TAG) return false;   // not a press of ours: real input is never touched
    BYTE vk = (BYTE)(wp & 0xFF);
    if (InterlockedIncrement(&g_windowSeen) == 1)
        Log_Write("RECEIVE check: a key press of ours reached the game window with our tag (the receive check works here)");
    bool tooOld = false;
    if (TakeCredit(vk, &tooOld)) {   // it passed our hook: delivered (2s: its character, if any, is not)
        g_dropChar = true;
        g_dropCharOurs = true;
        g_dropCharLp = lp;
        return false;
    }
    if (!Inject_PressRecent(vk, kCreditMaxMs)) {   // no key down of ours of that key lately: not ours (2s: its character neither)
        g_dropChar = true;
        g_dropCharOurs = true;
        g_dropCharLp = lp;
        return false;
    }
    g_dropChar = true;
    g_dropCharLp = lp;
    LONG n = InterlockedIncrement(&g_windowDropped);
    if (tooOld)   // our hook did pass it, but the game read it more than kCreditMaxMs later (a stalled game: a loading screen)
        Log_Write("RECEIVE check: a key press of ours reached the game window more than %lu ms after our hook passed it (the game "
                  "was stalled): dropped there as unchecked, with its character (%ld so far)", (unsigned long)kCreditMaxMs, (long)n);
    else
        Log_Write("RECEIVE check: a key press of ours reached the game window WITHOUT our hook's check (the hook was gone or "
                  "timed out): dropped there, with its character (%ld so far)", (long)n);
    return true;
}

void Hooks_SetDebugDrop(DWORD ms) { g_debugDropMs = ms; }
void Hooks_SetDebugDropAtProbe(bool on) { g_debugAtProbe = on; }
void Hooks_DebugPoll() {
    if (!g_debugDropMs || g_debugDropDone || !g_confirmedAt || !g_hookThread) return;
    if (GetTickCount() - g_confirmedAt < g_debugDropMs) return;
    g_debugDropDone = true;
    if (g_debugAtProbe) { g_debugArmed = true; return; }
    PostThreadMessageW((DWORD)g_hookThread, kMsgDebugDrop, 0, 0);
}

LONG Hooks_StaleDropped() { return g_staleDropped; }
void Hooks_SetOwnKeys(bool (*isOwn)(BYTE vk)) { g_isOwnKey = isOwn; }
bool Hooks_TakeRealWakeKey() { return InterlockedExchange(&g_realWakeKey, 0) != 0; }
bool Hooks_TakeRealOwnKey() { return InterlockedExchange(&g_realOwnKey, 0) != 0; }
DWORD Hooks_LastRealWakeTick() { return (DWORD)g_realWakeTick; }

bool Hooks_LastRealButton(unsigned long* tick) {
    if (!g_realButtonTick) return false;
    *tick = (unsigned long)(DWORD)g_realButtonTick;
    return true;
}

bool Hooks_LastRealMouseMove(unsigned long* tick) {
    if (!g_realMoveSeen) return false;
    *tick = (unsigned long)(DWORD)g_realMoveTick;
    return true;
}
