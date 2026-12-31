// signals.cpp - signal key table and the key presses that send a signal.
// PAGED (signals.h): page key F11 and / or F12 held, a data key F1..F9 tapped, the page key(s) let go.
// to it whenever no page is held, in both modes): a page re-binding that comes late can never send it to the
// player's own F6 action, and F12 is the player's again in desktop mode.
#include "signals.h"
#include "inject.h"

#define PA  PAGE_A
#define PB  PAGE_B
#define PAB (PAGE_A | PAGE_B)

const SignalKey kSignals[SIG_COUNT] = {
    // never the player's; see signals.h for why each one) or a DATA key sent only while a page key (F6 = page A, F7 = page B,
    // both = page AB) is held, which the add-on binds under that page in both modes.
    /* SIG_DPAD_UP        */ { "NUMPAD8",            VK_NUMPAD8,  0 },
    /* SIG_DPAD_DOWN      */ { "NUMPAD2",            VK_NUMPAD2,  0 },
    /* SIG_DPAD_LEFT      */ { "NUMPAD4",            VK_NUMPAD4,  0 },
    /* SIG_DPAD_RIGHT     */ { "NUMPAD6",            VK_NUMPAD6,  0 },
    /* SIG_A              */ { "NUMPAD1",            VK_NUMPAD1,  0 },
    /* SIG_B              */ { "NUMPAD3",            VK_NUMPAD3,  0 },
    /* SIG_X              */ { "NUMPAD7",            VK_NUMPAD7,  0 },
    /* SIG_Y              */ { "NUMPAD9",            VK_NUMPAD9,  0 },
    // four of them with a default binding: TOGGLERUN, minimap zoom, VEHICLEEXIT, JUMP)
    /* SIG_LT_ON          */ { "F6+F9",              VK_F9,       PA },
    /* SIG_LT_OFF         */ { "F6+F11",             VK_F11,      PA },
    /* SIG_RT_ON          */ { "F6+F12",             VK_F12,      PA },
    /* SIG_RT_OFF         */ { "F6+NUMPAD0",         VK_NUMPAD0,  PA },
    /* SIG_INTERACT       */ { "F6+NUMPAD5",         VK_NUMPAD5,  PA },
    /* SIG_L3             */ { "F6+NUMPADDIVIDE",    VK_DIVIDE,   PA },
    /* SIG_CAM_ACTIVE     */ { "F6+F8",              VK_F8,       PA },
    /* SIG_LB             */ { "F6+F1",              VK_F1,       PA },
    /* SIG_RB             */ { "F6+F2",              VK_F2,       PA },
    /* SIG_ZOOM_ON        */ { "F6+F3",              VK_F3,       PA },
    /* SIG_ZOOM_OFF       */ { "F6+F4",              VK_F4,       PA },
    /* SIG_CAM_IDLE       */ { "F6+F5",              VK_F5,       PA },
    /* SIG_START          */ { "F7+F1",              VK_F1,       PB },
    /* SIG_BACK_TAP       */ { "F7+F2",              VK_F2,       PB },
    /* SIG_BACK_HOLD      */ { "F7+F3",              VK_F3,       PB },
    // never sent by the DLL (the add-on navigates with the slot keys)
    /* SIG_NAV_UP         */ { "NONE",               0,           0 },
    /* SIG_NAV_DOWN       */ { "NONE",               0,           0 },
    /* SIG_NAV_LEFT       */ { "NONE",               0,           0 },
    /* SIG_NAV_RIGHT      */ { "NONE",               0,           0 },
    /* SIG_NAV_CONFIRM    */ { "NONE",               0,           0 },
    /* SIG_NAV_BACK       */ { "NONE",               0,           0 },
    /* SIG_MODE_CONTROLLER*/ { "F6",                 VK_F6,       0 },
    /* SIG_MODE_DESKTOP   */ { "F7+F6",              VK_F6,       PB },
    /* SIG_POINTER_ON     */ { "F7+F8",              VK_F8,       PB },
    /* SIG_POINTER_OFF    */ { "F7+F9",              VK_F9,       PB },
    /* SIG_WALK_TOGGLE    */ { "F6+F7+NUMPAD0",      VK_NUMPAD0,  PAB },
    /* SIG_LB_FLICK_DOWN  */ { "F7+F11",             VK_F11,      PB },
    /* SIG_LB_FLICK_UP    */ { "F7+F12",             VK_F12,      PB },
    /* SIG_RB_FLICK_DOWN  */ { "F7+NUMPAD0",         VK_NUMPAD0,  PB },
    /* SIG_RB_FLICK_UP    */ { "F7+NUMPAD5",         VK_NUMPAD5,  PB },
    /* SIG_RING_DIR_0     */ { "F6+F7+F1",           VK_F1,       PAB },
    /* SIG_RING_DIR_1     */ { "F6+F7+F2",           VK_F2,       PAB },
    /* SIG_RING_DIR_2     */ { "F6+F7+F3",           VK_F3,       PAB },
    /* SIG_RING_DIR_3     */ { "F6+F7+F4",           VK_F4,       PAB },
    /* SIG_RING_DIR_4     */ { "F6+F7+F5",           VK_F5,       PAB },
    /* SIG_RING_DIR_5     */ { "F6+F7+F8",           VK_F8,       PAB },
    /* SIG_RING_DIR_6     */ { "F6+F7+F9",           VK_F9,       PAB },
    /* SIG_RING_DIR_7     */ { "F6+F7+F11",          VK_F11,      PAB },
    /* SIG_RING_DIR_8     */ { "F6+F7+F12",          VK_F12,      PAB },
    // Delete / Home / End, which move the text cursor and DELETE text in a focused edit box, and have default bindings:
    // PITCHUP / PITCHDOWN / PREVVIEW / NEXTVIEW)
    /* SIG_MOVE_FORWARD   */ { "NUMPADMULTIPLY",     VK_MULTIPLY, 0 },
    /* SIG_MOVE_BACK      */ { "NUMPADDECIMAL",      VK_DECIMAL,  0 },
    /* SIG_MOVE_LEFT      */ { "NUMPADMINUS",        VK_SUBTRACT, 0 },
    /* SIG_MOVE_RIGHT     */ { "NUMPADPLUS",         VK_ADD,      0 },
    /* SIG_PAD_ENTER      */ { "F6+F7+NUMPAD5",      VK_NUMPAD5,  PAB },
    /* SIG_HOLD_FIRE      */ { "F7+F4",              VK_F4,       PB },
    // key under page B the add-on binds it in both modes: WowPadNoop in desktop mode, like every data key)
    /* SIG_WHEEL_CLOSE    */ { "F7+F5",              VK_F5,       PB },
    /* SIG_PAD_ENTER_GO   */ { "F6+F7+ENTER",        VK_RETURN,   PAB },
    /* SIG_RING_USE       */ { "F6+F7+NUMPADDIVIDE", VK_DIVIDE,   PAB },
};

