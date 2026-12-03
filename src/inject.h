// inject.h - synthetic keyboard/mouse input into the game.
//
// Every event carries dwExtraInfo = WOWPAD_INPUT_TAG so hooks.cpp can tell
// our events apart from the user's real keyboard/mouse.
// Held keys/buttons are tracked so Inject_ReleaseAll() can never leave
// anything stuck (focus loss, kill switch, mode switch, shutdown).
#pragma once
#include <windows.h>

#define WOWPAD_INPUT_TAG ((ULONG_PTR)0x57504144) // 'WPAD'
// WOWPAD_STAMP_TAG | the low 16 bits of the real-input generation (hooks.cpp Hooks_RealInputCount) it was allowed
// under; the hooks swallow it when real input came in between. Releases keep WOWPAD_INPUT_TAG.
#define WOWPAD_STAMP_TAG  ((ULONG_PTR)0x57510000)
#define WOWPAD_STAMP_MASK ((ULONG_PTR)0xFFFF0000)
// so the hook can say WHICH probe it saw (hooks.cpp Hooks_ConfirmNow).
#define WOWPAD_PROBE_TAG  ((ULONG_PTR)0x57520000)

enum InjectMode { INJECT_SENDINPUT = 0, INJECT_POSTMESSAGE = 1 };
enum MouseBtn   { MOUSE_LEFT = 0, MOUSE_RIGHT = 1 };

// real key that reaches the game between the press gate and the post cannot be seen there (the stamped-press filter of
// hooks.cpp works on SendInput only). Until a receive-time check exists for posted input, asking for it ([Inject]
// Mode=PostMessage) gives SendInput, with a log line. The posted code paths below stay for that day; nothing reaches them.
void Inject_SetMode(InjectMode m);
// press gate or by the system returns false; a release that did not go out stays owed and also returns false).
bool Inject_Key(BYTE vk, bool down);           // no-op (true) if already in that state
bool Inject_MouseButton(MouseBtn b, bool down); // no-op (true) if already in that state
void Inject_MouseMove(int dx, int dy);          // relative, pixels
void Inject_MouseWheel(int notches);            // + = away from you (zoom in)
void Inject_ReleaseAll();
bool Inject_AnyHeld();
void Inject_RetryReleases();
bool Inject_IsHeld(BYTE vk);
// the game window in front, in both injection modes; false = not moved. Pointer MOTION (Inject_MouseMove)
// has the same foreground rule in both modes.
bool Inject_PlacePointer(long x, long y, DWORD holdMs);
// (SendInput mode); releases always do. A release SendInput refuses stays owed: Inject_ReleaseAll
// sends it again.
// before a release): false = refused (the mapper says no while a person types, holds a key or a mouse button, or
// gave real input since the update began). nullptr = no gate.
void Inject_SetPressGate(bool (*gate)());
bool Inject_ButtonHeld(MouseBtn b);
// nullptr = presses carry the plain WOWPAD_INPUT_TAG (no stamp, nothing swallowed).
void Inject_SetGeneration(LONG (*gen)());
// (build 2p: Inject_TaggedKeysSent, 2n's count for the "3 of ours in a second" liveness rule, is gone with that rule.)
bool Inject_KeyRecent(BYTE vk, DWORD ms);
// SendInput, so the game window can know a key down of ours that reaches it before SendInput even returns: the receive
// check, hooks.cpp Hooks_ReceiveDrop).
bool Inject_PressRecent(BYTE vk, DWORD ms);
// WOWPAD_PROBE_TAG | serial, by SendInput. Never a press: nothing can change by it. Returns the serial (1..65535), or 0
// when SendInput refused it. hooks.cpp sends one before EVERY press of ours and lets the press go only if its keyboard
LONG Inject_ProbeRelease();
// press itself passed the hook (the hook can be removed, or time out, in between). So every PRESS of ours (key down, mouse
// button down, wheel step) sent by SendInput is checked when SendInput returns: `seen` gives how many stamped presses of
// ours the low-level hooks have seen so far (hooks.cpp Hooks_OursSeen; a stamped press a hook swallowed counts as seen:
// the hook saw it and stopped it), and the press counts only if that number moved during its own SendInput (a short wait,
// kDeliveryWaitMs, as for the probe) AND the SendInput call returned quickly (kSlowSendMs: a hook call that took longer may
// have been timed out by the system, which then delivers the event WITHOUT the hook's verdict). Not confirmed: a key or
// mouse button is let go at once, in the same call (a wheel step cannot be undone), the press returns false, and
// `unconfirmed(what, tookMs, seen)` is told (the mapper: no more presses until a new probe is seen; hooks.cpp asks the hook
#define WOWPAD_DELIVERY_CHECK 1
void Inject_SetDeliveryCheck(LONG (*seen)(), void (*unconfirmed)(const char* what, DWORD tookMs, bool seen));
// kSlowSendMs: well under Wine's 2 s hook time-out (and Windows' 1 s maximum), well over a busy scheduler's delay; the
// slowest SendInput of ours so far is logged (each new maximum from 50 ms on) so the rig can see how close it comes.
const DWORD kSlowSendMs     = 500;   // a SendInput of ours (probe or press) slower than this is no confirmation
const DWORD kDeliveryWaitMs = 15;    // the press's hook call may be counted a moment after SendInput returns (as the probe)
