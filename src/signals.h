// signals.h - DLL -> addon signal keys.
//
// Each signal is a key the addon has bound. MUST match SIGNAL_KEYS in
// addon/WowPad/Signals.lua (scripts/check_signals.py verifies).
//
// Rules found by testing in the client:
//  - Anything that can CAST uses an unmodified numpad key (Alt = self-cast,
//    modifiers would also flip [mod:] macro conditions).
//  - F13-F24 / ScrollLock / Pause never arrive; not used.
//  - Modified combos (ALT-CTRL-...) only for non-cast signals (until build 2l; 2m: paged F-keys, below).
// Shift combos are now PAGED: page key F11 (page A), F12 (page B) or both (page AB) held, one data key F1..F9
// tapped, the page key(s) let go: "F11+F1", "F12+F3", "F11+F12+F5". The add-on's secure header binds F1..F9 to the
// page's signals while a page key is down (Core.lua).
// wake of an add-on known desktop, mapper.cpp SendMode), so a chat box can
// tell it from one F6 typed by a person). The add-on binds F6 to it whenever no page is held, in both modes: the
// one key WowPad keeps in desktop mode (no default binding in 3.3.5 to our knowledge). F11 / F12 are the add-on's
// in controller mode only. F-keys type no character in an edit box, and a held F-key
// changes no other key (it is not a modifier): a person's key typed during a tap is delivered as typed. F10 is
// never used (Windows treats it as the menu key). NAV_* were never sent: "NONE".
// add-on's mode (a wake typed into a focused chat box is never heard), so no key the DLL sends may be one of the PLAYER'S keys
// while the add-on is in desktop mode, default bindings included. 2r sent F12 (TOGGLEBACKPACK) and F11 (a bag) as page keys,
// F1-F5 (TARGETSELF, TARGETPARTYMEMBER1-4) and F8 / F9 (bags) as data keys, and numpad / Insert / Delete / Home / End keys with
// default bindings (JUMP, the vehicle seats, VEHICLEEXIT, TOGGLERUN, minimap zoom, PITCHUP / PITCHDOWN / PREVVIEW / NEXTVIEW)
//  - OWN keys (no page): bound by the add-on in BOTH modes, so never the player's. F6 (page A; its key-down wakes controller
//    (NUMPAD1-4, 6-9) and the 4 movement keys (NUMPADMULTIPLY, NUMPADDECIMAL, NUMPADMINUS, NUMPADPLUS): in desktop mode the
//    add-on binds them to "controller mode" (a wake it did not hear: the first pad key it hears switches it, nothing else
//    happens). Their characters are dropped at the game window (hooks.cpp Hooks_ReceiveDrop: no pad key ever types).
//    NUMPAD1 / NUMPAD3 (vehicle seats) and NUMPADMINUS / NUMPADPLUS (minimap zoom) have default bindings that WowPad
//  - "desktop", the correction the DLL sends when the add-on's mode is in doubt, is F7 held + F6 tapped: both have no default
//    binding (with page B held the add-on binds F6 to "desktop"; a page B it did not hear leaves F6 the wake: WowPad's own).
//    The wake is F6 alone. The pointer signals (page B F8 / F9) go out only in controller mode (pointer mode toggled, or
//    re-announced while it is on), never with a wake from desktop.
//  - DATA keys, sent only while a page key is held: F1-F5, F8, F9, F11, F12, NUMPAD0, NUMPAD5, NUMPADDIVIDE. The add-on binds
//    them under the page in both modes (desktop mode, page B: "desktop" only, the rest nothing). A page the add-on did not
//    hear went into a focused edit box, which takes the data key too (an F-key types nothing; a numpad character is dropped).
//    F10 is never used (Windows treats it as the menu key); F13-F24, Scroll Lock and Pause never arrive in the game.
//  Never sent any more: F11 / F12 as page keys, Insert / Delete / Home / End.
#pragma once
#include <windows.h>

