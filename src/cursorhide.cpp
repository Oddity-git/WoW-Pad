// cursorhide.cpp - SetCursor hook, window subclass and cast-cursor detection.
#include "cursorhide.h"
#ifndef WM_UNICHAR
#define WM_UNICHAR 0x0109
#endif
#ifndef WM_IME_CHAR
#define WM_IME_CHAR 0x0286
#endif
#include "log.h"
#include "rumble.h"
#include <tlhelp32.h>
#include <string.h>
#include <stdint.h>
#include <stdio.h>

namespace {
const UINT     WM_WOWPAD_CURSOR = WM_APP + 0x5750;
const UINT_PTR TIMER_ID         = 0x5750;
const UINT     TIMER_MS         = 15;

HWND          g_hwnd     = nullptr;
WNDPROC       g_origProc = nullptr;
bool (*g_recv)(UINT, WPARAM, LPARAM, ULONG_PTR) = nullptr;
volatile LONG g_hide     = 0;

// WoW (and its D3D layer) re-set the attack cursor many times a second; the
// only flicker-free way is to intercept those calls. We patch the SetCursor
// entry in each loaded module's import table (no game memory addresses).
typedef HCURSOR(WINAPI* SetCursor_t)(HCURSOR);
SetCursor_t g_realSetCursor = nullptr;
volatile HCURSOR g_wanted = nullptr;   // what the game last asked for

// Ground targeting: while a spell waits for its location, the game shows its
// "cast" cursor (a blue glowing hand). Every cursor the game sets is checked
// for it by its look: about two thirds of the pixels visible, average colour
// blue (measured under Proton: 667 of 1024 pixels, average 5a7f93). The normal
// pointer is grey and the others are brown/grey, so nothing else matches.
//
// Aiming stays on from the first cast cursor until a cursor of another shape
// appears: over an invalid spot the game shows the same hand greyed out
// ("unable to cast"), which has the same shape. A fully transparent cursor is
// WowPad's own blank one: the addon sets it while you aim with a window open,
// meaning "menu: leave the buttons alone" (it never sets it while aiming in the world).
volatile LONG  g_aiming    = 0;
volatile DWORD g_aimAt     = 0;   // last cast cursor seen (safety: aiming expires after 30 s)
volatile LONG  g_aimShape  = 0;   // visible pixels of the cast cursor
volatile DWORD g_blankAt   = 0;   // last time the addon's blank cursor was set
volatile LONG  g_curImage  = -1;  // catalogue number of the last cursor (for the log)
volatile LONG  g_blankCount = 0;
volatile DWORD g_wheelAt   = 0;
volatile DWORD g_markAt    = 0;
// (CursorHide_Poll, worker thread), not only in the calls that reach our SetCursor hook. Rig
// menu cursor in any log so far; the catalogue logs every new image at first sight, with no
// timing condition, so a missed time window does not explain it. Cause NOT proven. Two
// readings fit the log: (a) the add-on's textures reach the screen by a path that skips the
// patched import tables (GetCursorInfo showed a new handle about 15 times a second with the
// wheel open in later sessions: something re-created the cursor); (b) the game draws add-on
// cursor textures itself (software cursor) and the OS cursor is none (hCursor 0 was read with
// the wheel open in the first session, before the DLL hid anything). The poll catches (a); the
// "seen by" / "not readable" lines tell the next run which one it is. The wheel no longer needs
// it: Start arms the angle path (mapper.cpp WheelPath). g_lock: HasMark's catalogue and pixel
// buffer are shared by the hook (game thread) and the poll (worker thread).
volatile LONG  g_lock      = 0;
HCURSOR        g_pollLast  = nullptr;  // last on-screen cursor the poll classified
bool           g_pollWheel = false;    // ... and whether it was the wheel cursor
DWORD          g_pollAt    = 0;
volatile LONG  g_badLogged = 0;

// Debug aid: catalogue of distinct cursor images, each logged once as
// "Cursor image #n" (helps tune the detection if another client's cursors
// look different).
uint32_t g_imgHash[64];
int      g_imgCount = 0;

void LogUnreadable(int bit, const char* why, long w, long h, const char* from) {
    LONG old = g_badLogged;
    if (old & bit) return;
    g_badLogged = old | bit;
    Log_Write("Cursor image not readable (%s): %s, %ldx%ld", from, why, w, h);
}

// shape, whichever way round the game wrote it), w x h, from GetIconInfo's hbmMask (a 1-bit bitmap, h tall for a colour cursor, 2h for
// a two-colour one: its top half is the AND mask). false = not readable (then only the colour bitmap counts). Lock held.
static BYTE g_maskBuf[256 * 512 * 4];
static unsigned char g_maskOn[256 * 256];
bool ReadMask(HBITMAP mask, int w, int h, long* minority) {
    *minority = 0;
    if (!mask) return false;
    BITMAP mb;
    if (!GetObjectW(mask, sizeof(mb), &mb) || mb.bmWidth != w || !(mb.bmHeight == h || mb.bmHeight == 2 * h)) return false;
    const int mh = mb.bmHeight;
    BITMAPINFO bi = {};
    bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
    bi.bmiHeader.biWidth = w;
    bi.bmiHeader.biHeight = -mh;   // top-down: the AND mask is the top h rows
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    HDC dc = GetDC(nullptr);
    const bool got = GetDIBits(dc, mask, 0, mh, g_maskBuf, &bi, DIB_RGB_COLORS) == mh;
    ReleaseDC(nullptr, dc);
    if (!got) return false;
    long black = 0;
    for (int k = 0; k < w * h; ++k) {
        const BYTE* p = g_maskBuf + k * 4;
        g_maskOn[k] = (p[0] + p[1] + p[2]) < 384 ? 1 : 0;   // 0 bit (black) = « the colour shows here »
        black += g_maskOn[k];
    }
    if (black * 2 > (long)w * h) for (int k = 0; k < w * h; ++k) g_maskOn[k] = !g_maskOn[k];   // the minority is the shape
    *minority = black * 2 > (long)w * h ? (long)w * h - black : black;
    return true;
}

// the colour bitmap's alpha cut at 128, else the AND mask; the catalogue's hash and line include the mask
bool HasMark(HCURSOR c, long* visible, bool* wheel, const char* from, int* rumble) {
    ICONINFO ii;
    *visible = -1;
    *wheel = false;
    *rumble = 0;
    if (!GetIconInfo(c, &ii)) { LogUnreadable(1, "GetIconInfo failed", 0, 0, from); return false; }
    bool mark = false;
    if (!ii.hbmColor) LogUnreadable(2, "no colour bitmap (a two-colour cursor)", 0, 0, from);
    if (!ii.hbmColor && ii.hbmMask) {
        // top half is the AND mask). The marks are read from it directly; a recognised mark gives *visible a value (so the callers
        // do not drop it as « not readable »); anything else stays unreadable as before (-1), never the blank, never aiming
        BITMAP mb;
        if (GetObjectW(ii.hbmMask, sizeof(mb), &mb) && mb.bmWidth >= 8 && mb.bmWidth <= 256 && mb.bmHeight >= 16 &&
            mb.bmHeight <= 512 && (mb.bmHeight % 2) == 0) {
            long maskN = -1;
            if (ReadMask(ii.hbmMask, mb.bmWidth, mb.bmHeight / 2, &maskN)) {
                *rumble = CursorHide_MarkFromBits(g_maskOn, mb.bmWidth, mb.bmHeight / 2);
                if (*rumble) *visible = 1024;   // not the blank (0), not a cast cursor (mark stays false)
            }
        }
    }
    if (ii.hbmColor) {
        BITMAP bm;
        bool got = GetObjectW(ii.hbmColor, sizeof(bm), &bm) != 0;
        if (got && !(bm.bmWidth >= 8 && bm.bmWidth <= 256 && bm.bmHeight >= 8 && bm.bmHeight <= 256))
            LogUnreadable(4, "size out of 8..256", bm.bmWidth, bm.bmHeight, from);
        if (got && bm.bmWidth >= 8 && bm.bmWidth <= 256 &&
            bm.bmHeight >= 8 && bm.bmHeight <= 256) {
            int w = bm.bmWidth, h = bm.bmHeight;
            BITMAPINFO bi = {};
            bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
            bi.bmiHeader.biWidth = w;
            bi.bmiHeader.biHeight = -h;          // top-down
            bi.bmiHeader.biPlanes = 1;
            bi.bmiHeader.biBitCount = 32;
            bi.bmiHeader.biCompression = BI_RGB;
            static BYTE buf[256 * 256 * 4];
            static unsigned char onC[256 * 256];
            HDC dc = GetDC(nullptr);
            if (GetDIBits(dc, ii.hbmColor, 0, h, buf, &bi, DIB_RGB_COLORS) == h) {
                unsigned long sr = 0, sg = 0, sb = 0, n = 0;
                uint32_t hv = 2166136261u;
                for (int k = 0; k < w * h; ++k) {
                    const BYTE* p = buf + k * 4;
                    for (int j = 0; j < 4; ++j) { hv ^= p[j]; hv *= 16777619u; }
                    onC[k] = p[3] > 128 ? 1 : 0;
                    if (p[3] > 128) { sb += p[0]; sg += p[1]; sr += p[2]; ++n; }
                }
                unsigned long total = (unsigned long)(w * h);
                *visible = (long)(n * 1024 / total);   // per 32x32
                unsigned long r = n ? sr / n : 0, g = n ? sg / n : 0, b = n ? sb / n : 0;
                // Cast cursor: 50-80 % visible, blue clearly above red, above green.
                mark = n * 10 >= total * 5 && n * 10 <= total * 8 && b >= r + 40 && b >= g + 10 && b >= 0x60;
                *wheel = CursorHide_IsWheelMark(*visible, r, g, b);
                // colour bitmap of an add-on texture comes all zero on this client). The mask also goes into the catalogue's hash, so an
                // image that differs from another only by its mask gets its own line (R0: « mask N »)
                long maskN = -1;
                *rumble = CursorHide_MarkFromBits(onC, w, h);
                if (ReadMask(ii.hbmMask, w, h, &maskN)) {
                    if (!*rumble) *rumble = CursorHide_MarkFromBits(g_maskOn, w, h);
                    for (int k = 0; k < w * h; ++k) { hv ^= g_maskOn[k]; hv *= 16777619u; }
                }
                if (*rumble && (mark || *wheel)) *rumble = 0;   // never both (cannot happen with the shipped images; defensive)
                int idx = -1;
                for (int i = 0; i < g_imgCount; ++i) if (g_imgHash[i] == hv) { idx = i; break; }
                if (idx < 0 && g_imgCount < 64) idx = g_imgCount;
                g_curImage = idx;
                if (idx == g_imgCount && g_imgCount < 64) {
                    g_imgHash[g_imgCount++] = hv;
                    char what[48] = "";
                    if (*rumble) snprintf(what, sizeof what, " = WowPad rumble mark %d", *rumble);
                    Log_Write("Cursor image #%d: %dx%d, %lu visible, average %02lx%02lx%02lx, mask %ld%s (seen by %s)",
                              g_imgCount - 1, w, h, n, r, g, b, maskN, mark ? " = cast cursor (aiming)" :
                              *wheel ? " = WowPad wheel cursor (main menu open)" : what, from);
                }
            } else {
                LogUnreadable(8, "GetDIBits failed", w, h, from);
            }
            ReleaseDC(nullptr, dc);
        }
        DeleteObject(ii.hbmColor);
    }
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    return mark;
}

void Lock()   { while (InterlockedExchange(&g_lock, 1)) Sleep(0); }
void Unlock() { InterlockedExchange(&g_lock, 0); }

void Classify(HCURSOR c) {
    if (!c) return;                        // hidden: tells us nothing
    long n;
    bool wheel = false;
    int rumble = 0;
    Lock();
    bool cast = HasMark(c, &n, &wheel, "the SetCursor hook", &rumble);
    Unlock();
    if (n < 0 && !rumble) return;          // couldn't read it
    // only while it peeks, in place of the blank cursor, for 0.35 s now
    if (rumble) {
        DWORD t = GetTickCount();
        g_markAt = t ? t : 1;
        Rumble_Seen(rumble);
        return;
    }
    if (wheel) {
        DWORD t = GetTickCount();
        g_wheelAt = t ? t : 1;
        return;
    }
    if (n == 0) {   // WowPad's blank
        DWORD t = GetTickCount();
        g_blankAt = t ? t : 1;
        InterlockedIncrement(&g_blankCount);
        return;
    }
    if (cast) {
        if (!g_aiming) Log_Write("Aiming: cast cursor up");
        g_aiming = 1;
        g_aimShape = n;
        { DWORD t = GetTickCount(); g_aimAt = t ? t : 1; }
        return;
    }
    if (g_aiming) {
        long d = n - g_aimShape;
        if (d < 0) d = -d;
        if (d * 10 <= g_aimShape) return;  // same hand, greyed out: still aiming
        g_aiming = 0;
        Log_Write("Aiming: over (cursor image #%ld)", (long)g_curImage);
    }
}

HCURSOR WINAPI HookedSetCursor(HCURSOR c) {
    g_wanted = c;
    Classify(c);
    return g_realSetCursor(g_hide ? nullptr : c);
}

int PatchModule(HMODULE mod) {
    auto* base = (BYTE*)mod;
    auto* dos = (IMAGE_DOS_HEADER*)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return 0;
    auto* nt = (IMAGE_NT_HEADERS*)(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) return 0;
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir.VirtualAddress) return 0;
    int patched = 0;
    for (auto* imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; ++imp) {
        if (_stricmp((char*)(base + imp->Name), "user32.dll") != 0) continue;
        auto* thunk = (IMAGE_THUNK_DATA*)(base + imp->FirstThunk);
        for (; thunk->u1.Function; ++thunk) {
            if ((void*)thunk->u1.Function != (void*)g_realSetCursor) continue;
            DWORD old;
            if (VirtualProtect(&thunk->u1.Function, sizeof(void*), PAGE_READWRITE, &old)) {
                thunk->u1.Function = (ULONG_PTR)HookedSetCursor;
                VirtualProtect(&thunk->u1.Function, sizeof(void*), old, &old);
                ++patched;
            }
        }
    }
    return patched;
}

