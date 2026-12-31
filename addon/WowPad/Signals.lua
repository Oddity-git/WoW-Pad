-- Signals.lua - the key the wowpad DLL presses for each signal, plus the slot
-- and set names shared by the other files.
-- MUST match kSignals in src/signals.cpp (scripts/check_signals.py verifies).
-- Order here mirrors the C enum.

WowPad = WowPad or {}

WowPad.SIGNAL_KEYS = {
  -- a page key (F6 = page A, F7 = page B, both = page AB) that the header binds under that page in both modes (Core.lua).
  -- src/signals.h says why each key is harmless. F11 / F12 and Insert / Delete / Home / End are never sent any more.
  { "DPAD_UP",      "NUMPAD8" },
  { "DPAD_DOWN",    "NUMPAD2" },
  { "DPAD_LEFT",    "NUMPAD4" },
  { "DPAD_RIGHT",   "NUMPAD6" },
  { "A",            "NUMPAD1" },
  { "B",            "NUMPAD3" },
  { "X",            "NUMPAD7" },
  { "Y",            "NUMPAD9" },
  { "LT_ON",        "F6+F9" },
  { "LT_OFF",       "F6+F11" },
  { "RT_ON",        "F6+F12" },
  { "RT_OFF",       "F6+NUMPAD0" },
  { "INTERACT",     "F6+NUMPAD5" },
  { "L3",           "F6+NUMPADDIVIDE" },
  { "CAM_ACTIVE",   "F6+F8" },
  { "LB",           "F6+F1" },
  { "RB",           "F6+F2" },
  { "ZOOM_ON",      "F6+F3" },
  { "ZOOM_OFF",     "F6+F4" },
  { "CAM_IDLE",     "F6+F5" },
  { "START",        "F7+F1" },
  { "BACK_TAP",     "F7+F2" },
  { "BACK_HOLD",    "F7+F3" },
  { "NAV_UP",       "NONE" },
  { "NAV_DOWN",     "NONE" },
  { "NAV_LEFT",     "NONE" },
  { "NAV_RIGHT",    "NONE" },
  { "NAV_CONFIRM",  "NONE" },
  { "NAV_BACK",     "NONE" },
  { "MODE_CONTROLLER", "F6" },
  { "MODE_DESKTOP", "F7+F6" },
  { "POINTER_ON",   "F7+F8" },
  { "POINTER_OFF",  "F7+F9" },
  { "WALK_TOGGLE",  "F6+F7+NUMPAD0" },
  { "LB_FLICK_DOWN", "F7+F11" },
  { "LB_FLICK_UP",  "F7+F12" },
  { "RB_FLICK_DOWN", "F7+NUMPAD0" },
  { "RB_FLICK_UP",  "F7+NUMPAD5" },
  { "RING_DIR_0",   "F6+F7+F1" },
  { "RING_DIR_1",   "F6+F7+F2" },
  { "RING_DIR_2",   "F6+F7+F3" },
  { "RING_DIR_3",   "F6+F7+F4" },
  { "RING_DIR_4",   "F6+F7+F5" },
  { "RING_DIR_5",   "F6+F7+F8" },
  { "RING_DIR_6",   "F6+F7+F9" },
  { "RING_DIR_7",   "F6+F7+F11" },
  { "RING_DIR_8",   "F6+F7+F12" },
  { "MOVE_FORWARD", "NUMPADMULTIPLY" },
  { "MOVE_BACK",    "NUMPADDECIMAL" },
  { "MOVE_LEFT",    "NUMPADMINUS" },
  { "MOVE_RIGHT",   "NUMPADPLUS" },
  { "PAD_ENTER",    "F6+F7+NUMPAD5" },
  { "HOLD_FIRE",    "F7+F4" },
  { "WHEEL_CLOSE",  "F7+F5" },
  { "PAD_ENTER_GO", "F6+F7+ENTER" },
  { "RING_USE",     "F6+F7+NUMPADDIVIDE" },
}

-- Signal name -> key, e.g. WowPad.KEY.LB.
WowPad.KEY = {}
for _, e in ipairs(WowPad.SIGNAL_KEYS) do WowPad.KEY[e[1]] = e[2] end

-- Shift combos are PAGED: a page key held, one data key tapped, the page key let go.
-- DLL's F12 opened the player's backpack). Both are bound by the header in BOTH modes (no default binding on this client).
-- Data keys: F1-F5, F8, F9, F11, F12 (no character, no edit-box function) and NUMPAD0, NUMPAD5, NUMPADDIVIDE (their character
-- is dropped by the DLL at the game window). F10 is never used (the Windows menu key). "Desktop", the correction the DLL sends
-- when the add-on's mode is in doubt, is F7 held + F6 tapped: no default binding on either key (with page B held the header
-- binds F6 to "desktop"; a page B the add-on did not hear leaves F6 the wake, WowPad's own).
WowPad.PAGE_KEYS = { "F6", "F7" }          -- page A, page B
-- key -> page (1 A, 2 B, 3 AB), data key; nil, key for an unpaged key; nil for "NONE"
function WowPad.Paged(key)
  if key == "NONE" then return nil end
  local a, b = key:find("F6+", 1, true) == 1, key:find("F7+", 1, true) ~= nil
  if not (a or b) then return nil, key end
  return (a and 1 or 0) + (b and 2 or 0), key:match("%+([^+]+)$")
end
WowPad.PAGE_INDEX = {}                     -- "page:data" -> signal name
for _, e in ipairs(WowPad.SIGNAL_KEYS) do
  local pg, data = WowPad.Paged(e[2])
  if pg then WowPad.PAGE_INDEX[pg .. ":" .. data] = e[1] end
end
-- movement keys) and the two page keys; in desktop mode the unpaged ones wake controller mode (a wake the add-on did not hear:
-- the first pad key it hears switches it). DATA_KEYS: every data key of a page (bound under a page; with no page, in
-- controller mode, they do nothing, so a page that came late never reaches the player's key).
WowPad.WAKE_KEY = "F6"
WowPad.OWN_KEYS, WowPad.DATA_KEYS = {}, {}
do
  local own, data = {}, {}
  for _, e in ipairs(WowPad.SIGNAL_KEYS) do
    local pg, key = WowPad.Paged(e[2])
    -- (F6 is also page B's data key for "desktop": a page key, never in DATA_KEYS)
    -- DATA_KEYS, whose keys the header binds to WowPadNoop in controller mode with no page. A plain Enter is the player's: it opens the chat box)
    if pg then if key ~= "F6" and key ~= "F7" and key ~= "ENTER" then data[key] = true end
    elseif key and key ~= "NONE" and key ~= WowPad.WAKE_KEY then own[key] = true end
  end
  for k in pairs(own) do WowPad.OWN_KEYS[#WowPad.OWN_KEYS + 1] = k end
  for k in pairs(data) do WowPad.DATA_KEYS[#WowPad.DATA_KEYS + 1] = k end
  table.sort(WowPad.OWN_KEYS); table.sort(WowPad.DATA_KEYS)
end

-- The 8 slot buttons, in the order the secure header uses (1..8).
WowPad.SLOT_SIGNALS = { "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT", "A", "B", "X", "Y" }
WowPad.SLOT_LABELS  = { "D-pad Up", "D-pad Down", "D-pad Left", "D-pad Right", "A", "B", "X", "Y" }
WowPad.SET_NAMES    = { [0] = "Default", [1] = "Left (LT)", [2] = "Right (RT)", [3] = "Bottom (LT+RT)" }