enum Signal {
    // Slot keys: the addon re-points these 8 per trigger set (unmodified).
    SIG_DPAD_UP, SIG_DPAD_DOWN, SIG_DPAD_LEFT, SIG_DPAD_RIGHT,
    SIG_A, SIG_B, SIG_X, SIG_Y,
    // Trigger edges (unmodified, controller mode only).
    SIG_LT_ON, SIG_LT_OFF, SIG_RT_ON, SIG_RT_OFF,
    // Interact (your F binding) and autorun (unmodified, controller mode only).
    SIG_INTERACT, SIG_L3,
    // Right stick started moving: camera look must be on before motion (unmodified = fast).
    SIG_CAM_ACTIVE,
    // Non-cast signals (modified, controller mode only).
    SIG_LB, SIG_RB, SIG_ZOOM_ON, SIG_ZOOM_OFF, SIG_CAM_IDLE, SIG_START, SIG_BACK_TAP, SIG_BACK_HOLD,
    SIG_NAV_UP, SIG_NAV_DOWN, SIG_NAV_LEFT, SIG_NAV_RIGHT, SIG_NAV_CONFIRM, SIG_NAV_BACK,
    // Always bound.
    SIG_MODE_CONTROLLER, SIG_MODE_DESKTOP, SIG_POINTER_ON, SIG_POINTER_OFF,
    // Game's Run/Walk toggle (TOGGLERUN), for walk-on-slight-tilt (optional).
    SIG_WALK_TOGGLE,
    // Bumper held alone + right stick flick down / up (party cycle; modified, non-cast:
    // the addon's secure buttons do the targeting).
    SIG_LB_FLICK_DOWN, SIG_LB_FLICK_UP, SIG_RB_FLICK_DOWN, SIG_RB_FLICK_UP,
    // Utility ring held: which wedge the right stick points at (0 = centre,
    // 1 = up, then clockwise). Non-cast state signals (modified).
    SIG_RING_DIR_0, SIG_RING_DIR_1, SIG_RING_DIR_2, SIG_RING_DIR_3, SIG_RING_DIR_4,
    SIG_RING_DIR_5, SIG_RING_DIR_6, SIG_RING_DIR_7, SIG_RING_DIR_8,
    // binds them to MOVEFORWARD / MOVEBACKWARD / STRAFELEFT / STRAFERIGHT with override
    // bindings, so the left stick works whatever the player bound to W/S/Q/E/A/D.
    SIG_MOVE_FORWARD, SIG_MOVE_BACK, SIG_MOVE_LEFT, SIG_MOVE_RIGHT,
    // the addon can tell it from a real keyboard Enter (modified, non-cast).
    SIG_PAD_ENTER,
    // A or X is still held, kHoldFireFirstMs after its press (then again every kHoldFireEveryMs, a few times). Page B F6. The
    // add-on binds it only in a window (menu context): its secure button pays for the hold that A / X armed on that press
    // (Nav.lua), after checking it again; anywhere else, or with nothing armed, it does nothing.
    SIG_HOLD_FIRE,
    // Unplug path: hides the radial wheel if it was open.
    SIG_WHEEL_CLOSE,
    // Controller Enter confirmation and utility-ring release activation.
    SIG_PAD_ENTER_GO,
    SIG_RING_USE,
    SIG_COUNT
};
#define WOWPAD_WHEEL_CLOSE 1

struct SignalKey { const char* wowName; BYTE vk; int page; };
enum { PAGE_A = 1, PAGE_B = 2 };
#define WOWPAD_PAGE_KEYS_F6_F7 1
const BYTE kPageKeyA = VK_F6;
const BYTE kPageKeyB = VK_F7;
extern const SignalKey kSignals[SIG_COUNT];

bool Signal_Down(Signal s);
void Signal_Up(Signal s);
// short (see Signal_SetAbort): what it had pressed is released at once, the signal is NOT sent.
bool Signal_Tap(Signal s);
// the page key up): the trigger set re-sent before a face press costs one page settle, not two. false = not all sent.
bool Signal_TapMany(const Signal* s, int n);
// PERSON pressing it in desktop mode may have woken the add-on (hooks.cpp tells the mapper, which tells "desktop" again).
bool Signal_IsOwnKey(BYTE vk);
// What Signal_Tap does while it waits between key events (default: Sleep).
// The mapper keeps the camera turning during those few ms.
void Signal_SetWait(void (*wait)(DWORD ms));
// the tap stops, what it pressed is released at once (keyboard input has priority).
void Signal_SetAbort(bool (*abort)());
// re-binds F1..F9 when the page key arrives, so the data key must come after that (raise it at a low frame rate).
void Signal_SetPageSettle(DWORD ms);