bool Signal_Down(Signal s) {
    const SignalKey& k = kSignals[s];
    if (k.page) return Signal_Tap(s); // a paged signal is never held
    return k.vk && Inject_Key(k.vk, true);
}

void Signal_Up(Signal s) {
    const SignalKey& k = kSignals[s];
    if (!k.page && k.vk) Inject_Key(k.vk, false);
}

static void (*g_wait)(DWORD) = nullptr;
void Signal_SetWait(void (*wait)(DWORD ms)) { g_wait = wait; }
static void Wait(DWORD ms) { if (g_wait) g_wait(ms); else Sleep(ms); }
static bool (*g_abort)() = nullptr;
void Signal_SetAbort(bool (*abort)()) { g_abort = abort; }
static bool Abort() { return g_abort && g_abort(); }
static DWORD g_pageSettle = 40;
void Signal_SetPageSettle(DWORD ms) { g_pageSettle = ms; }

static void Release(const SignalKey& k, bool data) {
    if (data) Inject_Key(k.vk, false);
    if (k.page & PAGE_B) Inject_Key(kPageKeyB, false);
    if (k.page & PAGE_A) Inject_Key(kPageKeyA, false);
}
static bool PageDown(const SignalKey& k, BYTE vk) {
    if (!Inject_Key(vk, true)) { Release(k, false); return false; }
    Wait(5);
    if (Abort()) { Release(k, false); return false; }
    return true;
}

bool Signal_IsOwnKey(BYTE vk) {
    if (!vk) return false;
    if (vk == kPageKeyA || vk == kPageKeyB) return true;
    for (int i = 0; i < SIG_COUNT; ++i) if (!kSignals[i].page && kSignals[i].vk == vk) return true;
    return false;
}

bool Signal_Tap(Signal s) {
    const SignalKey& k = kSignals[s];
    if (!k.vk || Abort()) return false;
    if (!k.page) {
        if (!Inject_Key(k.vk, true)) return false;
        Wait(15);
        Inject_Key(k.vk, false);
        return true;
    }
    // Paged: the page key(s) down, the data key tapped, the page key(s) up. No modifier, ever.
    if ((k.page & PAGE_A) && !PageDown(k, kPageKeyA)) return false;
    if ((k.page & PAGE_B) && !PageDown(k, kPageKeyB)) return false;
    if (g_pageSettle > 5) {   // the add-on's re-binding must be in place before the data key
        Wait(g_pageSettle - 5);
        if (Abort()) { Release(k, false); return false; }
    }
    if (!Inject_Key(k.vk, true)) { Release(k, false); return false; }
    Wait(15);
    if (Abort()) { Release(k, true); return true; }     // the data key already went down: sent, cut short
    Inject_Key(k.vk, false);
    Wait(5);
    Release(k, false);
    return true;
}

bool Signal_TapMany(const Signal* s, int n) {
    if (n <= 0) return true;
    const SignalKey& k0 = kSignals[s[0]];
    for (int i = 1; i < n; ++i) if (kSignals[s[i]].page != k0.page) { for (int j = 0; j < n; ++j) if (!Signal_Tap(s[j])) return false; return true; }
    if (!k0.page) { for (int j = 0; j < n; ++j) if (!Signal_Tap(s[j])) return false; return true; }
    if (!k0.vk || Abort()) return false;
    if ((k0.page & PAGE_A) && !PageDown(k0, kPageKeyA)) return false;
    if ((k0.page & PAGE_B) && !PageDown(k0, kPageKeyB)) return false;
    if (g_pageSettle > 5) {
        Wait(g_pageSettle - 5);
        if (Abort()) { Release(k0, false); return false; }
    }
    for (int i = 0; i < n; ++i) {
        const SignalKey& k = kSignals[s[i]];
        if (!Inject_Key(k.vk, true)) { Release(k0, false); return false; }
        Wait(15);
        if (Abort()) { Release(k, true); return false; }   // this one went down: cut short; the rest is not sent
        Inject_Key(k.vk, false);
        Wait(5);
    }
    Release(k0, false);
    return true;
}
