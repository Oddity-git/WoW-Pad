// inject.cpp - synthetic input via SendInput (default) or PostMessage.
//
// SendInput reaches the game under Proton, including relative motion during
// mouselook. PostMessage mode ([Inject] Mode=PostMessage) is a fallback:
// keys/clicks are posted to the game window and motion uses SetCursorPos.
// the low-level hook must have seen it during its own SendInput, quickly; else it is let go at once (inject.h).
#include "inject.h"
#include "gamewindow.h"
#include "log.h"

static InjectMode g_mode = INJECT_SENDINPUT;
static bool       g_keys[256];
static bool       g_btn[2];
static bool       g_loggedFail = false;
// press, motion or wheel step is sent only while the game window is in front (checked at every
// event, so focus lost during a wait between the keys of a signal stops the rest). Releases of
// keys / buttons we hold are always sent. A release SendInput refused stays owed (g_keys /
// g_btn stay true) and is retried by Inject_RetryReleases (every poll) and Inject_ReleaseAll.
static bool       g_blockLogged = false;
static bool       g_relFailLogged = false;
static bool       g_owedKey[256];   // a release SendInput refused (the key is still down in the game)
static bool       g_owedBtn[2];

void Inject_SetMode(InjectMode m) {
    // keyboard hook's checks: probe, stamp); said once in wowpad.log.
    if (m == INJECT_POSTMESSAGE) {
        Log_Write("Injection mode: PostMessage asked in wowpad.ini, not used in this build (a posted press would skip the keyboard "
                  "hook's real-input check): SendInput instead");
        m = INJECT_SENDINPUT;
    }
    g_mode = m;
    Log_Write("Injection mode: %s", m == INJECT_SENDINPUT ? "SendInput" : "PostMessage");
}

static bool Send(INPUT* in) {
    if (SendInput(1, in, sizeof(INPUT)) == 1) return true;
    if (!g_loggedFail) {
        g_loggedFail = true;
        Log_Write("SendInput failed (error %lu): the pad cannot send keys", (unsigned long)GetLastError());
    }
    return false;
}

static bool (*g_pressGate)() = nullptr;
void Inject_SetPressGate(bool (*gate)()) { g_pressGate = gate; }
static LONG (*g_gen)() = nullptr;
void Inject_SetGeneration(LONG (*gen)()) { g_gen = gen; }
static ULONG_PTR PressTag() { return g_gen ? (WOWPAD_STAMP_TAG | ((ULONG_PTR)g_gen() & 0xFFFF)) : WOWPAD_INPUT_TAG; }
static DWORD g_keyAt[256];
static LONG g_probeSerial = 0;
LONG Inject_ProbeRelease() {
    if (g_mode != INJECT_SENDINPUT) return 0;
    g_probeSerial = g_probeSerial % 0xFFFF + 1;   // 1..65535, never 0
    INPUT in = {};
    in.type           = INPUT_KEYBOARD;
    in.ki.wVk         = VK_F24;
    in.ki.wScan       = (WORD)MapVirtualKeyW(VK_F24, MAPVK_VK_TO_VSC);
    in.ki.dwFlags     = KEYEVENTF_KEYUP;
    in.ki.dwExtraInfo = WOWPAD_PROBE_TAG | (ULONG_PTR)g_probeSerial;
    return Send(&in) ? g_probeSerial : 0;
}
bool Inject_KeyRecent(BYTE vk, DWORD ms) { DWORD t = g_keyAt[vk]; return t && GetTickCount() - t < ms; }
static volatile DWORD g_pressTry[256];
bool Inject_PressRecent(BYTE vk, DWORD ms) { DWORD t = g_pressTry[vk]; return t && GetTickCount() - t < ms; }

static LONG (*g_seen)() = nullptr;
static void (*g_unconfirmed)(const char*, DWORD, bool) = nullptr;
void Inject_SetDeliveryCheck(LONG (*seen)(), void (*unconfirmed)(const char* what, DWORD tookMs, bool seen)) {
    g_seen = seen;
    g_unconfirmed = unconfirmed;
}
// Sends one PRESS and says whether it was delivered AND confirmed: *sent = SendInput took it (the event reached the system).
static DWORD g_slowestPress = 0;   // the slowest press SendInput so far (logged at each new maximum from 50 ms on)
static bool SendPress(INPUT* in, const char* what, bool* sent) {
    LONG before = g_seen ? g_seen() : 0;
    DWORD t0 = GetTickCount();
    *sent = Send(in);
    if (!*sent || !g_seen) return *sent;
    DWORD took = GetTickCount() - t0;
    if (took >= 50 && took > g_slowestPress) {
        g_slowestPress = took;
        Log_Write("Inject: %s of ours took %lu ms to pass the hooks (the slowest so far; above %lu ms it is no confirmation)",
                  what, (unsigned long)took, (unsigned long)kSlowSendMs);
    }
    bool seen = g_seen() != before;
    for (DWORD w = 0; !seen && w < kDeliveryWaitMs; ++w) { Sleep(1); seen = g_seen() != before; }
    if (seen && took <= kSlowSendMs) return true;
    if (g_unconfirmed) g_unconfirmed(what, took, seen);
    return false;
}