void PatchAllModules() {
    g_realSetCursor = (SetCursor_t)GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetCursor");
    if (!g_realSetCursor) return;
    HMODULE self = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       (LPCWSTR)(void*)&PatchAllModules, &self);
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, GetCurrentProcessId());
    if (snap == INVALID_HANDLE_VALUE) return;
    MODULEENTRY32W me = {};
    me.dwSize = sizeof(me);
    int total = 0;
    for (BOOL ok = Module32FirstW(snap, &me); ok; ok = Module32NextW(snap, &me)) {
        if (me.hModule == self) continue;
        int n = PatchModule(me.hModule);
        if (n) {
            char name[MAX_PATH * 3];
            if (WideCharToMultiByte(CP_UTF8, 0, me.szModule, -1, name, sizeof(name), nullptr, nullptr) <= 0)
                lstrcpynA(name, "(module name not convertible)", sizeof(name));
            name[sizeof(name) - 1] = 0;
            Log_Write("Cursor hide: hooked SetCursor in %s", name);
            total += n;
        }
    }
    CloseHandle(snap);
    if (!total) Log_Write("Cursor hide: no module imports SetCursor directly (subclass only)");
}

LRESULT CALLBACK Proc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
    // a key down of ours that did not pass our hook, and the character made of it, never reach the game; every real key,
    // every key-up and every other message goes on unchanged
    if (((msg >= WM_KEYDOWN && msg <= WM_SYSDEADCHAR) || msg == WM_UNICHAR || msg == WM_IME_CHAR) && g_recv &&
        g_recv(msg, wp, lp, (ULONG_PTR)GetMessageExtraInfo())) return 0;
    bool hide = g_hide != 0;
    // stops it too at its next update; this is the earlier of the two, and the window is gone before the process ends)
    if ((msg == WM_ACTIVATEAPP && !wp) || msg == WM_DESTROY)
        Rumble_StopFromWindow(msg == WM_DESTROY ? "the game window was closed" : "the game left the front");
    switch (msg) {
    case WM_WOWPAD_CURSOR:
        if (hide) { SetCursor(nullptr); SetTimer(h, TIMER_ID, TIMER_MS, nullptr); }  // backup if a call bypasses the hook
        else {
            // Showing again: do what a real mouse touch does. Put back the
            // cursor the game wanted and let it re-apply its own (WM_SETCURSOR).
            KillTimer(h, TIMER_ID);
            if (g_wanted) SetCursor(g_wanted);
            POINT p; GetCursorPos(&p);
            CallWindowProcW(g_origProc, h, WM_SETCURSOR, (WPARAM)h, MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
            ScreenToClient(h, &p);
            PostMessageW(h, WM_MOUSEMOVE, 0, MAKELPARAM(p.x, p.y));
        }
        return 0;
    case WM_TIMER:
        if (wp == TIMER_ID) {
            if (hide) SetCursor(nullptr); else KillTimer(h, TIMER_ID);
            return 0;
        }
        break;
    case WM_SETCURSOR:
        if (hide && LOWORD(lp) == HTCLIENT) { SetCursor(nullptr); return TRUE; }
        break;
    }
    return CallWindowProcW(g_origProc, h, msg, wp, lp);
}
} // namespace

