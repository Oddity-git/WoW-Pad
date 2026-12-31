//
// The owner (2026-11-17, polish choice 7): « ah ok good as long as it can be turned off ». So: few, short pulses from a FIXED
// table (no strength or length ever comes from outside), a rate limit, never while the game is in the back, and an off switch that
// means NO XInputSetState call at all.
//
// How the add-on asks (the only live add-on -> DLL channel this client has: the cursor image the game hands to the SetCursor hook,
// cursorhide.cpp). While its crosshair peeks in the world the add-on already sets its fully transparent "blank" cursor every
// 50 ms (the peek, proven on the rig: « MAP X: right-click at the crosshair »). For a pulse it sets, for 0.35 s (3j; 3i: 0.16 s, too
// short for a ~10 fps client), one of four RUMBLE MARKS instead: Textures/rumble1..4.tga. 3i's marks (a faint alpha-96 square) came
// transparent but 2-4 fully opaque 2x2 dots in the bottom-right 8x8 corner (cursorhide.h CursorHide_MarkFromBits), read from the
// alpha cut at 128 or from the AND mask. A mark is never read as the blank cursor (no heartbeat, no MenuVeto) but keeps the peek's
// 300 ms going (BlankRecent: it stands in the blank's place). Limits, stated: in camera look (the right stick turning) no add-on
// that; and nothing offline proves this client's cursor keeps the 1-bit shape at all (TEST-PLAN 3j probe R0 decides: a catalogue
// line « mask N = WowPad rumble mark K »; none at all = the texture never reaches the cursor in any form).
//
// Stop paths (a stuck motor is a BLOCKER): the pulse's own time (checked at the top and the end of every mapper update and in every
// wait inside a tap), a hard cap kRumbleMaxMs, the pad unplugged, the game not in front (and WM_ACTIVATEAPP / WM_DESTROY in the
// game window, cursorhide.cpp), a person's key / click / mouse (desktop mode), the kill switch, the login screens, the worker's own
// end (Mapper_Reset) and process exit (dllmain.cpp, only if a motor is on). A stop that XInputSetState refused stays owed and is
// sent again every kRumbleRetryMs while a pad is connected (to the pulse's slot and, if the pad came back elsewhere, that slot too)
// and for kRumbleOwedNoPadMs while none is.
#pragma once
#include <windows.h>

#define WOWPAD_RUMBLE 1   // the host tests tell 3i's rumble from an older build

enum RumbleKind { RUMBLE_NONE = 0, RUMBLE_HIT = 1, RUMBLE_DEATH = 2, RUMBLE_CONTROL = 3, RUMBLE_POPUP = 4, RUMBLE_KINDS = 5 };
struct RumblePulse { const char* name; WORD low, high; DWORD ms; };   // low = the heavy (left) motor, high = the light (right) one
extern const RumblePulse kRumblePulses[RUMBLE_KINDS];

const DWORD kRumbleMaxMs      = 400;    // no motor ever runs longer than this, whatever the table says
const DWORD kRumbleGapMs      = 800;    // between two pulse starts
const int   kRumbleBurst      = 4;      // at most this many pulse starts ...
const DWORD kRumbleBurstMs    = 10000;  // ... in this long
const DWORD kRumbleSeenGapMs  = 400;    // the same mark seen again within this long is the same request (3j: 400, was 250: the
                                        // mark shows 0.35 s now, and a ~4 fps frame gap must not make it two requests)
const DWORD kRumbleStaleMs    = 300;    // a request not started within this long of its mark is dropped
const DWORD kRumbleRetryMs    = 250;    // an owed stop is sent again this often ...
const DWORD kRumbleOwedNoPadMs = 5000;   // ... and, with no pad connected, for this long after it was first refused

// Any thread (the game's UI thread through the SetCursor hook, the worker through the screen poll): the add-on's mark of `kind`.
void Rumble_Seen(int kind);
// Worker thread, at the TOP of every mapper update and in every wait inside a tap: ends a pulse whose time is up (or the cap).
void Rumble_TimeCheck();
// Worker thread, at the END of every mapper update. slot = the pad's XInput slot (-1 = no pad). on = both switches ([Rumble]
// Enabled in wowpad.ini and the add-on's saved « rumble »). whyNot = nullptr when a pulse may run now, else why not (a running
// pulse is stopped for that reason; a request is dropped, logged). Starts at most one requested pulse, retries an owed stop.
void Rumble_Update(int slot, bool on, const char* whyNot);
// Any stop path: stops a running motor now (logged with `why`); nothing (and no call) when no motor runs and no stop is owed.
void Rumble_Stop(const char* why);
// The game window (its UI thread: WM_ACTIVATEAPP off, WM_DESTROY): the same, safe from another thread.
void Rumble_StopFromWindow(const char* why);
// Process exit (DllMain, under the loader lock, other threads gone): one stop call if a motor of ours is running (not for an owed
// stop); no log, no wait.
void Rumble_ExitStop();
bool Rumble_MotorOn();
