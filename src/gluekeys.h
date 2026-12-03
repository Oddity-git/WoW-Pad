// select screens ("glue" screens: no add-on runs there).
//
// While glue keys are on, the mapper sends no add-on signals and no movement keys,
// only plain keys those screens understand: A / Start = Enter, B = Esc,
// D-pad = arrow keys, Back = Tab (see mapper.cpp UpdateGlueKeys).
//
// How the DLL tells glue from world, without reading game memory (a thread, every
// 0.5 s; each sign has a time, and the newest sign wins):
//   ON   at DLL start (a new game process always opens at the login screen).
//   OFF  add-on heartbeat: the WowPad add-on shows its blank cursor for 0.15 s twice
//        after every loading screen (PLAYER_ENTERING_WORLD); the DLL already watches
//        every cursor the game sets (cursorhide.cpp).        [Glue] Heartbeat=1
//   OFF  Logs\FrameXML.log last-write time changes (the world UI loaded).
//   ON   Logs\GlueXML.log last-write time changes (the glue UI loaded again).
//   ON   WowPad's SavedVariables file was written (logout OR /reload) and no world
//        sign newer than that write came within [Glue] LogoutWaitMs (default 20 s).
//        A /reload brings FrameXML.log and the heartbeat back, so it stays off.
//   OFF  by hand: LB + RB + Start held together 3 s on the pad while glue keys are
// No sign at all: glue keys stay on (safe default: nothing harmful is typed).
// [Glue] Enabled=0: never on (WowPad 1.4.0 behaviour).
#pragma once
#include <windows.h>

void GlueKeys_Start();                    // after Config_Load and AddonSettings_Start
bool GlueKeys_IsOn();                     // cheap, any thread
void GlueKeys_ForceOff(const char* why);  // from the mapper (LB + RB + Start held)

// (tmp/build2k/glue). kind: GLUE_EV_WORLD / GLUE_EV_GLUE / GLUE_EV_SAVED; tick on GetTickCount.
enum { GLUE_EV_WORLD = 0, GLUE_EV_GLUE = 1, GLUE_EV_SAVED = 2 };
struct GlueEvent { DWORD tick; int kind; const char* why; };
struct GlueState { DWORD lastTick; bool pending; DWORD pendingAt; bool hasWorld; DWORD lastWorld; };
void GlueKeys_Step(GlueState& st, GlueEvent* ev, int n, DWORD now, int logoutWaitMs);
void GlueKeys_TestInit(bool on);