void CursorHide_Install(HWND hwnd) {
    if (!hwnd || hwnd == g_hwnd) return;
    WNDPROC orig = (WNDPROC)SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)Proc);
    if (!orig) { Log_Write("Cursor hide: could not subclass the game window (%lu)", GetLastError()); return; }
    g_origProc = orig;
    g_hwnd = hwnd;
    Log_Write("Cursor hide: installed");
    PatchAllModules();
}

bool CursorHide_IsOn() { return g_hide != 0; }
void CursorHide_SetReceiveFilter(bool (*filter)(UINT, WPARAM, LPARAM, ULONG_PTR)) { g_recv = filter; }

// A spell is waiting for its location: the game's cursor is the cast cursor.
// (The game sets a new cursor as soon as targeting ends, placed or not.)
bool CursorHide_GroundTargeting() {
    if (g_aiming && GetTickCount() - g_aimAt > 30000) g_aiming = 0;
    return g_aiming != 0;
}

// The addon set its blank cursor in the last 300 ms (a window is open).
bool CursorHide_MenuVeto() {
    DWORD at = g_blankAt;
    return at && GetTickCount() - at < 300;
}

bool CursorHide_BlankRecent() {
    if (CursorHide_MenuVeto()) return true;
    DWORD at = g_markAt;
    return at && GetTickCount() - at < 300;
}