static bool MayPress() {
    if (g_pressGate && !g_pressGate()) return false;
    if (g_mode != INJECT_SENDINPUT) return true;   // PostMessage targets the game window itself
    if (GameWindow_IsForeground()) return true;
    if (!g_blockLogged) { g_blockLogged = true; Log_Write("Inject: game not in front: new presses dropped (releases still sent)"); }
    return false;
}

// whatever is in front, PostMessage mode uses SetCursorPos on the desktop's pointer): only with the game
// window in front, whatever the injection mode.
static bool g_moveBlockLogged = false;
static bool MayMovePointer() {
    if (GameWindow_IsForeground()) return true;
    if (!g_moveBlockLogged) { g_moveBlockLogged = true; Log_Write("Inject: game not in front: pointer motion dropped"); }
    return false;
}

static void OweRelease(bool* owed) {
    *owed = true;
    if (!g_relFailLogged) { g_relFailLogged = true; Log_Write("Inject: a key release was refused; retried every poll"); }
}

static bool IsExtendedVk(BYTE vk) {
    switch (vk) {
    case VK_LEFT: case VK_RIGHT: case VK_UP: case VK_DOWN:
    case VK_INSERT: case VK_DELETE: case VK_HOME: case VK_END:
    case VK_PRIOR: case VK_NEXT: case VK_DIVIDE: case VK_RCONTROL: case VK_RMENU:
        return true;
    }
    return false;
}

bool Inject_Key(BYTE vk, bool down) {
    if (vk && down && g_owedKey[vk]) { g_owedKey[vk] = false; return true; }
    if (!vk) return false;
    if (g_keys[vk] == down) return true;
    if (down && !MayPress()) return false;
    UINT sc  = MapVirtualKeyW(vk, MAPVK_VK_TO_VSC);
    bool ext = IsExtendedVk(vk);

    if (g_mode == INJECT_SENDINPUT) {
        INPUT in = {};
        in.type           = INPUT_KEYBOARD;
        in.ki.wVk         = vk;
        in.ki.wScan       = (WORD)sc;
        in.ki.dwFlags     = (down ? 0 : KEYEVENTF_KEYUP) | (ext ? KEYEVENTF_EXTENDEDKEY : 0);
        in.ki.dwExtraInfo = down ? PressTag() : WOWPAD_INPUT_TAG;
        bool sent = false;
        if (down) { DWORD t = GetTickCount(); g_pressTry[vk] = t ? t : 1; }
        bool ok = down ? SendPress(&in, "a key press", &sent) : (sent = Send(&in));
        if (sent) { DWORD t = GetTickCount(); g_keyAt[vk] = t ? t : 1; }
        if (sent) { g_keys[vk] = down; if (!down) g_owedKey[vk] = false; }
        else if (!down) {
            g_owedKey[vk] = true;
            if (!g_relFailLogged) { g_relFailLogged = true; Log_Write("Inject: a key release was refused; retried every poll"); }
        }
        if (down && sent && !ok) Inject_Key(vk, false);
        return ok;
    } else {
        // posted (no window right now, or PostMessage refused it) keeps the key held and owed: retried
        // every poll (Inject_RetryReleases) and by Inject_ReleaseAll, never forgotten.
        HWND h = GameWindow_Get();
        LPARAM lp = 1 | ((LPARAM)(sc & 0xFF) << 16) | (ext ? (1L << 24) : 0);
        if (!down) lp |= (LPARAM)0xC0000000u; // previous-state + transition bits
        bool ok = h && PostMessageW(h, down ? WM_KEYDOWN : WM_KEYUP, vk, lp);
        if (ok) { DWORD t = GetTickCount(); g_keyAt[vk] = t ? t : 1; }
        if (ok) { g_keys[vk] = down; if (!down) g_owedKey[vk] = false; }
        else if (!down) OweRelease(&g_owedKey[vk]);
        return ok;
    }
}

