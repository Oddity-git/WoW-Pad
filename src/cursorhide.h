// cursorhide.h - hide WoW's cursor while the crosshair "peeks", and watch the
// cursors the game sets (ground-target aiming, the addon's blank cursor).
//
// WoW keeps re-applying its own hand/sword cursor over anything an addon sets,
// so the DLL hooks SetCursor in the game's import tables and subclasses the
// game window (runs in WoW's UI thread). While hiding is on it blanks the
// cursor: in the SetCursor hook, on WM_SETCURSOR, on a short timer, and
// immediately when hiding starts.
// DLL's OWN stamped key downs that did not pass the DLL's hook (and their character); never real input, never a key-up.
#pragma once
#include <windows.h>

void CursorHide_Install(HWND hwnd);   // once the game window exists (idempotent)
// (WM_KEYDOWN .. WM_SYSDEADCHAR) with GetMessageExtraInfo of that message; true = the message is dropped there (the game
// never gets it). worker.cpp sets hooks.cpp Hooks_ReceiveDrop; nullptr (the default) = every message passes as before.
#ifndef WOWPAD_RECEIVE_CHECK
#define WOWPAD_RECEIVE_CHECK 1
#endif
void CursorHide_SetReceiveFilter(bool (*filter)(UINT msg, WPARAM wp, LPARAM lp, ULONG_PTR extra));
void CursorHide_Set(bool hide);
bool CursorHide_IsOn();
// A spell is waiting for its location (the game shows its cast cursor).
bool CursorHide_GroundTargeting();
// The addon says a window is open (it keeps setting its blank cursor while you aim).
bool CursorHide_MenuVeto();
// fresh only while the crosshair peeks in the world (no window open).
// cursor, for 0.35 s now: the peek's X right-click must not lapse during it). MenuVeto (aiming) is the blank cursor only.
bool CursorHide_BlankRecent();
// when last (GetTickCount). The addon also shows it briefly after every loading
// screen: the glue-keys heartbeat (gluekeys.cpp).
LONG CursorHide_BlankCount(DWORD* lastTick);
// kWheelMarkMs (the wheel is open): the right stick then picks a wedge by its
// angle (mapper.cpp UpdateWheel) instead of moving the pointer.
bool CursorHide_WheelRecent();
// a 4x4 opaque block, green; every pixel's colour green so scaling keeps it.
// visible = opaque pixels per 1024 (as HasMark counts them), r g b = their average.
// Nothing else the game shows is that small and that green: blank = 0 visible,
// the menu cursor = 1, the game's own cursors hundreds, the cast cursor 50-80 %.
inline bool CursorHide_IsWheelMark(long visible, unsigned long r, unsigned long g, unsigned long b) {
    return visible >= 8 && visible <= 40 && g >= r + 60 && g >= b + 60 && g >= 0x90;
}
// catalogued an add-on texture with visible pixels (the wheel cursor's 16 opaque pixels included): this client hands the hook a
// colour bitmap that is all zero for add-on textures, so the shape can only be in a 1-bit form: the alpha cut at 128, or the AND
// mask. A mark is now a 32x32 image, fully transparent but for 2-4 fully OPAQUE 2x2 dots in its bottom-right 8x8 corner, on a 4x4
// grid of 2x2 cells: the corner's top-left and bottom-right cells always (anchors), cell (row 1, col 2) for bit 0 and cell (row 2,
// col 1) for bit 1; kind = 1 + bits (1 hit, 2 death, 3 control, 4 popup). Every other cell of the corner and the rest of the image
// stay empty. `on` = 1 where a pixel is « the shape » (opaque alpha, or the mask's minority); w = h = 16 * the cell side (32 or a
// scaled 64). 0 = not a mark: the blank cursor (no pixel), the wheel cursor (a 4x4 block at its centre), the game's cursors
// (hundreds of pixels), a lone pixel (the menu cursor) are none.
inline int CursorHide_MarkFromBits(const unsigned char* on, int w, int h) {
    if (w != h || w < 16 || w > 256 || (w % 16) != 0) return 0;
    const int c = w / 16;                // a cell's side (2 at 32x32)
    long total = 0;
    for (int k = 0; k < w * h; ++k) if (on[k]) ++total;
    if (total == 0) return 0;
    bool cell[4][4];
    long inside = 0;
    for (int r = 0; r < 4; ++r) for (int q = 0; q < 4; ++q) {
        long n = 0;
        for (int y = (12 + r) * c; y < (13 + r) * c; ++y) for (int x = (12 + q) * c; x < (13 + q) * c; ++x) if (on[y * w + x]) ++n;
        inside += n;
        cell[r][q] = n * 2 > (long)c * c;
    }
    if (total - inside > (long)c) return 0;   // something else in the image (a filtered edge may leave a pixel or so; a 2x2 dot is too much)
    for (int r = 0; r < 4; ++r) for (int q = 0; q < 4; ++q) {
        const bool fixed = (r == 0 && q == 0) || (r == 3 && q == 3), bit = (r == 1 && q == 2) || (r == 2 && q == 1);
        if (fixed && !cell[r][q]) return 0;
        if (!fixed && !bit && cell[r][q]) return 0;
    }
    return 1 + (cell[1][2] ? 1 : 0) + (cell[2][1] ? 2 : 0);
}
// long. An 8 frames-per-second client re-sets it every 125 ms, so one late frame no longer ends it.
const unsigned long kWheelMarkMs = 300;
const unsigned long kWheelPollMs = 20;
// (GetCursorInfo), so the wheel cursor counts even when the game sets it by a path that does
void CursorHide_Poll();
