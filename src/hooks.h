// hooks.h - low-level keyboard/mouse hooks for desktop-mode detection.
// Runs on its own thread with a message loop (LL hooks require one).
// (build 2l): in memory only, a 256-bit set of the real keys down right now, to answer "is any real key
// held?" (Hooks_RealKeyHeld), plus counters and times; the set has no history and no order.
// real-input generation (a real key or click came between the press gate and the press) is swallowed; releases pass.
// drops only OUR OWN stamped key downs that did not pass our hook (and their character); never real input, never a key-up.
// Verified in testing: real input has no injected flag, ours carries
// WOWPAD_INPUT_TAG, nothing else injects.
#pragma once
#include <windows.h>

void Hooks_Start();
// Real key press / mouse button / wheel since last call.
bool Hooks_TakeRealPress();
// Real mouse travel in pixels (|dx|+|dy|) since last call.
long Hooks_TakeRealMouseTravel();
bool Hooks_LastRealKey(unsigned long* tick);
bool Hooks_KeyboardOk();
// Keyboard input has priority over the pad (mapper.cpp: desktop at once, pad silent until neutral).
bool Hooks_TakeRealKey();
// pointer nudge never moves the pointer then (it would be a drag).
// press is down (the mouse hook failed or dropped an event).
bool Hooks_RealButtonHeld();
// A signal tap stops when it moves (signals.cpp Signal_SetAbort, mapper.cpp TapAbort).
LONG Hooks_RealInputCount();
// sees it go up, or until the system's own key state (GetAsyncKeyState) says it is up (a key-up the hook missed).
// Shift, Ctrl, Alt and the Windows keys also count when only the system saw them go down (held when the game came
// to the front).
bool Hooks_RealKeyHeld();
bool Hooks_LastRealMouseMove(unsigned long* tick);
// tagged F24 key-up probe goes out and true only if the keyboard hook saw it. No grace (nothing before the first probe
// was seen). Not seen: false (fail closed), logged once, and the hook thread puts the hooks in again (one log line each
// time); presses come back when a later probe is seen (logged). 2n's "3 of ours in a second" rule is gone.
bool Hooks_ConfirmNow();
bool Hooks_MonitoringOk();
// confirmation the keyboard hook is taken out once, silently, as the system does on a timeout (0 = never, the default).
// Hooks_DebugPoll is called by the worker between two pad updates (no press of ours in flight then).
void Hooks_SetDebugDrop(DWORD ms);
void Hooks_DebugPoll();
// thread; the probe's caller waits until it is done), so the press that follows passes no hook: the delivery check's test.
void Hooks_SetDebugDropAtProbe(bool on);
bool Hooks_LastRealButton(unsigned long* tick);
// game between the press gate and the press (a count, for the log).
LONG Hooks_StaleDropped();
bool Hooks_TakeRealWakeKey();
// in desktop mode the add-on binds them once it has heard the DLL) since the last call: only that fact.
bool Hooks_TakeRealOwnKey();
void Hooks_SetOwnKeys(bool (*isOwn)(BYTE vk));
DWORD Hooks_LastRealWakeTick();
// swallowed); inject.cpp's delivery check reads it around every press (Inject_SetDeliveryCheck).
LONG Hooks_OursSeen();
// input monitoring is lost (no press until a new probe is seen), logged once per episode, reinstall asked at once.
void Hooks_PressUnconfirmed(const char* what, DWORD tookMs, bool seen);
// it already; worker.cpp wires this in with CursorHide_SetReceiveFilter). The keyboard hook gives a credit for every
// stamped key down of ours it passes on (per key: a count, and when the last was given); the window procedure, for every
// keyboard message (msg, wParam, lParam, and GetMessageExtraInfo of the message being handled), asks this. A WM_KEYDOWN /
// WM_SYSKEYDOWN that carries OUR stamp (WOWPAD_STAMP_TAG), of a key we pressed in the last kCreditMaxMs, takes one credit;
// with none (it never passed our hook: the hook was gone, or the system timed its call out) it is DROPPED there, and the
// character TranslateMessage already made of it (the next WM_CHAR / WM_SYSCHAR / WM_DEADCHAR whose lParam has the same high
// word: that key down's scan code and flags, before
// any other key message) too: true = drop. Every other message, every key-up, every key without our stamp (all real
// input) goes on unchanged. Logged: the first stamped key seen at the window ("works here"), every drop, and once if
// kInertAfter credits were given and not one stamped key reached the window (the check cannot work there: the hook's
// checks remain). Credits older than kCreditMaxMs are void (a key down that never reached the window).
// still reaches the game (its binding), but its character never does: the next WM_CHAR / WM_SYSCHAR / WM_UNICHAR /
// WM_IME_CHAR with the same lParam high word is dropped when it is text (32 and up, not DEL; a dead key always), whatever has
// the keyboard. Control characters (Enter 13, Esc 27, Tab 9, Backspace 8) pass: they are keys the game acts on, never text
// (the login box's Enter, Back + A's Enter). Logged once ("TEXT check: ..."). Real input is never touched.
#define WOWPAD_RECEIVE_CHECK 1
bool Hooks_ReceiveDrop(UINT msg, WPARAM wp, LPARAM lp, ULONG_PTR extra);
const DWORD kCreditMaxMs = 3000;
const LONG  kInertAfter  = 20;