bool Inject_MouseButton(MouseBtn b, bool down) {
    if (down && g_owedBtn[b]) { g_owedBtn[b] = false; return true; }
    if (g_btn[b] == down) return true;
    if (down && !MayPress()) return false;

    if (g_mode == INJECT_SENDINPUT) {
        INPUT in = {};
        in.type           = INPUT_MOUSE;
        in.mi.dwFlags     = b == MOUSE_LEFT ? (down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP)
                                            : (down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP);
        in.mi.dwExtraInfo = down ? PressTag() : WOWPAD_INPUT_TAG;
        bool sent = false;
        bool ok = down ? SendPress(&in, "a mouse button press", &sent) : (sent = Send(&in));
        if (sent) { g_btn[b] = down; if (!down) g_owedBtn[b] = false; }
        else if (!down) g_owedBtn[b] = true;                            // a refused release stays owed
        if (down && sent && !ok) Inject_MouseButton(b, false);
        return ok;
    } else {
        HWND h = GameWindow_Get();
        bool ok = false;
        if (h) {
            POINT p; GetCursorPos(&p); ScreenToClient(h, &p);
            bool other = g_btn[b == MOUSE_LEFT ? MOUSE_RIGHT : MOUSE_LEFT];
            WPARAM mk = ((b == MOUSE_LEFT ? down : other) ? MK_LBUTTON : 0) | ((b == MOUSE_RIGHT ? down : other) ? MK_RBUTTON : 0);
            UINT msg = b == MOUSE_LEFT ? (down ? WM_LBUTTONDOWN : WM_LBUTTONUP)
                                       : (down ? WM_RBUTTONDOWN : WM_RBUTTONUP);
            ok = PostMessageW(h, msg, mk, MAKELPARAM(p.x, p.y)) != 0;
        }
        if (ok) { g_btn[b] = down; if (!down) g_owedBtn[b] = false; }
        else if (!down) OweRelease(&g_owedBtn[b]);
        return ok;
    }
}

void Inject_MouseMove(int dx, int dy) {
    if (!dx && !dy) return;
    if (!MayMovePointer()) return;
    if (g_mode == INJECT_SENDINPUT) {
        INPUT in = {};
        in.type           = INPUT_MOUSE;
        in.mi.dx          = dx;
        in.mi.dy          = dy;
        in.mi.dwFlags     = MOUSEEVENTF_MOVE;
        in.mi.dwExtraInfo = WOWPAD_INPUT_TAG;
        Send(&in);
    } else {
        POINT p;
        GetCursorPos(&p);
        SetCursorPos(p.x + dx, p.y + dy);
    }
}

void Inject_MouseWheel(int notches) {
    if (!notches) return;
    if (!MayPress()) return;
    if (g_mode == INJECT_SENDINPUT) {
        INPUT in = {};
        in.type           = INPUT_MOUSE;
        in.mi.mouseData   = (DWORD)(notches * WHEEL_DELTA);
        in.mi.dwFlags     = MOUSEEVENTF_WHEEL;
        in.mi.dwExtraInfo = PressTag();
        bool sent = false;
        SendPress(&in, "a wheel step", &sent);
    } else {
        HWND h = GameWindow_Get();
        if (!h) return;
        POINT p; GetCursorPos(&p);
        PostMessageW(h, WM_MOUSEWHEEL, MAKEWPARAM(0, (short)(notches * WHEEL_DELTA)), MAKELPARAM(p.x, p.y));
    }
}

// only walked while one is). Called every poll by the mapper.
static bool AnyHeld() {
    for (int vk = 0; vk < 256; ++vk) if (g_keys[vk]) return true;
    return g_btn[0] || g_btn[1];
}
bool Inject_AnyHeld() { return AnyHeld(); }
bool Inject_IsHeld(BYTE vk) { return g_keys[vk] || g_owedKey[vk]; }
bool Inject_ButtonHeld(MouseBtn b) { return g_btn[b] || g_owedBtn[b]; }

// the game window in front, whatever the injection mode. ClipCursor confines the pointer for a moment
// (Wayland / XWayland only lets a program move a confined pointer); the clip the game had is put back.
bool Inject_PlacePointer(long x, long y, DWORD holdMs) {
    if (!MayMovePointer()) return false;
    RECT old;
    bool hadClip = GetClipCursor(&old) != 0;
    RECT box = { x, y, x + 1, y + 1 };
    ClipCursor(&box);
    SetCursorPos((int)x, (int)y);
    if (holdMs) Sleep(holdMs);
    ClipCursor(hadClip ? &old : nullptr);
    return true;
}

void Inject_RetryReleases() {
    static bool any = false;
    for (int vk = 0; vk < 256; ++vk) if (g_owedKey[vk]) { any = true; Inject_Key((BYTE)vk, false); }
    for (int b = 0; b < 2; ++b) if (g_owedBtn[b]) { any = true; Inject_MouseButton((MouseBtn)b, false); }
    (void)any;
}

void Inject_ReleaseAll() {
    for (int vk = 0; vk < 256; ++vk)
        if (g_keys[vk]) Inject_Key((BYTE)vk, false);
    Inject_MouseButton(MOUSE_LEFT, false);
    Inject_MouseButton(MOUSE_RIGHT, false);
}
