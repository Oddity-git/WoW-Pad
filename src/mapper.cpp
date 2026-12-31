// mapper.cpp - controller mode: turns pad state into keys, mouse and signals.
//
// Modes: DESKTOP (nothing injected) / CONTROLLER. Pad input -> controller;
// real keyboard press, mouse click/wheel, or real mouse travel while the pad
// is idle -> desktop (hooks.cpp tells real from ours).
// [Mode] WakeSettleMs after the mode signal (see g_wakeUntil), so it counts.
//
// Controller mode:
//   Right stick  -> relative mouse motion: turns the camera while the addon
//                   has mouselook on (pointer hidden), moves the pointer otherwise
//   D-pad/ABXY   -> slot signals; the addon maps them to the active set, or
//                   to menu navigation when a window is open (out of combat)
//   LT / RT      -> set switching (LT_ON/OFF, RT_ON/OFF edges)
//   LB / RB      -> target friendly / hostile (on press)
//   LB + RB held -> right stick up/down zooms the camera (mouse wheel), hint shown
//   LB or RB held alone (healer mode) -> right stick up/down flicks pick targets
//   Utility ring button held -> right stick picks a ring wedge
//   Right stick  -> CAM_ACTIVE before the first motion, CAM_IDLE after it rests
//                   (the addon pauses camera look while idle so the crosshair
//                   can show what's under it: WoW ignores mouseover in mouselook)
//   Start        -> radial menu (sent on release, so Back+Start can't leak)
//   Back         -> tap: map, hold: bags
//   Back + A / B -> real Enter / Esc (for the chat box)
//                   crosshair instead of INTERACT; the X slot is INTERACTMOUSEOVER)
//   L3           -> autorun
//   R3           -> pointer mode toggle (RT/LT click, right stick = pointer)
//   Back + Start held 1 s -> kill switch
//   While a spell waits for its location: A or the same button places it, B cancels
//
// no movement, no pointer; only A = Enter, B = Esc, D-pad = arrows, Start = Enter
// (on release), Back = Tab (on release); one key per press. Start held 3 s = glue
// keys off by hand. The kill switch still works.
// out as a capital). The glue screens' markers get a POINTER NUDGE instead (UpdateGlueNudge): on pad use,
// the pointer moves 1 pixel for [Glue] PadNudgeHoldMs and comes back. No key, no click, ever.
// the pad is held, and the pad stays silent (no signal, no glue key) until it has been let go AND the
// keyboard has been quiet [Mode] KeyboardQuietMs. Taps are cut short by real input (Signal_SetAbort). What
// the add-on is owed meanwhile (the desktop mode signal, trigger resets) waits for a quiet keyboard (PayOwed).
//  - the pad stays silent while ANY real key or mouse button is PHYSICALLY held (hooks.cpp, never expired by
//    time), also for coming back (g_kbQuiet) and for waking controller mode (finding 2);
//  - real input during an update stops it: the press gate (PadMayPress, asked by inject.cpp before every new
//    key, button or wheel press) refuses from the first real key or click on, and the update returns (finding 3);
//  - no modifier is ever injected: the former Ctrl / Alt / Shift signals are paged unmodified F-keys
//    (signals.h), so a real key can never meet a modifier of ours (finding 4);
//  - no raw click of ours (pointer mode RT / LT, X at the crosshair, a ground spell) while the add-on may not
//    know our mode: its click shield over vendor / bank / mail / trade / auction / trainer / flight / barber
//    windows and popups follows that mode (Nav.lua, finding 1); MayClick;
//  - the glue nudge goes back only when no mouse button is physically down (finding 7).
//  - a press of ours carries the real-input generation it was allowed under (Inject_SetGeneration: g_inputMark);
//  - a raw pointer-mode click waits kClickSettleMs after any pad button press too (a window it opened gets its
//  - controller mode is woken by F6 alone (no page: nothing can fall through to the player's binding), the desktop
//    announcement sends no pointer signal, the page keys are tapped alone only in controller mode (item 5);
//  - the Start wheel arm is no longer cleared by blank cursors (rig fault W: the wheel's own cursor reads as one);
//  - the first face press after a trigger set change re-sends the set first (item 10).
//  - every press of ours is preceded by a probe the keyboard hook must see (hooks.cpp Hooks_ConfirmNow): no press while
//    a person's typing could not be seen, not even at startup or in the moment before a lost hook is detected; a lost
//  - a person's F6 in desktop mode: "desktop" is told again only when the add-on is SEEN in controller mode (the cursor
//    gone at once after that F6: its camera look), never F12 + F7 to an add-on that stayed in desktop mode (F12 is the
//    last told desktop (a wake refused or swallowed before its first F6 owes nothing).
//  - every press of ours is also checked when it is DELIVERED (inject.cpp: the hook must see it during its own SendInput,
//  - where the add-on's mode is uncertain (a wake whose second F6 did not reach the game; a person's F6 in desktop mode),
//    "desktop" (F12 + F7) is told only after the add-on CONFIRMS it switched to controller mode: its mode cursor (Core.lua
//    sets its blank cursor once on every switch to controller mode; the add-on sets no cursor at all in desktop mode),
//    reading of 2p (no cursor after a person's F6) is gone: a cursor someone else hid read as a confirmation;
//  - A or X held kHoldFireFirstMs: SIG_HOLD_FIRE (F12+F6) while still held; the add-on pays a hold it armed on that press
//    at once (the owner: "sell immediately"); the later release pays nothing (Nav.lua).
//  - a wake of an add-on known desktop taps F6 THREE times: a chat box open in combat takes two and closes, the third reaches
//    the always-bound F6 (a secure snippet: it switches in combat); certain only when all three reached the game; the
//  - the game window drops a key down of ours that did not pass our hook, and its character (hooks.cpp Hooks_ReceiveDrop;
//  - no pad key ever becomes text: the game window drops the CHARACTER of every key of ours (hooks.cpp Hooks_ReceiveDrop);
//  - every key the DLL can send is harmless in both of the add-on's modes (signals.h): own keys the add-on binds in both
//    modes (F6 = page A and the wake, F7 = page B, the slot and movement keys) and data keys under those pages. F11 / F12
//    and Insert / Delete / Home / End are never sent. So "desktop" (F7+F6) and the pointer signals can be told whatever the
//    add-on's mode: 2q-2r's wait for the add-on's mode cursor (g_confirmWait, g_addonDesktop, the beacon) is gone, and a
//    wake is ONE F6 (2n-2r's second and third F6 were for Keyboard.lua's chat box hook, which this client never runs: its
//    edit boxes raise no OnKeyDown);
//  - a person's press of one of WowPad's own keys in desktop mode (it may have woken the add-on) is answered with
//    "desktop" after the pause in typing;
//  - the trigger set re-sent before a face press goes out in one page hold (Signal_TapMany).
// is physically released. At every connect transition (the first poll with a pad, a replug, a wireless pad back in range) every
// button already down, and each trigger above [Input] TriggerThreshold, is LATCHED: the whole mapper sees it up (0) until the
// pad reports it released; only a fresh press after that counts (LatchHeld, in Mapper_Update, before everything else). The
// game window back in front latches the TRIGGERS held then (level-driven: the focus-loss cleanup forgot them, so a held RT clicked
// again in pointer mode); buttons need nothing there (g_prev keeps their held bits while the game is not in front).
//
// wait) is REMOVED (the lead's decision): Start and Back act on their release at once, as in 3g; the wheel an unplug or a focus loss
// leaves open is closed by 3h's WHEEL_CLOSE, now sent whenever a START went out since the last close or B (g_startSent), whatever the
// DLL knows of the wheel's cursor or pointer mode. (2) The late-delivery watch (LateArm / LateCheck) ends at the FIRST changed report
// of ANY kind (a stick-only report too) and counts a stick or trigger change of any size in it as « another change ».
//
// BUTTON or TRIGGER EDGE (a report that moves only sticks, or a held trigger's value, keeps it open: LateCheck); (2) the add-on's on-screen keyboard no longer sends on Start
// (Radial.lua): an unplug's Start release cannot send a draft; (3) a B inside the add-on's wake guard after a switch to controller
// mode does not clear g_startSent (g_modeCtlAt); (4) cursorhide.cpp reads a mask-only (monochrome) cursor's marks.
//
// WHEEL_CLOSE is sent (or owed: g_resetOwed 8) at an unplug / a focus loss. A B, a glue change or a mode switch no longer clear it: any
// press the add-on can ignore (a B in its wake guard, a B with a window or the keyboard taking it) was the same bug as 3k's; the cost is one
// idempotent WHEEL_CLOSE (the add-on hides a wheel only if it is shown) at the next unplug / focus loss after any Start. g_modeCtlAt and
// kNavWakeMs (3k) are gone with it. (2) The rumble default is OFF (Config.rumble = false; wowpad.ini [Rumble] Enabled=0): no
// XInputSetState call is ever made unless the ini says 1 (the code stays; the add-on's mark channel is dead on this client).
//
// Rumble_TimeCheck at the top of Mapper_Update and in TapWait (a pulse's time is up), Rumble_Update at the END of Mapper_Update
// (after every early return of UpdateInner: unfocused, kill switch, glue, a cut, the wake settle) with RumbleWhyNot, and
// Rumble_Stop on the unplug, the focus loss, the switch to desktop mode and in ReleaseControllerState.
//
// Menu-vs-action context is decided by the addon, not here: the DLL can't see
// which windows are open. It only works out whether camera look is on (no
// cursor image and the pointer at the window centre, see PointerAtCentre).
#include <windows.h>
#include <math.h>
#include "addonsettings.h"
#include "mapper.h"
#include "config.h"
#include "inject.h"
#include "signals.h"
#include "hooks.h"
#include "gamewindow.h"
#include "cursorhide.h"
#include "gluekeys.h"
#include "rumble.h"
#include "log.h"