LONG CursorHide_BlankCount(DWORD* lastTick) {
    if (lastTick) *lastTick = g_blankAt;
    return g_blankCount;
}

// a new handle is read once (catalogue line "seen by the screen poll"); while the same handle stays
// on the screen and it is the wheel cursor, the wheel stays "seen". Only the wheel is decided here:
// aiming and the blank cursor keep their hook-only meaning (no change for them).
void CursorHide_Poll() {
    DWORD now = GetTickCount();
    if (now - g_pollAt < kWheelPollMs) return;
    g_pollAt = now;
    CURSORINFO ci = {};
    ci.cbSize = sizeof(ci);
    if (!GetCursorInfo(&ci) || !ci.hCursor) return;
    if (ci.hCursor != g_pollLast) {
        if (InterlockedExchange(&g_lock, 1)) return;   // the hook is reading one: next poll
        long n;
        bool wheel = false;
        int rumble = 0;
        HasMark(ci.hCursor, &n, &wheel, "the screen poll", &rumble);
        Unlock();
        if (n < 0) return;                 // not readable (destroyed meanwhile?): try again next poll
        g_pollLast = ci.hCursor;
        g_pollWheel = wheel;
        if (rumble) Rumble_Seen(rumble);
    }
    if (g_pollWheel) g_wheelAt = now ? now : 1;
}

bool CursorHide_WheelRecent() {
    DWORD at = g_wheelAt;
    return at && GetTickCount() - at < kWheelMarkMs;
}

void CursorHide_Set(bool hide) {
    if (InterlockedExchange(&g_hide, hide ? 1 : 0) == (hide ? 1 : 0)) return;
    if (g_hwnd) PostMessageW(g_hwnd, WM_WOWPAD_CURSOR, 0, 0);
}