namespace {
enum Mode { MODE_DESKTOP, MODE_CONTROLLER };

Mode     g_mode          = MODE_DESKTOP;
bool     g_enabled       = true;
bool     g_focused       = false;
bool     g_pointerMode   = false;
uint16_t g_prev          = 0;
bool     g_lt = false, g_rt = false;
bool     g_moveHeld[4]   = {};
bool     g_walking       = false;   // we toggled the game to walk (walk/run option)
DWORD    g_walkWantSince = 0;
bool     g_clickHeld[2]  = {};
double   g_accX = 0, g_accY = 0;
float    g_smX = 0, g_smY = 0;      // smoothed right stick (smooth camera option)
int      g_heldSig[8];              // signal held per face/dpad button, -1 none
bool     g_interactHeld  = false;
bool     g_zoom          = false;   // LB+RB held
int      g_cycle         = 0;       // one bumper held alone: 1 = LB, 2 = RB (right stick flicks cycle targets)
int      g_flickDir      = 0;       // current flick (-1 up, +1 down, 0 none, kFlickBlocked)
int      g_ringHeld      = -1;      // face index (0-7) of the held utility-ring button, -1 = none
int      g_ringDir       = 0;       // wedge last reported (0 = centre)
DWORD    g_ringCentreAt  = 0;       // stick back in the middle since
bool     g_wheelOn       = false;
int      g_wheelDir      = -1;
// recognised, so the stick moved the pointer to the screen edges). Start (the button that opens the
// wheel) arms the angle path too; see WheelPath.
bool     g_wheelArm      = false;   // Start released and nothing since that closes the wheel
DWORD    g_wheelArmAt    = 0;
int      g_wheelPath     = 0;       // angle path in use at the last poll: 0 none, 1 wheel cursor, 2 Start
const DWORD kWheelArmGraceMs = 600;     // camera look seen later than this after Start = no wheel (combat)
const DWORD kWheelArmMaxMs   = 60000;   // safety: an armed wheel ends after 1 minute
int      g_cycleWant     = 0;       // bumper held alone right now (before the hold delay)
DWORD    g_cycleSince    = 0;
const DWORD kCycleHoldMs  = 150;    // hold this long before the stick flicks instead of turning
const int   kFlickBlocked = 9;      // stick must return to the middle first
DWORD    g_flickNext     = 0;       // when a held flick repeats
double   g_zoomAcc       = 0;
bool     g_camActive     = false;   // CAM_ACTIVE sent, CAM_IDLE not yet
DWORD    g_stickIdleAt   = 0;
POINT    g_activeStartPt = {};      // pointer when the stick started moving
bool     g_prevNoCursor  = false;   // camera look was on at the last tick
bool     g_movedMotion   = false;   // we sent motion during this active period
DWORD    g_lastModeSend  = 0;
DWORD    g_backDownAt    = 0;
bool     g_backHoldSent  = false;
bool     g_chordUsed     = false;   // Back used in a chord (with Start, A or B): suppress Back/Start actions
DWORD    g_chordStart    = 0;
bool     g_chordFired    = false;
bool     g_initDone      = false;
// back in front: SendInput would type them into the other window). Bits: 1 LT_OFF, 2 RT_OFF, 4 ZOOM_OFF.
int      g_resetOwed     = 0;
bool     g_wasConnected  = false;
uint16_t g_latched       = 0;       // PadButton bits
bool     g_latchLT       = false, g_latchRT = false;   // a trigger above TriggerThreshold (after the deadzone: > 0)
int      g_padSlot       = -1;      // the backend slot of the connected pad (a change = a new connection)
bool     g_fgSample      = false;   // the game window in front: ONE sample per poll (Mapper_Update), for the latch and UpdateInner
bool     g_latchFg       = false;   // ... at the last poll
// device is opened arrives only with the NEXT report). After a connect or the game back in front, the FIRST report that changes a
// button or trigger is watched (LateCheck): two or more changes in it with an input going down = every input going down in it is
// taken as held from before and latched (a missed press, never a false one); one input going down alone stays a fresh press.
// stick: a stick-only report ends it too), and in that report a stick or trigger change of any size counts as another change.
bool     g_lateWatch     = false;   // that first report is still to come
ControllerState g_latePrev;
const char* g_lateWhy    = "";      // "the connect" / "the game back in front" (log)
// whether or not the DLL saw the wheel's cursor and in pointer mode too (Start does not arm the angle path there): an unplug or a focus
// loss then always closes the wheel (WHEEL_CLOSE hides it if shown; a wheel already closed stays closed: harmless).
bool     g_startSent     = false;
// a focus loss: no B, no glue change, no mode switch clears it (the add-on can ignore any of them; the close is idempotent).
int      g_lastSlot      = -1;      // last face/D-pad slot pressed (set * 8 + button)
bool     g_eaten[8]      = {};      // press used to place/cancel a ground spell: eat its release
// in the same moment as the mode signal, before the add-on had re-pointed its bindings
// (in desktop mode the slot keys are not WowPad's). Now nothing is sent for WakeSettleMs
// after the mode signal; presses made meanwhile are kept (g_wakeLatched) and sent when
// the settle ends, sticks included. With a window or popup open the add-on itself
// ignores that first press (Nav.lua wake guard), so menus keep the safe behaviour.
DWORD    g_wakeUntil     = 0;       // settle ends at this tick (0 = no settle)
uint16_t g_wakeBase      = 0;       // buttons held before the wake (no press edge for them)
uint16_t g_wakeLatched   = 0;       // buttons pressed during the settle

const DWORD kToggleHoldMs = 1000;
const DWORD kModeResendMs = 10000;

bool     g_glue          = false;   // glue keys were on at the last tick
DWORD    g_glueStartAt   = 0;       // Start pressed at (0 = not pressed while glue keys were on)
DWORD    g_glueChordAt   = 0;
bool     g_glueStartLong = false;   // Start held long: glue keys turned off by hand, no Enter
const DWORD kGlueRepeatMs   = 150;  // the same button again sooner = a bounce, ignored
const DWORD kGlueForceOffMs = 3000;
struct GlueKey { uint16_t bit; BYTE vk; bool onRelease; const char* pad; const char* key; };
const GlueKey kGlue[8] = {
    { PAD_A,          VK_RETURN, false, "A",         "Enter" },
    { PAD_B,          VK_ESCAPE, false, "B",         "Esc" },
    { PAD_DPAD_UP,    VK_UP,     false, "DPadUp",    "Up" },
    { PAD_DPAD_DOWN,  VK_DOWN,   false, "DPadDown",  "Down" },
    { PAD_DPAD_LEFT,  VK_LEFT,   false, "DPadLeft",  "Left" },
    { PAD_DPAD_RIGHT, VK_RIGHT,  false, "DPadRight", "Right" },
    { PAD_START,      VK_RETURN, true,  "Start",     "Enter" },
    { PAD_BACK,       VK_TAB,    true,  "Back",      "Tab" },
};
DWORD    g_glueTapAt[8]  = {};
bool     g_glueTapped[8] = {};

// Sent only while ALL hold: [Glue] PadNudge=1, glue keys on, the kill switch not used, the game window in
// front, a pad connected, the pointer inside the game window, no real mouse button held, the mouse not
// moved by a person in the last kNudgeMouseMs, the keyboard quiet. One nudge when a pad is there, then
// only on pad USE (a press, a stick / trigger leaving rest), at most one per PadNudgeEveryMs.
int      g_nudge         = 0;       // 0 idle, 1 the pointer stands 1 px off since g_nudgeAt
DWORD    g_nudgeAt       = 0;
DWORD    g_lastNudgeAt   = 0;
bool     g_nudgedEver    = false;
bool     g_nudgeOn       = false;   // all conditions held at the last poll
bool     g_nudgeFirstDue = false;   // the one nudge for "a pad is here" still to do
bool     g_padWasActive  = false;   // pad off rest at the last poll (for the "pad used" edge)
POINT    g_nudgeFrom     = {};      // where the pointer was (it goes back there)
POINT    g_nudgeTo       = {};      // where the nudge put it
bool     g_nudgeFailLogged = false;
const DWORD kNudgeMouseMs = 500;    // a person moved the mouse this recently: no nudge

bool     g_kbQuiet       = false;   // real input seen: the pad is silent until it is let go and the keyboard is quiet
bool     g_modeOwed      = false;   // the mode signal still to send (it waits for a quiet keyboard)
LONG     g_inputMark     = 0;       // real input count at the start of this poll (taps stop when it moves)
bool PadActive(const ControllerState& s);
bool     g_paying        = false;   // PayOwed is telling the add-on what it is owed (its own quiet rule)
bool     g_pageHealOwed  = false;   // focus was lost: a page key's release may have gone to another window
bool     g_heldLogged    = false;   // "pad not woken: something is held" said once per episode
bool     g_cut           = false;   // real input during this update: the rest of it is dropped
DWORD    g_announcedAt   = 0;       // the add-on was last told our mode and pointer state (0 = not since start)
const DWORD kClickSettleMs = 250;   // a raw click waits this long after telling the add-on (its shield shows first)
DWORD    g_padPressAt    = 0;       // last pad button press (a window it opens gets its click shield first: QA 2m finding 1)
bool     g_setOwed       = false;   // the trigger set is re-sent before the next face press (item 10)
LONG     g_staleSeen     = 0;       // stale presses the hooks swallowed, already logged
bool     g_cutMonitor    = false;   // this update was cut because the keyboard hook was not confirmed (not a person)
bool     g_monitorCutSaid = false;  // that cut logged once per lost episode (cleared when a press is confirmed again)
// kHoldFireFirstMs after the press (the add-on's own hold time 0.6 s plus one poll), again every kHoldFireEveryMs while
// still held, at most kHoldFireMax times (a fire the add-on found too early by its own frame clock is not the last chance).
// Only while exactly ONE of A / X is held (two held: which one the fire is for could not be told apart).
DWORD    g_holdDownAt[8] = {};
int      g_holdFires[8]  = {};
const DWORD kHoldFireFirstMs = 650;
const DWORD kHoldFireEveryMs = 350;
const int   kHoldFireMax     = 5;
// mode cursor) are gone: every key of ours is harmless in both modes (signals.h), so "desktop" is told whenever it is owed.
DWORD    g_ownKeySaidAt  = 0;
// the next pad activity re-announces controller mode first (F6), before any own key or movement goes out
bool     g_reannounce    = false;

struct FaceMap { uint16_t bit; Signal slot; const char* name; };
const FaceMap kFace[8] = {
    { PAD_DPAD_UP,    SIG_DPAD_UP,    "DPadUp" },
    { PAD_DPAD_DOWN,  SIG_DPAD_DOWN,  "DPadDown" },
    { PAD_DPAD_LEFT,  SIG_DPAD_LEFT,  "DPadLeft" },
    { PAD_DPAD_RIGHT, SIG_DPAD_RIGHT, "DPadRight" },
    { PAD_A,          SIG_A,          "A" },
    { PAD_B,          SIG_B,          "B" },
    { PAD_X,          SIG_X,          "X" },
    { PAD_Y,          SIG_Y,          "Y" },
};

bool Hyst(bool held, float v, float on, float off) { return held ? v > off : v >= on; }

void TapWait(DWORD ms);
void ReleaseWarp();
void SetWalking(bool walk);
bool TapAbort() { return Hooks_RealInputCount() != g_inputMark; }

bool PersonHolds() { return Hooks_RealKeyHeld() || Hooks_RealButtonHeld(); }
bool Cut() { if (TapAbort()) g_cut = true; return g_cut; }

// mouse button press and wheel step (releases are never asked). No: from the first real key or click of this
// update on (the rest of the update is dropped: g_cut), while a real key or mouse button is physically held, and
// while the pad is silent after real input (g_kbQuiet) unless the add-on is being told what it is owed (PayOwed
// has its own quiet rule: a pause in typing, nothing held).
bool PadMayPress() {
    if (TapAbort() || PersonHolds()) { g_cut = true; return false; }
    if (g_kbQuiet && !g_paying) return false;
    if (!GameWindow_IsForeground()) return false;
    // be seen. 2p: confirmed for THIS press (a probe the keyboard hook must see now: hooks.cpp Hooks_ConfirmNow, which
    // logs, and asks the hook thread to put a lost hook in again); no grace before the first probe was seen.
    if (!Hooks_ConfirmNow()) { g_cut = true; g_cutMonitor = true; return false; }
    g_monitorCutSaid = false;
    return true;
}
LONG InputMark() { return g_inputMark; }
// without the hook's check and was let go at once): input monitoring is lost (hooks.cpp), the rest of this update is
// dropped as for a refused probe (CutUpdate: desktop mode, the pad silent until a new probe is seen).
void PressUnconfirmed(const char* what, DWORD tookMs, bool seen) {
    Hooks_PressUnconfirmed(what, tookMs, seen);
    g_cut = true;
    g_cutMonitor = true;
}

// when the add-on knows our mode and pointer state (it raises its click shield over transaction windows and popups
// from that): not while that is owed, not within kClickSettleMs of telling it, never before it was told once.
bool MayClick(DWORD now) {
    if (g_modeOwed || !g_announcedAt) return false;
    return (LONG)(now - g_announcedAt) >= (LONG)kClickSettleMs;
}

// Camera look under Proton: WoW keeps the real pointer at the window centre.
// "No cursor image" alone isn't proof (the addon's blank cursor on the map can
// look the same), so camera look = no cursor AND pointer at the centre.
bool PointerAtCentre() {
    RECT r;
    POINT p;
    if (!GameWindow_ClientRectScreen(&r) || !GetCursorPos(&p)) return false;
    long cx = (r.left + r.right) / 2, cy = (r.top + r.bottom) / 2;
    return labs(p.x - cx) <= 3 && labs(p.y - cy) <= 3;
}

void InitOnce() {
    if (g_initDone) return;
    for (int& h : g_heldSig) h = -1;
    Signal_SetWait(TapWait);
    Signal_SetAbort(TapAbort);
    Inject_SetPressGate(PadMayPress);
    Inject_SetGeneration(InputMark);
    Inject_SetDeliveryCheck(Hooks_OursSeen, PressUnconfirmed);
    g_initDone = true;
}

// Release everything we hold and reset trigger state on the addon side.
// is not told now (tellAddon false: focus lost, unplugged while unfocused, a person took over, glue
// screens), or a reset tap that real input cut short, stays owed (g_resetOwed) and is sent by PayOwed.
void ReleaseControllerState(bool tellAddon) {
    Rumble_Stop("the controller state was released");
    for (int i = 0; i < 8; ++i)
        if (g_heldSig[i] >= 0) { Signal_Up((Signal)g_heldSig[i]); g_heldSig[i] = -1; }
    for (int i = 0; i < 8; ++i) { g_holdDownAt[i] = 0; g_holdFires[i] = 0; }
    if (g_interactHeld) { Signal_Up(SIG_INTERACT); g_interactHeld = false; }
    if (g_mode == MODE_CONTROLLER) {
        if (tellAddon) {
            if (g_lt && !Signal_Tap(SIG_LT_OFF)) g_resetOwed |= 1;
            if (g_rt && !Signal_Tap(SIG_RT_OFF)) g_resetOwed |= 2;
            if (g_zoom && !Signal_Tap(SIG_ZOOM_OFF)) g_resetOwed |= 4;
        } else {
            g_resetOwed |= (g_lt ? 1 : 0) | (g_rt ? 2 : 0) | (g_zoom ? 4 : 0);
        }
    }
    if (g_walking && tellAddon && GameWindow_IsForeground()) SetWalking(false); // leave the game running
    g_walkWantSince = 0;
    g_lt = g_rt = false;
    g_zoom = false;
    g_zoomAcc = 0;
    g_cycle = 0;
    g_cycleWant = 0;
    g_ringHeld = -1;
    g_ringDir = 0;
    g_wheelOn = false;
    g_wheelDir = -1;
    if (g_wheelArm && Config_Get().logButtons) Log_Write("WHEEL Start arm cleared (controller state released)");
    g_wheelArm = false;
    if (g_wheelPath) { g_wheelPath = 0; Log_Write("WHEEL closed (controller state released)"); }
    g_flickDir = 0;
    g_smX = g_smY = 0;
    g_camActive = false;
    CursorHide_Set(false);
    ReleaseWarp();
    Inject_ReleaseAll();
    for (bool& b : g_moveHeld) b = false;
    for (bool& b : g_clickHeld) b = false;
    for (bool& b : g_eaten) b = false;
    g_accX = g_accY = 0;
    g_wakeUntil = 0;
    g_wakeLatched = 0;
}

// Experimental [Cursor] PointerWarp option (off by default). Pointer mode under
// Wayland: relative SendInput moves WoW's pointer, but the compositor keeps
// drawing the hardware cursor where it was. A confined pointer (ClipCursor) can
// be warped, so while the stick moves the pointer we keep it in a 1-pixel box
// and move the box. In testing the drawn cursor still didn't follow; pointer
// mode instead hides the real cursor and the addon draws its own.
bool g_warpClip = false;
void ReleaseWarp() {
    if (!g_warpClip) return;
    ClipCursor(nullptr);
    g_warpClip = false;
}

void WarpPointer(long x, long y) {
    if (!GameWindow_IsForeground()) return;
    RECT box = { x, y, x + 1, y + 1 };
    ClipCursor(&box);
    SetCursorPos(x, y);
    g_warpClip = true;
}

// combat; 2n-2r tapped it twice or three times for a chat box hook this client never runs), then the pointer state (page B)
// when pointer mode is on. Desktop mode = F7 held + F6 tapped (page B: no default binding on either key). Every one of these keys is WowPad's in both of the add-on's modes (signals.h), so nothing
// here depends on knowing which mode the add-on is in (2q-2r waited for its mode cursor: build nothing on that channel).
bool SendMode() {
    bool ok;
    if (g_mode == MODE_CONTROLLER) {
        ok = Signal_Tap(SIG_MODE_CONTROLLER);
        // every desktop period it is off on both sides (SetMode; Core.lua sets WP.pointer false on every switch to desktop),
        // so a wake sends F6 alone: the wake and the correction use no key with a default binding
        if (ok && g_pointerMode) ok = Signal_Tap(SIG_POINTER_ON);
    } else {
        ok = Signal_Tap(SIG_MODE_DESKTOP);
    }
    g_lastModeSend = GetTickCount();
    if (ok) { DWORD t = GetTickCount(); g_announcedAt = t ? t : 1; }
    else g_modeOwed = true;
    return ok;
}

// Park the pointer where the crosshair should be: WoW freezes its hidden
// pointer wherever it is when camera look starts.
// The two "Crosshair:" log lines are a troubleshooting aid: they show where
// the pointer really ended up.
void ParkPointer(const Config& c) {
    RECT r;
    if (!GameWindow_IsForeground()) return;
    if (Hooks_RealButtonHeld()) { Log_Write("Crosshair: a mouse button is held: pointer not parked"); return; }
    if (!GameWindow_ClientRectScreen(&r)) return;
    long tx = (r.left + r.right) / 2, ty = (r.top + r.bottom) / 2 - c.crosshairY;
    // Wayland/XWayland only lets a program move a *confined* pointer, so confine
    // it to a 1-pixel box at the target for a moment (forces it there), then free it.
    RECT box = { tx, ty, tx + 1, ty + 1 };
    ClipCursor(&box);
    SetCursorPos(tx, ty);
    Sleep(40);
    ClipCursor(nullptr);
    POINT p;
    GetCursorPos(&p);
    Log_Write("Crosshair: pointer parked at %ld,%ld (target %ld,%ld)", p.x, p.y, tx, ty);
    // Keep this wait: builds that changed it crashed the client (Error #132)
    // after leaving pointer mode.
    Sleep(150);
    GetCursorPos(&p);
    Log_Write("Crosshair: 150 ms later pointer at %ld,%ld", p.x, p.y);
}

// add-on's resets and the desktop mode signal are owed and sent once the keyboard is quiet (PayOwed).
void SetMode(Mode m, const char* why, bool person = false) {
    if (m == g_mode) return;
    if (g_mode == MODE_CONTROLLER) Rumble_Stop(person ? "a person took over: desktop mode" : "desktop mode");
    if (g_mode == MODE_CONTROLLER) ReleaseControllerState(!person);
    g_mode = m;
    if (m == MODE_CONTROLLER) g_setOwed = true;
    if (m == MODE_CONTROLLER) g_reannounce = false;
    if (m == MODE_CONTROLLER) ParkPointer(Config_Get());
    if (m == MODE_DESKTOP) g_pointerMode = false;
    Log_Write("MODE %s (%s)", m == MODE_CONTROLLER ? "controller" : "desktop", why);
    // pause in typing (PayOwed), as since 2l
    if (person) { g_modeOwed = true; return; }
    g_modeOwed = !SendMode();
}

bool UpdateKillSwitch(const ControllerState& s) {
    bool chord = s.connected && (s.buttons & PAD_BACK) && (s.buttons & PAD_START);
    if (chord) g_chordUsed = true;
    if (!chord) { g_chordStart = 0; g_chordFired = false; return false; }
    DWORD now = GetTickCount();
    if (!g_chordStart) g_chordStart = now;
    if (!g_chordFired && now - g_chordStart >= kToggleHoldMs) {
        g_chordFired = true;
        g_enabled = !g_enabled;
        Log_Write("Kill switch: controller input %s (Back+Start)", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled) SetMode(MODE_DESKTOP, "kill switch");
        return true;
    }
    return false;
}

// Walk/run option: the game has one Run/Walk toggle, so we track what we set.
// Slight tilt walks, full tilt runs; stick at rest always goes back to run, so
// the game is left in its normal state whenever you stop.
void SetWalking(bool walk) {
    if (walk == g_walking) return;
    Signal_Tap(SIG_WALK_TOGGLE);
    g_walking = walk;
    if (Config_Get().logButtons) Log_Write("MOVE %s", walk ? "walk" : "run");
}

void UpdateWalkRun(const ControllerState& s, const Config& c) {
    bool moving = g_moveHeld[0] || g_moveHeld[1] || g_moveHeld[2] || g_moveHeld[3];
    if (!c.walkRun || !moving) { g_walkWantSince = 0; SetWalking(false); return; }
    float mag = sqrtf(s.lx * s.lx + s.ly * s.ly);
    if (mag > c.runAbove) { g_walkWantSince = 0; SetWalking(false); return; }
    if (g_walking || mag >= c.walkBelow) { g_walkWantSince = 0; return; }
    DWORD now = GetTickCount();
    if (!g_walkWantSince) g_walkWantSince = now ? now : 1;
    if (now - g_walkWantSince >= (DWORD)c.walkDelayMs) SetWalking(true);
}

void UpdateMovement(const ControllerState& s, const Config& c) {
    const float v[4]  = { s.ly, -s.ly, -s.lx, s.lx };
    const BYTE  vk[4] = { c.keyForward ? c.keyForward : kSignals[SIG_MOVE_FORWARD].vk,
                          c.keyBack    ? c.keyBack    : kSignals[SIG_MOVE_BACK].vk,
                          c.keyLeft    ? c.keyLeft    : kSignals[SIG_MOVE_LEFT].vk,
                          c.keyRight   ? c.keyRight   : kSignals[SIG_MOVE_RIGHT].vk };
    for (int i = 0; i < 4; ++i) {
        bool want = Hyst(g_moveHeld[i], v[i], c.movePressAt, c.moveReleaseAt);
        if (want != g_moveHeld[i] && (Inject_Key(vk[i], want) || !want)) g_moveHeld[i] = want;
    }
    UpdateWalkRun(s, c);
}

void UpdateTriggers(const ControllerState& s, const Config& c) {
    bool lt = Hyst(g_lt || g_clickHeld[MOUSE_RIGHT], s.lt, c.clickPressAt, c.clickReleaseAt);
    bool rt = Hyst(g_rt || g_clickHeld[MOUSE_LEFT],  s.rt, c.clickPressAt, c.clickReleaseAt);
    if (g_pointerMode) {
        // Pointer mode: RT = left click, LT = right click.
        // its click shield then covers every vendor / bank / mail / trade / auction / trainer / flight master /
        // barber window and every popup, where a click must go through Nav's guarded actions or not happen).
        // A press follows delivery; a release always goes out.
        DWORD now = GetTickCount();
        static bool s_refusedLogged = false;
        // Self-heal (as for button presses): a trigger press 10 s after the add-on was last told our mode tells it
        // again first (a /reload made it forget pointer mode); the click then waits kClickSettleMs.
        if (((rt && !g_clickHeld[MOUSE_LEFT]) || (lt && !g_clickHeld[MOUSE_RIGHT])) && now - g_lastModeSend > kModeResendMs)
            SendMode();
        for (int b = 0; b < 2; ++b) {
            bool want = b == MOUSE_LEFT ? rt : lt;
            if (want == g_clickHeld[b]) continue;
            if (want && !MayClick(now)) {
                if (!s_refusedLogged) { s_refusedLogged = true; Log_Write("MAP pointer click held back: the add-on is not told our pointer mode yet"); }
                continue;
            }
            // window (A on a gossip line opens the vendor): its click shield goes up first, the click waits
            if (want && g_padPressAt && (LONG)(now - g_padPressAt) < (LONG)kClickSettleMs) {
                static DWORD s_pressLoggedAt = 0;
                if (now - s_pressLoggedAt > 5000) { s_pressLoggedAt = now; Log_Write("MAP pointer click held back: a pad button was pressed %lu ms ago (a window may have opened)", (unsigned long)(now - g_padPressAt)); }
                continue;
            }
            if (Inject_MouseButton((MouseBtn)b, want) || !want) g_clickHeld[b] = want;
        }
        return;
    }
    if (lt != g_lt && Signal_Tap(lt ? SIG_LT_ON : SIG_LT_OFF)) {
        g_lt = lt; g_setOwed = true;
        if (c.logButtons) Log_Write("TRIG LT %s", lt ? "on" : "off");
    }
    if (rt != g_rt && Signal_Tap(rt ? SIG_RT_ON : SIG_RT_OFF)) {
        g_rt = rt; g_setOwed = true;
        if (c.logButtons) Log_Write("TRIG RT %s", rt ? "on" : "off");
    }
}

// the set-0 action): before the first face press after a set change, the set's trigger signals are tapped again
// (idempotent: LT_ON with LT already on sets nothing new; Nav ignores a repeated ON with a window open) and the
// add-on gets PageSettleMs to re-bind the face keys. Not sent = not owed any less (tried at the next press).
void ResendSet(const Config& c) {
    if (!g_setOwed) return;
    const Signal set[2] = { g_lt ? SIG_LT_ON : SIG_LT_OFF, g_rt ? SIG_RT_ON : SIG_RT_OFF };
    if (!Signal_TapMany(set, 2)) return;
    g_setOwed = false;
    TapWait((DWORD)(c.pageSettleMs > 5 ? c.pageSettleMs : 5));
    if (c.logButtons) Log_Write("TRIG set %d sent again before the face press", (g_lt && g_rt) ? 3 : g_lt ? 1 : g_rt ? 2 : 0);
}

// release"): a paying hold (X on a bag item at a vendor / bank / mail / trade / auction; A on a paying button or a death
// popup button) acts when the hold time is reached, while the button is still held. The click comes from a secure button
// that only a key event can run, and the slot key cannot be let go early (A is Jump in the world: held while swimming or
// flying; a slot's own key-up fires the utility ring). So a separate signal goes out while A or X stays held:
// SIG_HOLD_FIRE (2q-2r: F12+F6; 2s: page B, F7+F4) kHoldFireFirstMs after the press (the DLL's clock decides: exact to one poll), then every
// kHoldFireEveryMs, at most kHoldFireMax times. The add-on binds it only in a window: it pays for the hold that A / X
// armed on that press after checking it again (same button, item, payload, window), at once; the later release pays
// nothing. Anywhere else, with nothing armed, or after the hold paid, a fire does nothing. Sent only while exactly one of
// A / X is held, through the press gate like every signal (a person typing: refused, the update cut).
void UpdateHoldFire(const Config& c) {
    const int iA = 4, iX = 6;   // kFace order
    bool a = g_heldSig[iA] >= 0 && g_holdDownAt[iA], x = g_heldSig[iX] >= 0 && g_holdDownAt[iX];
    if (a == x || Cut()) return;   // none, or both held
    int i = a ? iA : iX;
    if (g_holdFires[i] >= kHoldFireMax) return;
    DWORD now = GetTickCount();
    DWORD due = kHoldFireFirstMs + (DWORD)g_holdFires[i] * kHoldFireEveryMs;
    if ((LONG)(now - g_holdDownAt[i]) < (LONG)due) return;
    if (!Signal_Tap(SIG_HOLD_FIRE)) return;   // refused or cut short: the update is cut (the next poll sees why)
    ++g_holdFires[i];
    if (c.logButtons || g_holdFires[i] == 1)
        Log_Write("MAP %s held %lu ms: hold fire %d sent (a paying hold acts now)", i == iA ? "A" : "X",
                  (unsigned long)(now - g_holdDownAt[i]), g_holdFires[i]);
}

void UpdateButtons(const ControllerState& s, const Config& c) {
    uint16_t pressed  = s.buttons & ~g_prev;
    uint16_t released = g_prev & ~s.buttons;
    DWORD now = GetTickCount();
    if (pressed & (uint16_t)~PAD_RSTICK) g_padPressAt = now ? now : 1;

    // Self-heal after an addon /reload: re-announce the mode now and then.
    if (pressed && now - g_lastModeSend > kModeResendMs) SendMode();

    if (pressed & PAD_RSTICK) {
        g_pointerMode = !g_pointerMode;
        g_wheelArm = false;
        if (g_pointerMode) {           // leave set switching cleanly
            // Wayland keeps drawing the hardware cursor where it was (programs
            // can't move it), so hide it; the addon draws one at WoW's pointer.
            CursorHide_Set(true);
            g_camActive = false;
            if (g_lt && !Signal_Tap(SIG_LT_OFF)) g_resetOwed |= 1;
            if (g_rt && !Signal_Tap(SIG_RT_OFF)) g_resetOwed |= 2;
            g_lt = g_rt = false;
        } else {
            ReleaseWarp();
            Inject_MouseButton(MOUSE_LEFT, false);
            Inject_MouseButton(MOUSE_RIGHT, false);
            g_clickHeld[0] = g_clickHeld[1] = false;
            ParkPointer(c);   // camera look resumes with the pointer under the crosshair
        }
        if (Signal_Tap(g_pointerMode ? SIG_POINTER_ON : SIG_POINTER_OFF)) g_announcedAt = now ? now : 1;
        else g_modeOwed = true;
        if (!g_pointerMode) {
            // Pointer is back under the crosshair, where the desktop still draws
            // the cursor, so the real cursor can show again (once camera look,
            // which hides it anyway, has resumed).
            Sleep(60);
            CursorHide_Set(false);
        }
        Log_Write("MAP pointer mode %s", g_pointerMode ? "on" : "off");
    }
    if (Cut()) return;
    if (pressed & PAD_LSTICK) Signal_Tap(SIG_L3);
    // LB / RB: target on press. Holding both also switches the right stick to zoom.
    if (pressed & PAD_LB) Signal_Tap(SIG_LB);
    if (pressed & PAD_RB) Signal_Tap(SIG_RB);
    bool both = (s.buttons & PAD_LB) && (s.buttons & PAD_RB);
    if (both != g_zoom && Signal_Tap(both ? SIG_ZOOM_ON : SIG_ZOOM_OFF)) {
        g_zoom = both;
        g_zoomAcc = 0;
    }
    // One bumper held alone (not in pointer mode): the right stick flicks
    // through targets instead of turning the camera (party cycle on the
    // friendly bumper; the addon decides what each bumper's flicks do).
    // Only after the bumper has been held a moment: a quick tap (targeting)
    // must never stop the camera.
    int want = 0;
    if (c.bumperFlick && !both && !g_pointerMode)
        want = (s.buttons & PAD_LB) ? 1 : (s.buttons & PAD_RB) ? 2 : 0;
    if (want != g_cycleWant) { g_cycleWant = want; g_cycleSince = now; }
    int cycle = (want && now - g_cycleSince >= kCycleHoldMs) ? want : 0;
    if (cycle != g_cycle) {
        g_cycle = cycle;
        // Stick already tilted up/down when the hold starts (you were turning
        // the camera): wait until it's back in the middle before flicking.
        g_flickDir = (cycle && fabsf(s.ry) >= 0.3f) ? kFlickBlocked : 0;
    }

    // Back + A / Back + B: real Enter / Esc keys. The chat box takes every key
    // while you type (the addon's bindings never fire there), but it does
    // understand Enter (send / open chat) and Esc (close). The chord eats the
    // A/B press and Back's own map/bags action.
    if (s.buttons & PAD_BACK) {
        BYTE vk = 0;
        if (pressed & PAD_A) vk = VK_RETURN;
        else if (pressed & PAD_B) vk = VK_ESCAPE;
        if (vk) {
            g_chordUsed = true;
            pressed &= (uint16_t)~(PAD_A | PAD_B);
            // keeps the chat box for typing instead of the on-screen keyboard).
            if (vk == VK_RETURN) Signal_Tap(SIG_PAD_ENTER);
            if (!Cut() && Inject_Key(vk, true)) {
                TapWait(20);
                Inject_Key(vk, false);
                Log_Write("MAP Back+%s -> %s", vk == VK_RETURN ? "A" : "B", vk == VK_RETURN ? "Enter" : "Esc");
                g_reannounce = true;
            }
        }
    }
    if (Cut()) return;

    // Back: tap = map, hold = bags. Start: on release. Both suppressed when
    // used in a chord (Back+Start kill switch, Back+A/B).
    if (pressed & PAD_BACK) { g_backDownAt = now; g_backHoldSent = false; }
    if ((s.buttons & PAD_BACK) && !g_chordUsed && !g_backHoldSent && now - g_backDownAt >= (DWORD)c.backHoldMs) {
        Signal_Tap(SIG_BACK_HOLD);
        g_backHoldSent = true;
    }
    // the unplug that follows closes it (WHEEL_CLOSE, g_startSent).
    if ((released & PAD_BACK) && !g_chordUsed && !g_backHoldSent) Signal_Tap(SIG_BACK_TAP);
    if ((released & PAD_START) && !g_chordUsed) {
        Signal_Tap(SIG_START);
        g_startSent = true;
        g_resetOwed &= ~8;
        if (!g_pointerMode) {
            g_wheelArm = !g_wheelArm;
            g_wheelArmAt = now ? now : 1;
            Log_Write("WHEEL Start: %s", g_wheelArm ? "the wheel should be opening (angle path armed)"
                                                    : "the wheel should be closing (angle path disarmed)");
        }
    }
    // ignore a B in more ways than the DLL can know (its wake guard, the keyboard's delete key, an item put back, a held window),
    // and the wheel then stays open. It is cleared only where WHEEL_CLOSE goes out (an unplug / a focus loss below).
    if (g_wheelArm && (pressed & (PAD_A | PAD_B | PAD_BACK))) {
        g_wheelArm = false;
        Log_Write("WHEEL Start arm cleared (%s pressed)", (pressed & PAD_A) ? "A" : (pressed & PAD_B) ? "B" : "Back");
    }
    if (!(s.buttons & (PAD_BACK | PAD_START))) g_chordUsed = false;

    // Face buttons and D-pad: always slot signals (the addon decides what they do).
    // Utility ring: the button on the ring's bar slot (in its trigger set).
    int curSet = (g_lt && g_rt) ? 3 : g_lt ? 1 : g_rt ? 2 : 0;
    if (Cut()) return;
    for (int i = 0; i < 8; ++i) {
        const FaceMap& f = kFace[i];
        // refused): no further press of this update. Releases below still go out (they are never refused).
        if ((pressed & f.bit) && Cut()) continue;
        // Spell waiting for its location (the game shows its cast cursor): A or
        // the same button again places it (left click at the crosshair), B
        // cancels it (Esc). The press goes no further. Not with a window open
        // (an enchant scroll used from the bags: A still navigates); the addon
        // tells us by setting its blank cursor.
        if (pressed & f.bit) {
            int slotId = curSet * 8 + i;
            bool same = slotId == g_lastSlot;
            if (f.slot == SIG_A) same = true;   // A places too
            bool aiming = !g_pointerMode && CursorHide_GroundTargeting();
            bool veto = aiming && CursorHide_MenuVeto();
            if (aiming && (same || f.slot == SIG_B) && veto)
                Log_Write("MAP %s while aiming: window open, normal press", f.name);
            if (aiming && !veto && (same || f.slot == SIG_B)) {
                if (same && !MayClick(now)) {
                    Log_Write("MAP ground target: not placed (the add-on is not told our mode yet)");
                } else if (same) {
                    // Camera look must be off first: in camera look a left click is
                    // "both buttons" (a step forward) instead of placing the spell.
                    // Same as the crosshair peek: hide the cursor, pause camera look.
                    bool noPeek = c.peekDelayMs <= 0;   // peek off: camera look is always on
                    if (g_camActive || noPeek) {
                        CursorHide_Set(true);
                        Signal_Tap(SIG_CAM_IDLE);
                        g_camActive = false;
                        g_accX = g_accY = 0;
                        TapWait(60);          // let the game stop camera look
                    }
                    Inject_MouseButton(MOUSE_LEFT, true);
                    TapWait(20);
                    Inject_MouseButton(MOUSE_LEFT, false);
                    if (noPeek) {             // nothing else will turn it back on
                        TapWait(30);
                        CursorHide_Set(false);
                        Signal_Tap(SIG_CAM_ACTIVE);
                    }
                } else if (Inject_Key(VK_ESCAPE, true)) {
                    TapWait(20);
                    Inject_Key(VK_ESCAPE, false);
                    g_reannounce = true;
                }
                g_eaten[i] = true;
                Log_Write("MAP ground target %s (%s)", same ? "placed" : "cancelled", f.name);
                continue;
            }
            g_lastSlot = slotId;
        }
        if (g_eaten[i]) {
            if (released & f.bit) g_eaten[i] = false;
            continue;
        }
        if ((pressed & f.bit) && c.ringSlot == curSet * 10 + (i + 1) && !g_pointerMode) {
            g_ringHeld = i;
            g_ringDir = 0;
            g_ringCentreAt = now;
        }
        if ((released & f.bit) && g_ringHeld == i) g_ringHeld = -1;   // the slot's own key-up fires it
        if (pressed & f.bit) {
            ResendSet(c);
            if (Cut()) continue;
            // X in the default set: interact first (it may change target), then attack.
            // addon keeps its blank cursor fresh only then): right-click at the
            // crosshair first, which reaches objects too (herbs, ore, chests, mail,
            // doors); the X binding then interacts with the unit there or the target.
            // Camera turning: INTERACT = "nearest enemy if nothing", then X.
            if (f.slot == SIG_X && !g_lt && !g_rt) {
                bool peekWorld = !g_pointerMode && !g_camActive && c.peekDelayMs > 0 &&
                                 !CursorHide_GroundTargeting() && CursorHide_BlankRecent() &&
                                 MayClick(now);
                if (peekWorld) {
                    if (Inject_MouseButton(MOUSE_RIGHT, true)) {
                        TapWait(20);
                        Inject_MouseButton(MOUSE_RIGHT, false);
                        if (c.logButtons) Log_Write("MAP X: right-click at the crosshair");
                    }
                } else if (Signal_Down(SIG_INTERACT)) {
                    g_interactHeld = true;
                }
            }
            if (!Cut() && Signal_Down(f.slot)) {
                g_heldSig[i] = f.slot;
                // re-announcement / set re-send, which can take 100-200 ms), so the add-on's own hold is never younger
                DWORD dt = GetTickCount();
                g_holdDownAt[i] = dt ? dt : 1; g_holdFires[i] = 0;
                // fires end for its press, so a fire always belongs to the button pressed LAST (Nav.lua Nav.ArmedHold)
                if (i == 4 || i == 6) { int o = i == 4 ? 6 : 4; if (g_heldSig[o] >= 0) g_holdFires[o] = kHoldFireMax; }
            }
        }
        if ((released & f.bit) && f.slot == SIG_X && g_interactHeld) {
            Signal_Up(SIG_INTERACT);
            g_interactHeld = false;
        }
        if ((released & f.bit) && g_heldSig[i] >= 0) {
            Signal_Up((Signal)g_heldSig[i]);
            g_heldSig[i] = -1;
            g_holdDownAt[i] = 0; g_holdFires[i] = 0;
        }
    }
    UpdateHoldFire(c);
}

// Camera look keeps turning while a signal tap waits between its key events
// (LB/RB, Start, Back... are paged F-keys (2m; Ctrl+Alt combos until 2l) with a few ms between keys). Without
// this the camera froze for ~40-80 ms on every such press: a visible stutter.
const ControllerState* g_waitS = nullptr;   // set during Mapper_Update only
const Config*          g_waitC = nullptr;
double                 g_handled = 0;       // seconds of motion already sent during waits

void CameraMotion(float x, float y, const Config& c, double dt) {
    float mag = sqrtf(x * x + y * y);
    if (mag <= 0.0f) return;
    if (mag > 1.0f) { x /= mag; y /= mag; mag = 1.0f; }
    float shaped = powf(mag, c.cursorCurve) / mag;
    float yDir = c.cameraInvertY ? 1.0f : -1.0f;
    g_accX += x * shaped * c.cameraSpeed * dt;
    g_accY += y * yDir * shaped * c.cameraSpeed * dt;
    int dx = (int)g_accX, dy = (int)g_accY;
    g_accX -= dx; g_accY -= dy;
    if (dx || dy) { Inject_MouseMove(dx, dy); g_movedMotion = true; }
}

void TapWait(DWORD ms) {
    Rumble_TimeCheck();
    const ControllerState* s = g_waitS;
    bool camera = s && g_waitC && g_mode == MODE_CONTROLLER && !g_pointerMode && !g_zoom && g_ringHeld < 0 &&
                  (g_camActive || g_waitC->peekDelayMs <= 0) && (g_smX != 0.0f || g_smY != 0.0f);
    if (!camera) { Sleep(ms); return; }
    LARGE_INTEGER f, a, b;
    QueryPerformanceFrequency(&f);
    QueryPerformanceCounter(&a);
    Sleep(ms);
    QueryPerformanceCounter(&b);
    double el = (double)(b.QuadPart - a.QuadPart) / (double)f.QuadPart;
    if (el > 0.1) el = 0.1;
    CameraMotion(g_smX, g_smY, *g_waitC, el);
    g_handled += el;
}

// setting its wheel cursor, CursorHide_WheelRecent). The right stick picks a
// wedge by its ANGLE, like the utility ring, instead of moving the pointer: 8
// sectors of 45 degrees (wedge 1 = up, clockwise), once the stick is past
// kWheelPick (after the radial deadzone); the current wedge is kept until the
// stick is more than 22.5 + kWheelHystDeg degrees from its centre, so it does not
// flicker at a border. Back under kWheelRest = centre (RING_DIR_0: the addon keeps
// its selection; the next push is always reported, even to the same wedge).
// The pointer does not move, so it can never be pinned at a screen edge (the
// cause of the hard diagonals: a pinned pointer turns up-right into right).
// The wedges arrive as the ring's RING_DIR_n signals; the addon routes them to
// the wheel while it is shown (Radial.lua WP.RingDirSignal).
const float kWheelPick    = 0.35f;
const float kWheelRest    = 0.15f;
const float kWheelHystDeg = 8.0f;

int WheelSector(float rx, float ry, int cur) {
    const float kPi = 3.14159265f;
    float ang = atan2f(rx, ry);                    // 0 = up, clockwise positive
    if (ang < 0) ang += 2.0f * kPi;
    int raw = (int)((ang + kPi / 8.0f) / (kPi / 4.0f)) % 8 + 1;
    if (cur >= 1 && cur <= 8) {
        float centre = (float)(cur - 1) * (kPi / 4.0f);
        float d = fabsf(ang - centre);
        if (d > kPi) d = 2.0f * kPi - d;
        if (d <= kPi / 8.0f + kWheelHystDeg * kPi / 180.0f) return cur;
    }
    return raw;
}

void UpdateWheel(const ControllerState& s, const Config& c, bool freeze) {
    if (freeze) {
        g_accX = g_accY = 0;
        g_smX = g_smY = 0;
    }
    (void)c;
    if (!g_wheelOn) {
        g_wheelOn = true;
        g_wheelDir = -1;
    }
    float mag = sqrtf(s.rx * s.rx + s.ry * s.ry);
    int dir = g_wheelDir;
    if (mag >= kWheelPick) dir = WheelSector(s.rx, s.ry, g_wheelDir);
    else if (mag < kWheelRest || g_wheelDir < 0) dir = 0;
    if (dir != g_wheelDir) {
        g_wheelDir = dir;
        Signal_Tap((Signal)(SIG_RING_DIR_0 + dir));
    }
}

// main menu wheel cannot be open then.
bool CameraLookNow() {
    CURSORINFO ci = {};
    ci.cbSize = sizeof(ci);
    return GetCursorInfo(&ci) && ci.hCursor == nullptr && PointerAtCentre();
}

// the SetCursor hook) in the last 300 ms: wedges by angle, the pointer frozen (as 2j); 2 = Start
// opened the wheel and nothing closed it since (A, B, Back, Start again, pointer mode, desktop
// mode): wedges by angle AND the normal pointer / camera motion, so nothing is lost when no wheel
// opened (Start in combat: the add-on refuses). 0 = neither: the stick moves the pointer (the
// add-on then reads the pointer's offset, Radial.lua). The arm also ends when camera look is seen
// (no cursor with the pointer at the window centre) and after kWheelArmMaxMs. No "pointer frozen"
// with no wheel only lights the hidden utility ring, so the arm can safely outlive a refused Start.
int WheelPath() {
    if (CursorHide_WheelRecent()) return 1;
    if (!g_wheelArm) return 0;
    DWORD now = GetTickCount();
    if (now - g_wheelArmAt >= kWheelArmMaxMs) {
        g_wheelArm = false;
        Log_Write("WHEEL Start arm cleared (1 minute)");
        return 0;
    }
    // in the world, no wheel" is gone. On the real client it cleared the arm 0.8-1.0 s after Start WITH the wheel on
    // the screen, every time the wheel was really open (10/10 at 8 fps): the wheel's own cursor, set by the add-on
    // every 0.05 s while the wheel shows (Radial.lua), reads as "blank" here (the catalogue never logged a wheel
    // image: add-on cursor textures reach the hook with no visible pixel). The arm now holds while the wheel is
    // shown, whatever the frame rate; it ends on A, B, Back, Start again, pointer mode, desktop mode, a released
    // controller state, after 1 minute, and when camera look is seen (below): the wheel is an add-on window, so
    // camera look is off while it shows, and it comes back when the wheel closes or Start was refused (combat).
    if (CameraLookNow()) {
        if (now - g_wheelArmAt < kWheelArmGraceMs) return 0;   // the wheel may still be opening
        g_wheelArm = false;
        Log_Write("WHEEL Start arm cleared (camera look is on: no wheel opened, combat?)");
        return 0;
    }
    return 2;
}

void UpdatePointer(const ControllerState& s, const Config& c, double dt) {
    int path = g_ringHeld < 0 ? WheelPath() : 0;
    if (path != g_wheelPath) {
        if (path && !g_wheelPath)
            Log_Write("WHEEL open (%s): right stick picks wedges by angle", path == 1 ? "wheel cursor seen" : "Start pressed, wheel cursor not seen");
        else if (path)
            Log_Write("WHEEL path now: %s", path == 1 ? "wheel cursor seen" : "Start pressed (wheel cursor gone)");
        else
            Log_Write("WHEEL closed (%s): right stick moves the pointer / camera again",
                      g_wheelArm ? "ring held" : "wheel cursor gone 300 ms and no Start arm");
        g_wheelPath = path;
    }
    if (path) {
        UpdateWheel(s, c, path == 1);
        if (path == 1) return;   // 2: the motion below runs too (camera / pointer, as without the wheel)
    } else {
        g_wheelOn = false;
    }
    if (g_ringHeld >= 0) {
        // Ring held: the stick picks a wedge instead of turning the camera.
        // Wedge 1 = up, clockwise. Centre only counts after 200 ms, so letting
        // go of stick and button together keeps your pick.
        g_accX = g_accY = 0;
        g_smX = g_smY = 0;
        DWORD now = GetTickCount();
        float mag = sqrtf(s.rx * s.rx + s.ry * s.ry);
        int dir = g_ringDir;
        if (mag >= 0.5f) {
            float ang = atan2f(s.rx, s.ry);                // 0 = up, clockwise positive
            if (ang < 0) ang += 6.2831853f;
            dir = (int)((ang + 0.3926991f) / 0.7853982f) % 8 + 1;
            g_ringCentreAt = now;
        } else if (mag < 0.25f && now - g_ringCentreAt >= 200) {
            dir = 0;
        } else if (mag >= 0.25f) {
            g_ringCentreAt = now;
        }
        if (dir != g_ringDir) {
            g_ringDir = dir;
            Signal_Tap((Signal)(SIG_RING_DIR_0 + dir));
        }
        return;
    }
    if (g_cycle) {
        // Flick: past 0.6 fires once, back under 0.3 re-arms; holding it
        // repeats (first after 450 ms, then every 300 ms) to scroll the list.
        // Only the stick's up/down is used: left/right keeps turning the
        // camera below, so holding a bumper never freezes it.
        DWORD now = GetTickCount();
        int dir = s.ry <= -0.6f ? 1 : s.ry >= 0.6f ? -1 : 0;   // stick down = next
        if (dir == 0 && fabsf(s.ry) < 0.3f) g_flickDir = 0;
        if (dir != 0 && g_flickDir != kFlickBlocked && (dir != g_flickDir || (LONG)(now - g_flickNext) >= 0)) {
            bool first = dir != g_flickDir;
            g_flickDir = dir;
            g_flickNext = now + (first ? 450 : 300);
            Signal sig = g_cycle == 1 ? (dir > 0 ? SIG_LB_FLICK_DOWN : SIG_LB_FLICK_UP)
                                      : (dir > 0 ? SIG_RB_FLICK_DOWN : SIG_RB_FLICK_UP);
            Signal_Tap(sig);
        }
    }
    if (g_zoom) {
        // Zoom instead of turning: right stick up = zoom in (wheel away).
        g_accX = g_accY = 0;
        g_smX = g_smY = 0;
        g_zoomAcc += s.ry * c.zoomSpeed * dt;
        int notches = (int)g_zoomAcc;
        g_zoomAcc -= notches;
        Inject_MouseWheel(notches);
        return;
    }
    float x = s.rx, y = g_cycle ? 0.0f : s.ry;   // party cycle borrows up/down
    if (c.camSmooth && !g_pointerMode) {
        // Smooth camera: ease the stick value (exponential, SmoothMs time
        // constant) so turning glides between the game's frames.
        float a = 1.0f - expf(-(float)dt * 1000.0f / c.smoothMs);
        g_smX += (x - g_smX) * a;
        g_smY += (y - g_smY) * a;
        if (x == 0.0f && y == 0.0f && fabsf(g_smX) + fabsf(g_smY) < 0.02f) g_smX = g_smY = 0;
        x = g_smX; y = g_smY;
    } else {
        g_smX = x; g_smY = y;
    }
    float mag = sqrtf(x * x + y * y);
    DWORD now = GetTickCount();
    if (mag <= 0.0f) {
        g_accX = g_accY = 0;
        ReleaseWarp();   // stick at rest: give the real mouse its freedom back
        if (g_camActive && c.peekDelayMs > 0 && now - g_stickIdleAt >= (DWORD)c.peekDelayMs) {
            // Camera look freezes WoW's pointer; in menus our motion moves it.
            POINT p = {};
            GetCursorPos(&p);
            // Verified under Proton: during camera look Windows reports no cursor
            // (hCursor NULL, with the pointer at the centre); in menus there is
            // one. Pointer-frozen as a fallback.
            CURSORINFO ci = {};
            ci.cbSize = sizeof(ci);
            GetCursorInfo(&ci);
            bool camera = (ci.hCursor == nullptr && PointerAtCentre()) ||
                          (g_movedMotion && p.x == g_activeStartPt.x && p.y == g_activeStartPt.y);
            if (c.logButtons)   // debug aid
                Log_Write("PEEK %s (pointer %ld,%ld -> %ld,%ld, hCursor %p)", camera ? "camera: hiding cursor" : "menu: no peek",
                          g_activeStartPt.x, g_activeStartPt.y, p.x, p.y, (void*)ci.hCursor);
            if (camera) { CursorHide_Set(true); Sleep(20); } // hide BEFORE the game shows its cursor
            Signal_Tap(SIG_CAM_IDLE);
            g_camActive = false;
        }
        return;
    }
    g_stickIdleAt = now;
    if (!g_camActive && !g_pointerMode && c.peekDelayMs > 0) {
        CursorHide_Set(false);
        Signal_Tap(SIG_CAM_ACTIVE); // camera look back on before any motion arrives
        g_camActive = true;
        g_movedMotion = false;
        GetCursorPos(&g_activeStartPt);
    }
    if (mag > 1.0f) { x /= mag; y /= mag; mag = 1.0f; }

    bool pointer = g_pointerMode; // menus without pointer mode use camera speed
    float shaped = powf(mag, c.cursorCurve) / mag;
    float speed  = pointer ? c.cursorSpeed : c.cameraSpeed;
    if (pointer && c.precisionButton && (s.buttons & c.precisionButton)) speed *= c.precisionScale;
    float yDir = (!pointer && c.cameraInvertY) ? 1.0f : -1.0f;

    g_accX += x * shaped * speed * dt;
    g_accY += y * yDir * shaped * speed * dt;
    int dx = (int)g_accX, dy = (int)g_accY;
    g_accX -= dx; g_accY -= dy;
    if (!dx && !dy) return;

    RECT r;
    bool haveRect = GameWindow_ClientRectScreen(&r);
    POINT p;
    GetCursorPos(&p);
    long tx = p.x + dx, ty = p.y + dy;
    if (haveRect && (c.clampToWindow || pointer)) {
        if (tx < r.left) tx = r.left; else if (tx > r.right - 1) tx = r.right - 1;
        if (ty < r.top) ty = r.top;   else if (ty > r.bottom - 1) ty = r.bottom - 1;
        dx = (int)(tx - p.x); dy = (int)(ty - p.y);
    }
    if (pointer && c.pointerWarp) WarpPointer(tx, ty);   // experimental PointerWarp option
    else Inject_MouseMove(dx, dy);
    g_movedMotion = true;
}

// the same button's last key is a bounce). Start and Back act on release, so Back +
// Start (kill switch) and Back + another button send neither (g_chordUsed, shared
// with UpdateKillSwitch). Nothing on the sticks, triggers, bumpers, X, Y, L3, R3.
void GlueTap(BYTE vk) {
    Inject_Key(vk, true);
    Sleep(20);
    Inject_Key(vk, false);
}

// A real keyboard key (down or up) less than ms ago.
bool RealKeyWithin(DWORD ms, DWORD now) {
    unsigned long t = 0;
    // unsigned difference then wrapped to ~49 days and called that fresh key old.
    return Hooks_LastRealKey(&t) && (LONG)(now - (DWORD)t) < (LONG)ms;
}

bool PersonBusy(const Config& c, DWORD now) {
    return RealKeyWithin((DWORD)c.keyQuietMs, now) || Hooks_RealKeyHeld() || Hooks_RealButtonHeld();
}
// event, no real key or button held), so the add-on hears of the mouse / keyboard within about a quarter of a
// second after the last key of a burst, never in the middle of one, never under a held key (a held Shift would
// otherwise lose its effect when our tap lets go of Shift).
const DWORD kModeGapMs = 250;
bool ModeSignalWaits(DWORD now) {
    return RealKeyWithin(kModeGapMs, now) || Hooks_RealKeyHeld() || Hooks_RealButtonHeld();
}

// after a person took over (desktop), the trigger / zoom resets after a silent cleanup (controller mode
// only: in desktop mode the add-on has no binding for them, and an unbound numpad key would reach the
// game or an edit box). A tap cut short by real input stays owed.
bool TapPage(BYTE vk) {
    if (!Inject_Key(vk, true)) return false;
    TapWait(15);
    Inject_Key(vk, false);
    return true;
}

void PayOwed(const Config& c, DWORD now) {
    if (!g_modeOwed && !g_resetOwed && !g_pageHealOwed) return;
    struct Paying { Paying() { g_paying = true; } ~Paying() { g_paying = false; } } paying;
    // the other window and the add-on's page stays on): press and release the page keys once, alone.
    // add-on ignores its pages there): owed until then.
    // harmless in both modes; F6 alone only in controller mode (in desktop mode page A means nothing to the add-on, and a left
    // page A ends with the next wake's F6).
    if (g_pageHealOwed && !PersonBusy(c, now) && GameWindow_IsForeground()) {
        bool ok = TapPage(kPageKeyB);
        if (ok && g_mode == MODE_CONTROLLER) ok = TapPage(kPageKeyA);
        if (ok) { g_pageHealOwed = false; Log_Write("Page keys pressed and let go once after a focus change (the add-on's pages off)"); }
    }
    if (!g_modeOwed && !g_resetOwed) return;
    if (g_modeOwed) {
        // cursor is gone
        if (ModeSignalWaits(now)) return;
        if (!SendMode()) return;
        g_modeOwed = false;
        Log_Write("MODE %s: the add-on was told (a pause in typing)", g_mode == MODE_CONTROLLER ? "controller" : "desktop");
    }
    if (!g_resetOwed || g_mode != MODE_CONTROLLER || g_wakeUntil || PersonBusy(c, now)) return;
    int was = g_resetOwed;
    if ((g_resetOwed & 1) && Signal_Tap(SIG_LT_OFF)) g_resetOwed &= ~1;
    if ((g_resetOwed & 2) && Signal_Tap(SIG_RT_OFF)) g_resetOwed &= ~2;
    if ((g_resetOwed & 4) && Signal_Tap(SIG_ZOOM_OFF)) g_resetOwed &= ~4;
    if ((g_resetOwed & 8) && Signal_Tap(SIG_WHEEL_CLOSE)) g_resetOwed &= ~8;
    if (was != g_resetOwed) Log_Write("Owed reset signals sent (0x%x, still owed 0x%x)", was & ~g_resetOwed, g_resetOwed);
}

// during it, and the glue screens see no other key while an edit box has the focus (keyprobe 2026-11-15).
// The glue Lua already polls the pointer (GetCursorPosition) for "mouse used"; a move of exactly one
// A pointer move injects no keyboard event and no click: it cannot change typed text (an edit box ignores
// motion) and it never happens while a real mouse button is held (no drag). The pointer always goes back
// to where it was, unless a person moved it meanwhile (then theirs wins and it is left alone).
// back): the hook's view, or the system's own button state (the mouse hook failed or dropped an event).
bool MouseButtonDown() {
    return Hooks_RealButtonHeld() || (GetAsyncKeyState(VK_LBUTTON) & 0x8000) || (GetAsyncKeyState(VK_RBUTTON) & 0x8000)
        || (GetAsyncKeyState(VK_MBUTTON) & 0x8000);
}

const char* NudgeBlocked(const ControllerState& s, const Config& c, bool focused, bool glue, DWORD now) {
    if (!c.glueNudge) return "off in wowpad.ini ([Glue] PadNudge=0)";
    if (!g_enabled) return "kill switch";
    if (!glue) return "glue keys off (world)";
    if (!focused) return "game window not in front";
    if (!s.connected) return "pad disconnected";
    if (MouseButtonDown()) return "a mouse button is held";
    unsigned long mt = 0;
    if (Hooks_LastRealMouseMove(&mt) && (LONG)(now - (DWORD)mt) < (LONG)kNudgeMouseMs) return "the mouse is in use";
    if (RealKeyWithin((DWORD)c.keyQuietMs, now) || g_kbQuiet) return "the keyboard or mouse is in use";
    return nullptr;
}

// Back to where the nudge started, if nobody moved the pointer meanwhile (and only with the window in front).
void NudgeBack(const char* why) {
    if (g_nudge != 1) return;
    g_nudge = 0;
    POINT p;
    if (!GetCursorPos(&p) || p.x != g_nudgeTo.x || p.y != g_nudgeTo.y) {
        Log_Write("Glue nudge: the pointer was moved meanwhile, left where it is (%s)", why);
        return;
    }
    if (MouseButtonDown()) { Log_Write("Glue nudge: a mouse button is held, pointer left 1 px off (%s)", why); return; }
    if (!Inject_PlacePointer(g_nudgeFrom.x, g_nudgeFrom.y, 20))
        Log_Write("Glue nudge: game not in front, pointer left 1 px off (%s)", why);
}

void UpdateGlueNudge(const ControllerState& s, const Config& c, bool focused, bool glue) {
    DWORD now = GetTickCount();
    bool active = PadActive(s);
    bool used = ((s.buttons & ~g_prev) != 0) || (active && !g_padWasActive);
    g_padWasActive = active;
    const char* why = NudgeBlocked(s, c, focused, glue, now);
    if (why) {
        if (g_nudge == 1) NudgeBack(why);
        if (g_nudgeOn) { g_nudgeOn = false; Log_Write("Glue nudge off: %s", why); }
        return;
    }
    if (!g_nudgeOn) {
        g_nudgeOn = true;
        g_nudgeFirstDue = true;
        Log_Write("Glue nudge on: pad connected (the pointer moves 1 px for %d ms on pad use, at most every %d ms; "
                  "never a key or a click)", c.glueNudgeHoldMs, c.glueNudgeEveryMs);
    }
    if (g_nudge == 1) {
        if (now - g_nudgeAt >= (DWORD)c.glueNudgeHoldMs) NudgeBack("done");
        return;
    }
    if (!(g_nudgeFirstDue || used)) return;
    if (g_nudgedEver && now - g_lastNudgeAt < (DWORD)c.glueNudgeEveryMs) return;
    RECT r;
    POINT p;
    if (!GameWindow_ClientRectScreen(&r) || !GetCursorPos(&p)) return;
    if (p.x < r.left || p.x > r.right - 1 || p.y < r.top || p.y > r.bottom - 1) return;   // pointer outside the game
    long dx = (p.x + 1 <= r.right - 1) ? 1 : -1;
    g_nudgeFirstDue = false;
    g_lastNudgeAt = now;
    g_nudgedEver = true;
    if (!Inject_PlacePointer(p.x + dx, p.y, 20)) return;
    POINT q;
    if (!GetCursorPos(&q) || q.x != p.x + dx || q.y != p.y) {
        if (!g_nudgeFailLogged) { g_nudgeFailLogged = true; Log_Write("Glue nudge: the pointer did not move (this desktop refuses it): no markers"); }
        return;
    }
    g_nudgeFrom = p;
    g_nudgeTo = q;
    g_nudge = 1;
    g_nudgeAt = GetTickCount();
    if (c.logButtons) Log_Write("Glue nudge: pointer %ld,%ld -> %ld,%ld (pad used)", p.x, p.y, q.x, q.y);
}

void UpdateGlueKeys(const ControllerState& s, const Config& c) {
    uint16_t pressed  = s.buttons & ~g_prev;
    uint16_t released = g_prev & ~s.buttons;
    DWORD now = GetTickCount();
    if ((s.buttons & PAD_BACK) && (pressed & (uint16_t)~PAD_BACK)) g_chordUsed = true;

    // off by hand (no world sign came). Start alone is a child's easy accident.
    // Start pressed or released while a bumper is held sends no Enter.
    const uint16_t kRescue = PAD_LB | PAD_RB | PAD_START;
    if (pressed & PAD_START) { g_glueStartAt = now ? now : 1; g_glueStartLong = false; }
    if ((s.buttons & PAD_START) && (s.buttons & (PAD_LB | PAD_RB))) g_chordUsed = true;
    if ((s.buttons & kRescue) == kRescue && !(s.buttons & PAD_BACK)) {
        if (!g_glueChordAt) g_glueChordAt = now ? now : 1;
    } else {
        g_glueChordAt = 0;
    }
    if (g_glueChordAt && g_glueStartAt && !g_glueStartLong && now - g_glueChordAt >= kGlueForceOffMs) {
        g_glueStartLong = true;
        g_glueChordAt = 0;
        g_chordUsed = true;   // its release must not open the radial menu either
        GlueKeys_ForceOff("LB + RB + Start held 3 s on the pad");
        return;
    }

    for (int i = 0; i < 8; ++i) {
        const GlueKey& k = kGlue[i];
        if (!((k.onRelease ? released : pressed) & k.bit)) continue;
        if (k.onRelease && g_chordUsed) continue;
        if (k.bit == PAD_START && (g_glueStartLong || !g_glueStartAt)) continue;
        if (g_glueTapped[i] && now - g_glueTapAt[i] < kGlueRepeatMs) {
            if (c.logButtons) Log_Write("GLUE %s: too soon after the last one, ignored", k.pad);
            continue;
        }
        g_glueTapped[i] = true;
        g_glueTapAt[i] = now;
        GlueTap(k.vk);
        if (c.logButtons) Log_Write("GLUE %s -> %s", k.pad, k.key);
    }
    if (released & PAD_START) g_glueStartAt = 0;
    if (!(s.buttons & (PAD_BACK | PAD_START))) g_chordUsed = false;
}

bool PadActive(const ControllerState& s) {
    return s.connected && (s.buttons || s.lx || s.ly || s.rx || s.ry || s.lt > 0.0f || s.rt > 0.0f);
}

// further key, click, motion), the pad goes silent at once (desktop, owed signals) as the next poll would do.
void CutUpdate(const char* where) {
    // Already in desktop mode (the owed "desktop" being retried by PayOwed while the hook is lost): nothing to silence
    // (every press is refused until a probe is seen) and the keyboard-quiet rule is not armed again (it would clear at the
    // next poll and re-arm at the next retry: two log lines every 10 ms while the hook stays lost).
    if (g_cutMonitor) {
        if (!g_monitorCutSaid) {
            g_monitorCutSaid = true;
            Log_Write("Input monitoring not confirmed (%s): the rest of the update is dropped; the pad is silent until our probe is seen again", where);
        }
        if (g_mode != MODE_CONTROLLER) return;
        g_kbQuiet = true;
        SetMode(MODE_DESKTOP, "input monitoring not confirmed", true);
        return;
    }
    bool was = g_kbQuiet;
    g_kbQuiet = true;
    if (g_mode == MODE_CONTROLLER) SetMode(MODE_DESKTOP, "real input during the pad's update", true);
    if (!was) Log_Write("Keyboard priority: real input during the pad's update (%s): the rest of it is dropped", where);
}

// false at the last poll: UpdateInner sets it on every poll, before any return) every button already down, and each trigger above
// [Input] TriggerThreshold (the worker's deadzone leaves 0 below it), is LATCHED: masked out of the state the mapper sees (button
// up, trigger 0) until the pad reports it released (the trigger back to 0); only a fresh press after that counts. Before 3f the
// unplug path cleared g_prev, so a button held through the replug came back as a NEW press: a new slot key-down, a new hold fire
// (held A on the « Auto sell junk » box went OFF then ON; held Y in the picker cleared a saved slot), Start / Back released after a
// replug fired, LT re-sent its set, RT clicked again in pointer mode. Sticks are not latched (they are not presses: movement and
// the camera resume). One log line per latch (the buttons held); its end is logged with [Log] Buttons.
const char* const kLatchName[16] = { "DPadUp", "DPadDown", "DPadLeft", "DPadRight", "Start", "Back", "L3", "R3",
                                      "LB", "RB", "Guide", "0x0800", "A", "B", "X", "Y" };
void LatchAppend(char* out, size_t cap, size_t* n, const char* w) {
    if (*n && *n + 1 < cap) out[(*n)++] = '+';
    while (*w && *n + 1 < cap) out[(*n)++] = *w++;
    out[*n] = 0;
}
void LatchNames(char* out, size_t cap, uint16_t buttons, bool lt, bool rt) {
    size_t n = 0;
    out[0] = 0;
    for (int b = 0; b < 16; ++b) if (buttons & (1u << b)) LatchAppend(out, cap, &n, kLatchName[b]);
    if (lt) LatchAppend(out, cap, &n, "LT");
    if (rt) LatchAppend(out, cap, &n, "RT");
}
// Wine / Proton a button pressed just before the device is opened is not in that read: it arrives with the NEXT report, together with
// whatever made that report (f4b4: X and LT held from before the connect came with a fresh A 2 s later; 3g counted X as a fresh press,
// its hold fired 5 times, LT re-sent set 1 before A). A single physical change moves one input, so: in the FIRST report after a
// connect (or the game back in front) that changes anything, if an input goes down and there are two or more changes in it, every
// input going down in it is LATCHED like 3f's (masked until let go): fail-safe = a missed press (the fresh A of f4b4 too), never a
// false one. One input going down alone stays a fresh press (3f.3). No time bound: the window is that one report, however late it
// comes (f4b4: 1.95 s after the connect).
// keep the watch open. Blocker 1: the right stick already tilted at the connect, the late X riding on a further tilt = « X alone »,
// a fresh press, its hold sold a bag item at a vendor. Blocker 2: the left stick moved and centred, then a fresh A with the right
// stick starting to turn = « two changes », the fresh A dropped. Now: the watch ends at the FIRST report that changes anything (a
// stick-only report too: after it every press is fresh), and in that report every stick that moved by any amount and every trigger
// whose value changed while it stayed pulled counts as one more change. Values are the deadzoned ones the mapper reads (a change
// noise and latch fresh presses after every connect).
void LateArm(const ControllerState& s, const char* why) {
    g_lateWatch = true;
    g_latePrev = s;
    g_lateWhy = why;
}
int LateBits(uint16_t v) { int n = 0; for (; v; v &= (uint16_t)(v - 1)) ++n; return n; }
void LateCheck(const ControllerState& s) {
    if (!g_lateWatch) return;
    const ControllerState& p = g_latePrev;
    const bool lt = s.lt > 0.0f, rt = s.rt > 0.0f, plt = p.lt > 0.0f, prt = p.rt > 0.0f;
    const uint16_t downs = (uint16_t)(s.buttons & ~p.buttons), ups = (uint16_t)(p.buttons & ~s.buttons);
    const bool ltDown = lt && !plt, rtDown = rt && !prt;
    const int nDown = LateBits(downs) + (ltDown ? 1 : 0) + (rtDown ? 1 : 0);
    const int nUp = LateBits(ups) + ((!lt && plt) ? 1 : 0) + ((!rt && prt) ? 1 : 0);
    // any size: a stick that moved at all (leaving its centre, coming back, or moving while tilted), a trigger whose value changed
    // while it stayed pulled (its going down / up is counted above)
    const int nStick = ((s.lx != p.lx || s.ly != p.ly) ? 1 : 0) + ((s.rx != p.rx || s.ry != p.ry) ? 1 : 0);
    const int nTrig = ((lt && plt && s.lt != p.lt) ? 1 : 0) + ((rt && prt && s.rt != p.rt) ? 1 : 0);   // a pulled trigger's value moving
    const int nAnalog = nStick + nTrig;
    // NEXT report (with the right stick starting to move) was a fresh press. Now the watch ends only at the first report that carries
    // a BUTTON or TRIGGER EDGE (any button going down or up, LT / RT going down or up: every input that can buy, sell, confirm, accept
    // or send is one of those). A report that moves only sticks, or only the VALUE of a trigger that stays pulled, keeps the watch open
    // and carries those values forward, so the next report's stick / trigger movement counts for that report alone (a held trigger
    // drifting, then the late X riding on a stick move, is QA's case with a trigger in the stick's place).
    if (nDown + nUp == 0) {
        if (nAnalog) {
            g_latePrev.lx = s.lx; g_latePrev.ly = s.ly; g_latePrev.rx = s.rx; g_latePrev.ry = s.ry;
            g_latePrev.lt = s.lt; g_latePrev.rt = s.rt;
        }
        return;   // no button / trigger edge yet (or the same state): the watch stays
    }
    g_lateWatch = false;   // this is THE report: the first one with a button or trigger edge; the watch ends here
    if (nDown == 0 || nDown + nUp + nAnalog < 2) return;   // one input going down alone, or no input going down: as it is
    g_latched |= downs;
    g_latchLT = g_latchLT || ltDown;
    g_latchRT = g_latchRT || rtDown;
    for (int b = 0; b < 18; ++b) {   // one line per latched input (16 buttons, LT, RT)
        const bool on = b < 16 ? (downs & (1u << b)) != 0 : b == 16 ? ltDown : rtDown;
        if (!on) continue;
        Log_Write("LATCH late delivery after %s: %s went down with %d other change(s) in the first report: taken as held from before, "
                  "ignored until let go", g_lateWhy, b < 16 ? kLatchName[b] : b == 16 ? "LT" : "RT", nDown + nUp + nAnalog - 1);
    }
}

ControllerState LatchHeld(const ControllerState& s, bool fg) {
    ControllerState m = s;
    const bool wasFg = g_latchFg;
    g_latchFg = fg;
    if (!s.connected) { g_latched = 0; g_latchLT = g_latchRT = false; g_padSlot = -1; g_lateWatch = false; return m; }   // a replug latches anew
    if (g_wasConnected && s.deviceIndex != g_padSlot) {
        // another backend slot with no disconnected poll between (controller_xinput.cpp rescans in the same call when its slot
        // fails): handled as an unplug now (UpdateInner lets everything go, fires nothing) and a connect at the next poll (latched)
        Log_Write("LATCH pad slot %d -> %d without a disconnect: handled as an unplug and a new connection", g_padSlot, s.deviceIndex);
        g_latched = 0; g_latchLT = g_latchRT = false; g_padSlot = -1; g_lateWatch = false;
        return ControllerState{};
    }
    if (!g_wasConnected) {
        g_padSlot = s.deviceIndex;
        g_latched = s.buttons;
        g_latchLT = s.lt > 0.0f;
        g_latchRT = s.rt > 0.0f;
        if (g_latched || g_latchLT || g_latchRT) {
            char names[160];
            LatchNames(names, sizeof(names), g_latched, g_latchLT, g_latchRT);
            Log_Write("LATCH pad connected with %s held: ignored until let go (a held button never counts as a new press)", names);
        }
        LateArm(s, "the connect");
    } else if (fg && !wasFg) {
        // the game back in front: the focus-loss cleanup let the triggers go (g_lt / g_rt / the pointer clicks); held on, they are
        // not pulled again (RT held through an alt-tab clicked again in pointer mode; LT re-sent its set)
        bool lt = s.lt > 0.0f && !g_latchLT, rt = s.rt > 0.0f && !g_latchRT;
        if (lt || rt) {
            g_latchLT = g_latchLT || lt;
            g_latchRT = g_latchRT || rt;
            char names[16];
            LatchNames(names, sizeof(names), 0, lt, rt);
            Log_Write("LATCH game back in front with %s held: ignored until let go", names);
        }
        LateArm(s, "the game back in front");
    } else {
        LateCheck(s);
    }
    bool was = g_latched || g_latchLT || g_latchRT;
    g_latched &= s.buttons;                        // physically released = free: its next press is a fresh one
    if (s.lt <= 0.0f) g_latchLT = false;
    if (s.rt <= 0.0f) g_latchRT = false;
    if (was && !(g_latched || g_latchLT || g_latchRT) && Config_Get().logButtons)
        Log_Write("LATCH over: everything held through the connect / focus change was let go");
    m.buttons = (uint16_t)(s.buttons & ~g_latched);
    if (g_latchLT) m.lt = 0.0f;
    if (g_latchRT) m.rt = 0.0f;
    return m;
}

void UpdateInner(const ControllerState& s, double dt);

const char* RumbleWhyNot(const ControllerState& raw) {
    if (!raw.connected) return "no pad";
    if (!g_fgSample) return "the game is not in front";
    if (!g_enabled) return "kill switch";
    if (g_glue) return "login screens";
    if (g_mode != MODE_CONTROLLER) return "desktop mode";
    if (g_kbQuiet || PersonHolds()) return "a person is using the keyboard or mouse";
    return nullptr;
}
} // namespace

void Mapper_Reset() {
    InitOnce();
    Rumble_Stop("WowPad stopped");
    ReleaseControllerState(false);
}

void Mapper_Update(const ControllerState& raw, double dt) {
    InitOnce();
    Rumble_TimeCheck();
    g_inputMark = Hooks_RealInputCount();
    g_cut = false;
    g_cutMonitor = false;
    g_fgSample = GameWindow_IsForeground();
    UpdateInner(LatchHeld(raw, g_fgSample), dt);
    // owed stop. on = both switches; the slot is the pad's (deviceIndex; a pad without one is slot 0).
    const bool rumbleOn = Config_Get().rumble && AddonSettings_Get().rumble;
    Rumble_Update(raw.connected ? (raw.deviceIndex >= 0 ? raw.deviceIndex : 0) : -1, rumbleOn, RumbleWhyNot(raw));
}

namespace {
void UpdateInner(const ControllerState& s, double dt) {
    // wowpad.ini, adjusted by the addon's options panel
    Config c = Config_Get();
    const AddonSettings as = AddonSettings_Get();
    c.cameraSpeed *= as.camScale;
    c.cursorSpeed *= as.ptrScale;
    c.zoomSpeed   *= as.zoomScale;
    if (as.invertY >= 0)   c.cameraInvertY = as.invertY != 0;
    if (as.peekDelayMs > 0) c.peekDelayMs  = as.peekDelayMs;
    c.walkRun = as.walkRun;
    c.camSmooth = as.camSmooth;
    c.bumperFlick = as.bumperFlick;
    c.ringSlot = as.ringSlot;
    Signal_SetPageSettle((DWORD)c.pageSettleMs);
    GameWindow_Get();

    CursorHide_Install(GameWindow_Get());
    Inject_RetryReleases();
    bool focused = g_fgSample;
    // gets its centre first (its key-up then fires nothing), Start / Back releases send nothing
    // (g_prev is cleared, so no release edge is seen), held keys are let go.
    // are owed (ReleaseControllerState), not lost, and sent when the game is in front again (PayOwed).
    if (g_wasConnected && !s.connected) {
        Rumble_Stop("the pad was unplugged");
        if (g_ringHeld >= 0 && focused && g_mode == MODE_CONTROLLER) { Signal_Tap(SIG_RING_DIR_0); g_ringDir = 0; }
        // (WHEEL_CLOSE), now or once the game is in front again (owed); 3g only wrote « WHEEL closed » in this log
        // open even when the DLL never saw its cursor (pointer mode: Start arms nothing there)
        const bool wheel = g_wheelArm || g_wheelPath != 0 || g_startSent;
        ReleaseControllerState(focused && g_mode == MODE_CONTROLLER);
        if (wheel && g_mode == MODE_CONTROLLER) {
            g_startSent = false;
            if (focused && !Cut() && Signal_Tap(SIG_WHEEL_CLOSE)) Log_Write("WHEEL close sent to the add-on (the pad was unplugged with the wheel open)");
            else { g_resetOwed |= 8; Log_Write("WHEEL close owed to the add-on (the pad was unplugged with the wheel open; told when the game is in front)"); }
        }
        g_chordUsed = false;
        g_glueStartAt = 0;
        g_backHoldSent = true;
        g_prev = 0;
        g_wasConnected = false;
        Log_Write("Pad unplugged: everything let go, nothing fired%s", g_resetOwed ? " (add-on resets owed)" : "");
        return;
    }
    g_wasConnected = s.connected;
    if (focused != g_focused) {
        g_focused = focused;
        // ReleaseControllerState itself) and sent by PayOwed once the game is in front and nobody types.
        if (!focused) {
            // nobody types: PayOwed): back in front, the DLL's angle path is off and the wheel would read nothing from the stick
            const bool wheel = g_wheelArm || g_wheelPath != 0 || g_startSent;
            Rumble_Stop("the game is not in front");
            ReleaseControllerState(false);
            if (wheel && g_mode == MODE_CONTROLLER) {
                g_startSent = false;
                g_resetOwed |= 8;
                Log_Write("WHEEL close owed to the add-on (the game lost the focus with the wheel open; told when it is in front again)");
            }
            // mouse-only player, or a game without the add-on, never gets a key from the DLL)
            if (g_announcedAt || g_mode == MODE_CONTROLLER) g_pageHealOwed = true;
        }
        Hooks_TakeRealPress(); Hooks_TakeRealKey(); Hooks_TakeRealMouseTravel(); // drop alt-tab noise
        Log_Write("Game %s", focused ? "focused" : "not focused: input paused");
    }
    // turn it off between two uses).
    const bool glueNow = GlueKeys_IsOn();
    if (!focused) {
        UpdateGlueNudge(s, c, false, glueNow);
        g_prev = s.buttons;
        return;
    }

    if (UpdateKillSwitch(s)) { g_prev = s.buttons; return; }

    // Mode detection.
    DWORD now = GetTickCount();
    bool realPress  = Hooks_TakeRealPress();
    bool realKey    = Hooks_TakeRealKey();
    // there); 2n then sent F12 + F7 anyway, and F12 reached the player's own binding once the box had closed. 2p told
    // "desktop" only when the add-on was SEEN in controller mode (its camera look: no cursor), else nothing.
    // cursor's state (a cursor another add-on hid before that F6 confirmed it in 2p).
    // they wake it). The add-on may now be in controller mode while a person types: "desktop" (F7+F6, harmless in both modes)
    // is owed and told after the pause in typing (PayOwed). No confirmation is waited for (2q-2r: the mode cursor).
    // world UI (before that the add-on leaves those keys to the player: Core.lua binds them only after it heard the DLL)
    bool ownF6 = Hooks_TakeRealWakeKey(), ownOther = Hooks_TakeRealOwnKey();
    if ((ownF6 || (ownOther && g_announcedAt)) && g_mode == MODE_DESKTOP && !g_glue) {
        g_modeOwed = true;
        if (!g_ownKeySaidAt || now - g_ownKeySaidAt > 10000) {
            g_ownKeySaidAt = now ? now : 1;
            Log_Write("A person pressed one of WowPad's own keys in desktop mode (it may have woken the add-on): \"desktop\" is told "
                      "after the pause in typing (logged once per 10 s)");
        }
    }
    {
        LONG st = Hooks_StaleDropped();
        if (st != g_staleSeen) { Log_Write("Keyboard priority: %ld press(es) of ours not delivered (a real key or click came first)", (long)(st - g_staleSeen)); g_staleSeen = st; }
    }
    long realTravel = Hooks_TakeRealMouseTravel();
    bool realMove   = realTravel >= c.mouseTravel;
    bool padActive  = PadActive(s);
    // signal, no glue key) until it is let go and the keyboard has been quiet KeyboardQuietMs.
    bool kbRecent   = RealKeyWithin((DWORD)c.keyQuietMs, now);
    // time) keeps the pad silent too: no coming back, no wake, no signal while it is down.
    bool held       = PersonHolds();
    if (realPress || realKey || (held && g_mode == MODE_CONTROLLER)) {
        if (!g_kbQuiet) Log_Write("Keyboard priority: %s: the pad stays silent until it is let go",
                                  realKey ? "a real key" : realPress ? "a mouse click" : "a real key or button is held");
        g_kbQuiet = true;
    }
    if (g_kbQuiet && !padActive && !kbRecent && !held) {
        g_kbQuiet = false;
        if (c.logButtons) Log_Write("Keyboard priority over: pad at rest, keyboard quiet, nothing held");
    }

    // out (F7 + F6, after the pause in typing): the add-on may have been woken by that key
    if (!g_enabled) { if (g_modeOwed && g_mode == MODE_DESKTOP && !g_glue) PayOwed(c, now); g_prev = s.buttons; return; }

    // controller mode silently: the add-on is gone, so no signal is sent.
    bool glue = glueNow;
    if (glue != g_glue) {
        g_glue = glue;
        if (glue && g_mode == MODE_CONTROLLER) {
            ReleaseControllerState(false);
            g_mode = MODE_DESKTOP;
            g_pointerMode = false;
            Log_Write("MODE desktop (glue keys: no add-on signals)");
        }
        // A Back / Start already held when the mode changes does nothing on release.
        if (s.buttons & (PAD_BACK | PAD_START)) g_chordUsed = true;
        g_glueStartAt = 0;
        g_glueChordAt = 0;
        g_glueStartLong = false;
        g_announcedAt = 0;
        if (!glue) UpdateGlueNudge(s, c, focused, false);
    }
    if (glue) {
        if (!g_kbQuiet && !kbRecent && !held) UpdateGlueKeys(s, c);
        UpdateGlueNudge(s, c, focused, glue);
        g_prev = s.buttons;
        return;
    }

    // for the pad to rest: wedge / mode signals went on while a person typed). A mouse move alone still
    // waits for the pad to rest. Nothing is typed by the switch: the add-on is told later (PayOwed).
    if (held && padActive && g_mode == MODE_DESKTOP && !g_heldLogged) {
        g_heldLogged = true;
        Log_Write("Pad not woken: a real key or mouse button is held (it wakes once nothing is held)");
    }
    if (!held) g_heldLogged = false;
    if (g_mode == MODE_CONTROLLER && (realPress || realKey || held || (realMove && !padActive)))
        SetMode(MODE_DESKTOP, realKey ? "keyboard" : realPress ? "mouse button" : held ? "a key or button held" : "mouse moved", true);
    else if (g_mode == MODE_DESKTOP && padActive && !g_kbQuiet && !kbRecent && !held) {
        SetMode(MODE_CONTROLLER, "pad input");
        // they were before this press, so its press edge is still seen when the settle ends.
        if (c.wakeSettleMs > 0) {
            DWORD t = GetTickCount() + (DWORD)c.wakeSettleMs;
            g_wakeUntil = t ? t : 1;
            g_wakeBase = g_prev;
            g_wakeLatched = 0;
        }
    }
    if (Cut()) { CutUpdate("waking"); g_prev = s.buttons; return; }
    PayOwed(c, now);
    if (Cut()) { CutUpdate("telling the add-on"); g_prev = s.buttons; return; }

    if (g_mode != MODE_CONTROLLER) { g_prev = s.buttons; return; }

    // are remembered. When it ends, a press made and let go meanwhile still counts:
    // it is pressed now and released at the next poll.
    ControllerState cs = s;
    if (g_wakeUntil) {
        g_wakeLatched |= (uint16_t)(s.buttons & ~g_wakeBase);
        g_wakeBase &= s.buttons;   // a button held from before and let go: no edge later either
        if ((LONG)(GetTickCount() - g_wakeUntil) < 0) return;   // g_prev left as it was
        g_wakeUntil = 0;
        cs.buttons = (uint16_t)(s.buttons | g_wakeLatched);
        if (g_wakeLatched && c.logButtons)
            Log_Write("MODE controller: first press kept (0x%04X), sent after %d ms", g_wakeLatched, c.wakeSettleMs);
        g_wakeLatched = 0;
    }
    PayOwed(c, GetTickCount());
    if (Cut()) { CutUpdate("owed resets"); g_prev = cs.buttons; return; }
    if (g_reannounce && PadActive(cs)) {
        g_reannounce = false;
        if (!SendMode()) { if (Cut()) CutUpdate("re-announcing"); g_prev = cs.buttons; return; }
        Log_Write("MODE controller: re-announced after our own Enter / Esc (an edit box it closed may have taken the wake)");
    }

    // Camera look just switched back on (a window closed): WoW froze its pointer
    // wherever the menu left it. Pause camera look (peek), park the pointer at
    // the crosshair, so the crosshair re-centres. Only while the stick rests.
    {
        CURSORINFO ci = {};
        ci.cbSize = sizeof(ci);
        bool noCursor = GetCursorInfo(&ci) && ci.hCursor == nullptr && !CursorHide_IsOn() && PointerAtCentre();
        if (noCursor && !g_prevNoCursor && !g_camActive && !g_pointerMode && c.peekDelayMs > 0) {
            CursorHide_Set(true);      // hide first so the hand never shows
            Sleep(20);
            Signal_Tap(SIG_CAM_IDLE);
            Sleep(60);                 // let the game stop camera look
            ParkPointer(c);
            if (c.logButtons) Log_Write("Crosshair: camera resumed, re-centred");   // debug aid
        }
        g_prevNoCursor = noCursor;
    }

    // Motion already sent during the last tick's tap waits isn't sent twice.
    double handled = g_handled;
    g_handled = 0;
    double pdt = dt - handled;
    if (pdt < 0) pdt = 0;
    g_waitS = &cs; g_waitC = &c;
    // gate already refuses every new press from then on; releases still go out); the pad goes silent at once.
    const char* cutAt = nullptr;
    if (Cut()) cutAt = "camera";
    if (!cutAt) { UpdateMovement(cs, c);  if (Cut()) cutAt = "movement"; }
    if (!cutAt) { UpdateTriggers(cs, c);  if (Cut()) cutAt = "triggers"; }
    if (!cutAt) { UpdateButtons(cs, c);   if (Cut()) cutAt = "buttons"; }
    if (!cutAt) { UpdatePointer(cs, c, pdt); if (Cut()) cutAt = "sticks"; }
    g_waitS = nullptr; g_waitC = nullptr;
    g_prev = cs.buttons;
    if (cutAt) CutUpdate(cutAt);
}
} // namespace
