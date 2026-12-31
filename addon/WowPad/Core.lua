-- Core.lua - signal bindings, action-set switching, controller/desktop mode,
-- mouselook, open-window detection, events and the /wp slash command.
--
-- How it fits together:
--  * The DLL presses signal keys (Signals.lua). Mode and pointer keys are bound
--    all the time; everything else is bound ONLY in controller mode, by a
--    secure header, so your keyboard numpad is untouched in desktop mode.
--    modes (Signals.lua OWN_KEYS / DATA_KEYS, src/signals.h): the page keys F6 / F7,
--    the slot and movement keys (desktop mode: they wake controller mode), and the
--    data keys under a held page. No key of the DLL's is the player's in desktop
--    mode; the keys it never sends (the rest of the keyboard) are untouched.
--  * The secure header re-points the 8 slot keys (D-pad + ABXY) whenever the
--    mode or trigger state changes. That runs in restricted code, so it works
--    in combat (verified approach: own protected frames, no frame refs to
--    ordinary UI windows).
--  * Insecure code only does display and mouselook. Mouselook on = camera on
--    the right stick; off when a window needs the pointer.
--  * Menu context (window open, out of combat): the header points D-pad at
--    Nav.lua, A/X/B at secure click buttons, LB/RB at window focus/pages.
--    PLAYER_REGEN_DISABLED forces action context right before combat lockdown.

local WP = WowPad
local KEY = WP.KEY
WP.mode, WP.set, WP.pointer = "desktop", -1, false
-- safety decision). Only WP.SetPointer (below, by the insecure pointer buttons) writes it; WP.pointer above is the behaviour flag
-- (true only when "on"). At load nothing is known: UNCONFIRMED until PLAYER_LOGIN reads the pad record (Nav.lua).
WP.pointerState, WP.pointerWhy = "unconfirmed", "load"
-- a fight: it runs when the fight ends), "building" (started, not finished: an error left it so), "ready". Every key of the DLL
-- reaches Lua through the header's bindings, so until "ready" none is heard: OFF cannot be known (WP.SetPointer, below).
WP.secure = nil
WP.setupHooks = {}   -- module secure setup, run out of combat by SetupSecure
WP.modeHooks = {}
WP.overlays = {}     -- our own windows (radial, target menu, info): count as open windows

local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99WowPad|r: " .. tostring(msg)) end
WP.Print = Print

---------------------------------------------------------------------------
-- What each slot does per set: returns kind, target. kind "B" = binding
-- command, "C" = click a button by name.
---------------------------------------------------------------------------
local function SlotAction(set, i)
  -- The utility ring's button (Options > Bars), on any assignable slot.
  if WowPadDB and tonumber(WowPadDB.wpRingSlot) == set * 10 + i then return "C", "WowPadRingKey" end
  if set == 0 then
    if i == 5 then return "B", "JUMP" end            -- A
    if i == 6 then return "C", "WowPadBackButton" end -- B (no window open): clear target
    if i == 7 then                                    -- X (interact is sent alongside)
      -- (stock 3.3.5 Bindings.xml: InteractUnit("mouseover") or InteractUnit("target")):
      -- talks to NPCs, loots a corpse, attacks a hostile. No client patch needed.
      if WP.UseInteractBinding() then return "B", "INTERACTMOUSEOVER" end
      if WowPadDB and WowPadDB.xAttack == false then return "C", "WowPadNoop" end
      return "B", "STARTATTACK"
    end
    if i == 8 then return "C", "WowPadUnitMenu" end   -- Y
  end
  return "C", ("WowPadSlot%d_%d"):format(set, i)
end

-- Bound only in controller mode, independent of set.
local STATIC = {
  { "LT_ON",       "C", "WowPadTrigLOn" },
  { "LT_OFF",      "C", "WowPadTrigLOff" },
  { "RT_ON",       "C", "WowPadTrigROn" },
  { "RT_OFF",      "C", "WowPadTrigROff" },
  { "INTERACT",    "C", "WowPadNoInteract" },   -- replaced by your F binding (RefreshInteract)
  { "L3",          "B", "TOGGLEAUTORUN" },
  { "CAM_ACTIVE",  "C", "WowPadCamActive" },
  { "CAM_IDLE",    "C", "WowPadCamIdle" },
  { "ZOOM_ON",     "C", "WowPadZoomOn" },
  { "ZOOM_OFF",    "C", "WowPadZoomOff" },
  { "LB",          "B", "TARGETNEARESTFRIEND" },
  { "RB",          "B", "TARGETNEARESTENEMY" },
  { "START",       "C", "WowPadStart" },
  { "BACK_TAP",    "B", "TOGGLEWORLDMAP" },
  { "BACK_HOLD",   "B", "OPENALLBAGS" },
  -- Bumper held + right stick flick: the friendly bumper cycles your party
  -- (RefreshInteract points these at the party buttons, following the LB/RB swap).
  { "LB_FLICK_DOWN", "C", "WowPadNoop" },
  { "LB_FLICK_UP",   "C", "WowPadNoop" },
  { "RB_FLICK_DOWN", "C", "WowPadNoop" },
  { "RB_FLICK_UP",   "C", "WowPadNoop" },
  -- Utility ring held: which wedge the right stick points at (header attribute "ringdir").
  { "RING_DIR_0",    "C", "WowPadRingDir0" },
  { "RING_DIR_1",    "C", "WowPadRingDir1" },
  { "RING_DIR_2",    "C", "WowPadRingDir2" },
  { "RING_DIR_3",    "C", "WowPadRingDir3" },
  { "RING_DIR_4",    "C", "WowPadRingDir4" },
  { "RING_DIR_5",    "C", "WowPadRingDir5" },
  { "RING_DIR_6",    "C", "WowPadRingDir6" },
  { "RING_DIR_7",    "C", "WowPadRingDir7" },
  { "RING_DIR_8",    "C", "WowPadRingDir8" },
  -- of the ring button; WowPadRingUse (WP.SetupRingKey) uses the wedge chosen. The ring key's key-up only closes the ring.
  { "RING_USE",      "C", "WowPadRingUse" },
  -- only in controller mode, so they don't depend on the player's own key bindings.
  { "MOVE_FORWARD",  "B", "MOVEFORWARD" },
  { "MOVE_BACK",     "B", "MOVEBACKWARD" },
  { "MOVE_LEFT",     "B", "STRAFELEFT" },
  { "MOVE_RIGHT",    "B", "STRAFERIGHT" },
  { "PAD_ENTER",     "C", "WowPadPadEnterArm" },
  -- to Nav's hold-fire button instead (below), which pays for the hold A / X armed on that press
  { "HOLD_FIRE",     "C", "WowPadNoop" },
  -- WowPadWheelClose hides it if it is shown (page B F5, controller mode; desktop mode: WowPadNoop like every data key)
  { "WHEEL_CLOSE",   "C", "WowPadWheelClose" },
  -- mode the header binds only "desktop" under page B (kdesk)
  { "MODE_DESKTOP",  "C", "WowPadModeDesk" },
  { "POINTER_ON",    "C", "WowPadPointerOn" },
  { "POINTER_OFF",   "C", "WowPadPointerOff" },
  { "WALK_TOGGLE",   "B", "TOGGLERUN" },
}

WP.STATIC, WP.SlotAction = STATIC, SlotAction

-- A plain (insecure) named button that runs fn on key down.
local function InsecureButton(name, fn)
  local b = CreateFrame("Button", name, UIParent)
  b:RegisterForClicks("AnyDown")
  b:SetScript("OnClick", fn)
  return b
end

---------------------------------------------------------------------------
-- Secure setup (must run out of combat)
---------------------------------------------------------------------------
local header
local function SetupSecure()
  if header then return true end
  if InCombatLockdown() then
    -- pointer on / off, its desktop) reach nothing until the fight ends. The pointer state is UNCONFIRMED until then and after,
    -- until a DLL signal or a typed character heard once the setup is done (WP.SetPointer turns OFF into UNCONFIRMED meanwhile).
    WP.secure = "pending"
    if WP.pointerState ~= "on" and WP.SetPointer then WP.SetPointer("unconfirmed", "the secure setup waits for the end of the fight") end
    return false
  end
  WP.secure = "building"

  -- The slot buttons (WowPadSlot<set>_<i>) are created by ActionBar.lua.
  -- B with nothing open: clear target.
  local back = CreateFrame("Button", "WowPadBackButton", UIParent, "SecureActionButtonTemplate")
  back:RegisterForClicks("AnyDown")
  back:SetAttribute("type", "macro")
  back:SetAttribute("macrotext", "/cleartarget")

  -- nothing under the crosshair and no target, target the nearest enemy, so the
  -- X binding (INTERACTMOUSEOVER) then attacks it. Never casts anything.
  local prep = CreateFrame("Button", "WowPadInteractPrep", UIParent, "SecureActionButtonTemplate")
  prep:RegisterForClicks("AnyDown")
  prep:SetAttribute("type", "macro")
  prep:SetAttribute("macrotext", "/stopmacro [@mouseover,exists]\n/targetenemy [noexists]")

  -- Record a deliberate hostile bumper only after its secure target action.
  local enemy = CreateFrame("Button", "WowPadProximityEnemy", UIParent, "SecureActionButtonTemplate")
  enemy:RegisterForClicks("AnyDown")
  enemy:SetAttribute("type", "macro")
  enemy:SetAttribute("macrotext", "/targetenemy")
  enemy:HookScript("PostClick", function(_, _, down)
    if down ~= false and WP.RecordProximityEnemy then WP.RecordProximityEnemy() end
  end)

  -- Healer mode (hold the ally bumper, flick the right stick): secure
  -- target buttons. The wrapped snippet runs in the game's secure code (works
  -- in combat): it steps you -> party1..4, skipping empty slots, and points the
  -- button at that unit just before it targets.
  local function PartyButton(name, step)
    local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
    b:RegisterForClicks("AnyDown")
    b:SetAttribute("type", "target")
    b:SetAttribute("unit", "player")
    b:SetAttribute("step", step)
    return b
  end
  WP.partyNext = PartyButton("WowPadPartyNext", 1)
  WP.partyPrev = PartyButton("WowPadPartyPrev", -1)
  -- Healer mode: tapping the ally bumper targets the member you last cycled
  -- to (you at first), instead of the nearest friendly.
  WP.partyCur = PartyButton("WowPadPartyCurrent", 0)

  -- Header: rebinds on mode / trigger changes.
  header = CreateFrame("Frame", "WowPadHeader", UIParent, "SecureHandlerAttributeTemplate")
  header:SetAttribute("mode", "desktop")
  header:SetAttribute("lt", 0)
  header:SetAttribute("rt", 0)
  header:SetAttribute("ctx", "action")
  -- Default set with a window open (out of combat): D-pad navigates,
  -- A = click, B = back/close, X = right-click, Y = preview (tap) / compare (hold),
  -- L3 = item actions for the selected bag item.
  -- LB/RB = window focus / page.
  -- Interact is muted so X in a menu doesn't also interact with the world.
  for i, target in ipairs({ "WowPadNavUp", "WowPadNavDown", "WowPadNavLeft", "WowPadNavRight",
                            "WowPadNavA", "WowPadNavB", "WowPadNavX", "WowPadNavCompare" }) do
    header:SetAttribute("m_" .. i, target)
  end
  header:SetAttribute("mb_7", "RightButton")
  do
    local plb, klb = WP.Paged(KEY.LB)
    local prb, krb = WP.Paged(KEY.RB)
    header:SetAttribute("klb", klb); header:SetAttribute("plb", plb or 0)
    header:SetAttribute("krb", krb); header:SetAttribute("prb", prb or 0)
  end
  do
    local pint, kint = WP.Paged(KEY.INTERACT)
    local pl3, kl3 = WP.Paged(KEY.L3)
    header:SetAttribute("kint", kint); header:SetAttribute("pint", pint or 0)
    header:SetAttribute("kl3", kl3); header:SetAttribute("pl3", pl3 or 0)
  end
  do
    local php, khf = WP.Paged(KEY.HOLD_FIRE)
    header:SetAttribute("khf", khf); header:SetAttribute("phf", php or 0)
  end
  for i, sig in ipairs(WP.SLOT_SIGNALS) do header:SetAttribute("key" .. i, KEY[sig]) end
  for set = 0, 3 do
    for i = 1, 8 do
      local kind, target = SlotAction(set, i)
      header:SetAttribute(("y%d_%d"):format(set, i), kind)
      header:SetAttribute(("t%d_%d"):format(set, i), target)
    end
  end
  do
    local pge, kge = WP.Paged(KEY.PAD_ENTER_GO)
    header:SetAttribute("kenter", kge); header:SetAttribute("penterpg", pge or 0)
    header:SetAttribute("penter", 0)
  end
  header:SetAttribute("nstatic", #STATIC)
  for i, s in ipairs(STATIC) do
    local pg, key = WP.Paged(KEY[s[1]])
    header:SetAttribute("sk" .. i, key)
    header:SetAttribute("sp" .. i, pg or 0)
    header:SetAttribute("sy" .. i, s[2])
    header:SetAttribute("st" .. i, s[3])
  end
  -- they wake controller mode) and every data key of a page; "desktop" under page B (kdesk) works in desktop mode too
  header:SetAttribute("pka", WP.PAGE_KEYS[1])   -- F6: page A (its key-down also switches to controller mode)
  header:SetAttribute("pkb", WP.PAGE_KEYS[2])   -- F7: page B
  header:SetAttribute("nown", #WP.OWN_KEYS)
  for i, k in ipairs(WP.OWN_KEYS) do header:SetAttribute("own" .. i, k) end
  header:SetAttribute("ndata", #WP.DATA_KEYS)
  for i, k in ipairs(WP.DATA_KEYS) do header:SetAttribute("dk" .. i, k) end
  do
    local pdesk, kdesk = WP.Paged(KEY.MODE_DESKTOP)
    header:SetAttribute("kdesk", kdesk); header:SetAttribute("pdesk", pdesk or 0)
  end
  header:SetAttribute("pa", 0)
  header:SetAttribute("pb", 0)
  local _, mapKey = WP.Paged(KEY.BACK_TAP)
  header:SetAttribute("kmap", mapKey)
  header:SetAttribute("mapcapture", 0)
  -- are left to the player in desktop mode (no DLL at all: CONTROLLER=off, the DLL removed: a numpad key never wakes the
  -- add-on). Kept over a /reload: the last page key's time is saved (WowPadDB.dllSeenAt, GetTime() continues over a /reload),
  -- and a UI loaded less than 2 minutes after it starts with 1.
  local seen = WowPadDB and tonumber(WowPadDB.dllSeenAt)
  local age = seen and GetTime and (GetTime() - seen)
  header:SetAttribute("dll", (age and age >= 0 and age < 120) and 1 or 0)
  header:SetAttribute("_onattributechanged", [=[
    if name ~= "lt" and name ~= "rt" and name ~= "mode" and name ~= "ctx" and name ~= "refresh"
       and name ~= "editing" and name ~= "alwaysbar" and name ~= "lite" and name ~= "liteview"
       and name ~= "pa" and name ~= "pb" and name ~= "dll" and name ~= "penter"
       and name ~= "state-wpmapcombat" and name ~= "mapcapture" and name ~= "prox" then return end
    if name == "state-wpmapcombat" and value == "combat" and self:GetAttribute("prox") == 1 then
      self:SetAttribute("prox", 0)
    end
    -- Controller bar: always (default), or controller mode only; always while editing.
    local bar = self:GetFrameRef("bar")
    if bar then
      if self:GetAttribute("alwaysbar") == 1 or self:GetAttribute("mode") == "controller"
         or self:GetAttribute("editing") == 1 then bar:Show() else bar:Hide() end
    end
    -- Lite bar: only the set you're holding (else the default set, or the
    -- edit-mode tab) is shown. All four otherwise.
    do
      local lite = self:GetAttribute("lite") == 1
      local l, r = self:GetAttribute("lt") == 1, self:GetAttribute("rt") == 1
      local vs = 0
      if self:GetAttribute("mode") == "controller" and self:GetAttribute("ctx") ~= "menu" then
        if l and r then vs = 3 elseif l then vs = 1 elseif r then vs = 2 end
      end
      if vs == 0 and self:GetAttribute("editing") == 1 then vs = self:GetAttribute("liteview") or 0 end
      for s = 0, 3 do
        local c = self:GetFrameRef("c" .. s)
        if c then if (not lite) or s == vs then c:Show() else c:Hide() end end
      end
    end
    self:ClearBindings()
    -- DLL's F12 open it). F6 = page A (WowPadPageA: its key-down also switches to controller mode, so the wake, F6 alone, and
    -- every page A signal are heard whatever the mode), F7 = page B. F6 and F7 have no default binding on this client.
    local rpa, rpb = self:GetAttribute("pa") == 1, self:GetAttribute("pb") == 1
    local pg = (rpa and 1 or 0) + (rpb and 2 or 0)
    local ctrl = self:GetAttribute("mode") == "controller"
    if pg ~= self:GetAttribute("penterpg") and self:GetAttribute("penter") == 1 then self:SetAttribute("penter", 0) end
    self:SetBindingClick(true, self:GetAttribute("pka"), "WowPadPageA")
    self:SetBindingClick(true, self:GetAttribute("pkb"), "WowPadPageB")
    -- binds it (below); in controller mode also with no page (a page that came late never reaches the player's key)
    if ctrl or pg > 0 then
      for i = 1, self:GetAttribute("ndata") do self:SetBindingClick(true, self:GetAttribute("dk" .. i), "WowPadNoop") end
    end
    if not ctrl then
      -- nothing else: a wake the add-on did not hear (it went into a focused edit box) is made good by the first pad key it
      -- does hear. Under page B only "desktop" acts (the rest: nothing); page A is only ever held with controller mode.
      if self:GetAttribute("dll") == 1 then
        for i = 1, self:GetAttribute("nown") do self:SetBindingClick(true, self:GetAttribute("own" .. i), "WowPadModeCtrl") end
      end
      if pg == self:GetAttribute("pdesk") then self:SetBindingClick(true, self:GetAttribute("kdesk"), "WowPadModeDesk") end
      self:SetAttribute("set", -1)
      return
    end
    local lt = self:GetAttribute("lt") == 1
    local rt = self:GetAttribute("rt") == 1
    -- Window open (out of combat): the triggers swap windows instead of sets.
    -- Combat always switches back to "action", so they work as sets there.
    if self:GetAttribute("ctx") == "menu" then lt, rt = false, false end
    local set = 0
    if lt and rt then set = 3 elseif lt then set = 1 elseif rt then set = 2 end
    for i = 1, self:GetAttribute("nstatic") do
      local sp = self:GetAttribute("sp" .. i) or 0
      if sp == 0 or sp == pg then
        local key, kind, target = self:GetAttribute("sk" .. i), self:GetAttribute("sy" .. i), self:GetAttribute("st" .. i)
        if target == "TOGGLEWORLDMAP" and self:GetAttribute("state-wpmapcombat") ~= "combat" then
          self:SetBindingClick(true, key, "WowPadMapBack")
        elseif sp == self:GetAttribute("pint") and key == self:GetAttribute("kint") and set == 0
            and self:GetAttribute("t0_7") == "INTERACTMOUSEOVER"
            and self:GetAttribute("state-wpmapcombat") ~= "combat" then
          self:SetBindingClick(true, key, "WowPadNoop")
        elseif target == "TARGETNEARESTENEMY" and self:GetAttribute("ctx") == "action"
            and self:GetAttribute("state-wpmapcombat") ~= "combat"
            and ((sp == self:GetAttribute("plb") and key == self:GetAttribute("klb"))
              or (sp == self:GetAttribute("prb") and key == self:GetAttribute("krb"))) then
          self:SetBindingClick(true, key, "WowPadProximityEnemy")
        elseif kind == "B" then self:SetBinding(true, key, target) else self:SetBindingClick(true, key, target) end
      end
    end
    if pg == self:GetAttribute("penterpg") and self:GetAttribute("penter") == 1 then
      self:SetBindingClick(true, self:GetAttribute("kenter"), "WowPadPadEnter")
    end
    local menu = set == 0 and self:GetAttribute("ctx") == "menu"
    for i = 1, 8 do
      local key = self:GetAttribute("key" .. i)
      local kind = self:GetAttribute("y" .. set .. "_" .. i)
      local target = self:GetAttribute("t" .. set .. "_" .. i)
      local mb
      if menu and self:GetAttribute("m_" .. i) then
        kind, target, mb = "C", self:GetAttribute("m_" .. i), self:GetAttribute("mb_" .. i)
      elseif set == 0 and i == 7 and target == "INTERACTMOUSEOVER" and self:GetAttribute("state-wpmapcombat") ~= "combat" then
        if self:GetAttribute("prox") == 1 then kind, target = "B", "INTERACTTARGET"
        else kind, target = "C", "WowPadProximitySelect" end
      end
      if kind == "B" then self:SetBinding(true, key, target)
      elseif mb then self:SetBindingClick(true, key, target, mb)
      else self:SetBindingClick(true, key, target) end
    end
    if menu then
      if self:GetAttribute("plb") == pg then self:SetBindingClick(true, self:GetAttribute("klb"), "WowPadNavPrev") end
      if self:GetAttribute("prb") == pg then self:SetBindingClick(true, self:GetAttribute("krb"), "WowPadNavNext") end
      if self:GetAttribute("pint") == pg then self:SetBindingClick(true, self:GetAttribute("kint"), "WowPadNoop") end
      if self:GetAttribute("pl3") == pg then self:SetBindingClick(true, self:GetAttribute("kl3"), "WowPadNavDestroy") end -- L3 = bag item actions
      if self:GetAttribute("phf") == pg then self:SetBindingClick(true, self:GetAttribute("khf"), "WowPadNavHoldFire") end
    end
    -- If the protected map kept its keyboard grab, F7 never reaches Lua.
    -- The stock map key handler still recognizes its own toggle on F2.
    if self:GetAttribute("mapcapture") == 1 then
      self:SetBinding(true, self:GetAttribute("kmap"), "TOGGLEWORLDMAP")
    end
    self:SetAttribute("set", set)
  ]=])
  RegisterStateDriver(header, "wpmapcombat", "[combat] combat; nocombat")
  -- first pad press on (2m's F12 was bound outside the header; nothing of the header's was needed in desktop mode then)
  header:SetAttribute("refresh", 0)

  -- Small secure buttons that change header state (work in combat).
  local function StateButton(name, attr, valueLua)
    local b = CreateFrame("Button", name, UIParent, "SecureHandlerClickTemplate")
    b:RegisterForClicks("AnyDown")
    SecureHandlerSetFrameRef(b, "h", header)
    b:SetAttribute("_onclick", ('self:GetFrameRef("h"):SetAttribute("%s", %s)'):format(attr, valueLua))
    return b
  end
  for _, b in ipairs({ WP.partyNext, WP.partyPrev, WP.partyCur }) do
    SecureHandlerWrapScript(b, "OnClick", header, [=[
      local step = self:GetAttribute("step")
      local i = owner:GetAttribute("pidx") or 0
      if step == 0 then
        if i ~= 0 and not UnitExists("party" .. i) then i = 0 end   -- they left: back to you
      else
        for n = 1, 5 do
          i = (i + step) % 5
          if i == 0 or UnitExists("party" .. i) then break end
        end
      end
      owner:SetAttribute("pidx", i)
      if i == 0 then self:SetAttribute("unit", "player") else self:SetAttribute("unit", "party" .. i) end
    ]=])
  end
  StateButton("WowPadPadEnterArm", "penter", "1")
  -- (penter = 0: the header's attribute handler unbinds ENTER at once), in secure code, BEFORE the insecure overlay handler below runs (a
  -- HookScript, after the secure snippet). A physical Enter pressed while F6 + F7 are still held after this one is therefore the player's: native.
  do
    local enterBtn = StateButton("WowPadPadEnter", "penter", "0")
    enterBtn:HookScript("OnClick", function()   -- the overlay's open / send acts from here (Keyboard.lua WP.PadEnter)
      if WP.PadEnter then WP.PadEnter() end
    end)
  end
  StateButton("WowPadTrigLOn", "lt", "1")
  StateButton("WowPadTrigLOff", "lt", "0")
  StateButton("WowPadTrigROn", "rt", "1")
  StateButton("WowPadTrigROff", "rt", "0")
  -- never reach the player's key, so nothing has to be kept for it)
  local function ModeButton(name, value)
    local b = CreateFrame("Button", name, UIParent, "SecureHandlerClickTemplate")
    b:RegisterForClicks("AnyDown")
    SecureHandlerSetFrameRef(b, "h", header)
    b:SetAttribute("_onclick", ('self:GetFrameRef("h"):SetAttribute("mode", %s)'):format(value))
    return b
  end
  ModeButton("WowPadModeCtrl", '"controller"')
  local desk = ModeButton("WowPadModeDesk", '"desktop"')
  -- binding, below): the DLL has left pointer mode before it sends it. The insecure hook runs after the secure snippet.
  desk:HookScript("OnClick", function() WP.SetPointer("off", "the DLL's desktop signal") end)
  for n = 0, 8 do StateButton("WowPadRingDir" .. n, "ringdir", tostring(n)) end

  -- paged signal (no Ctrl / Alt / Shift is ever injected). Key down = page on, key up = page off (the binding's
  -- click comes on both edges); the header binds the page's data keys meanwhile (works in combat).
  -- in combat too: a secure snippet), then holds the page; page B is F7. Neither has a default binding on this client.
  local function PageButton(name, attr, wakes)
    local b = CreateFrame("Button", name, UIParent, "SecureHandlerClickTemplate")
    b:RegisterForClicks("AnyDown", "AnyUp")
    SecureHandlerSetFrameRef(b, "h", header)
    local wake = wakes and 'if down and h:GetAttribute("mode") ~= "controller" then h:SetAttribute("mode", "controller") end; ' or ""
    b:SetAttribute("_onclick", ('local h = self:GetFrameRef("h"); if down and h:GetAttribute("dll") ~= 1 then h:SetAttribute("dll", 1) end; %sh:SetAttribute("%s", down and 1 or 0)'):format(wake, attr))
    return b
  end
  PageButton("WowPadPageA", "pa", true)
  PageButton("WowPadPageB", "pb")
  -- the header binds it in controller mode only (and while the DLL's "desktop" is awaited); controller mode itself
  -- is woken by F6 alone.

  -- Display follows the header (insecure hook, read-only).
  header:HookScript("OnAttributeChanged", function(_, name, value)
    if name == "mode" then
      WP.mode = value
      if WowPadDB.debug then Print("Mode: |cffffff00" .. tostring(value) .. "|r") end
      WP.lastMode = value
      if value == "controller" then
        WP.kbDesktop = nil
        if not WP.saidReady then
          WP.saidReady = true
          DEFAULT_CHAT_FRAME:AddMessage("Controller ready. Start opens the menu; the mouse or keyboard takes over at once "
            .. "(an F-key or numpad key pressed while the pad is in use only gives the keyboard back: press it again).")
        end
      end
      for _, fn in ipairs(WP.modeHooks) do pcall(fn, value) end
    elseif name == "set" then
      WP.set = value
      if WP.Bar then WP.Bar.HighlightSet(value) end
    elseif name == "ctx" then
      WP.ctx = value
    elseif name == "pa" or name == "pb" then
      if value == 1 and WowPadDB then WowPadDB.dllSeenAt = GetTime() end
      -- mode, which only pad input starts (its "desktop" is F7 held + F6: under page B the header binds F6 to "desktop", so page
      -- A stays off). After a line typed in a fight the mode could not change (kbDesktop) and the wake changes nothing secure (the
      -- mode is still "controller"): this is the pad taking over again, in combat too (the interface: alpha only).
      if name == "pa" and value == 1 and WP.kbDesktop then WP.PadTookOver(); WP.UpdateStatus() end
      return
    elseif name == "dll" then
      return
    elseif name == "ringdir" then
      if WP.RingDirSignal then WP.RingDirSignal(value)
      elseif WP.Ring and WP.Ring.Highlight then WP.Ring.Highlight(value) end
      return
    end
    WP.UpdateStatus()
  end)
  WP.header = header
  for _, fn in ipairs(WP.setupHooks) do fn() end
  WP.secure = "ready"
  return true
end

---------------------------------------------------------------------------
-- Insecure buttons: pointer mode, no-op, interact fallback, zoom hint
---------------------------------------------------------------------------
-- Short Back arrives as F2 inside an F7 hold. Opening a fullscreen panel
-- before the secure page releases can swallow F7 up.
local mapToggle = CreateFrame("Frame")
local mapRequest
local function CancelMapToggle()
  mapRequest = nil
  mapToggle:Hide()
end
mapToggle:Hide()
mapToggle:RegisterEvent("PLAYER_REGEN_DISABLED")
mapToggle:RegisterEvent("PLAYER_LEAVING_WORLD")
mapToggle:SetScript("OnEvent", CancelMapToggle)
table.insert(WP.modeHooks, function(mode)
  if mode ~= "controller" then CancelMapToggle() end
end)
table.insert(WP.setupHooks, function()
  WowPadPageB:HookScript("OnClick", function(_, _, down)
    if not mapRequest then return end
    if down then CancelMapToggle() else mapRequest.released = true end
  end)
  if WorldMapFrame then
    WorldMapFrame:HookScript("OnShow", CancelMapToggle)
    WorldMapFrame:HookScript("OnHide", CancelMapToggle)
  end
end)
mapToggle:SetScript("OnUpdate", function()
  local request = mapRequest
  if not request then return end
  if WP.mode ~= "controller" or InCombatLockdown() or GetTime() - request.at > 1
     or WorldMapFrame ~= request.map or WorldMapFrame:IsShown() ~= request.shown then
    CancelMapToggle()
    return
  end
  if not request.released or header:GetAttribute("pa") ~= 0 or header:GetAttribute("pb") ~= 0 then return end
  CancelMapToggle()
  ToggleFrame(WorldMapFrame)
end)
InsecureButton("WowPadMapBack", function()
  if mapRequest or WP.mode ~= "controller" or InCombatLockdown() or not WorldMapFrame
     or not header or header:GetAttribute("pa") ~= 0 or header:GetAttribute("pb") ~= 1 then return end
  mapRequest = { at = GetTime(), map = WorldMapFrame, shown = WorldMapFrame:IsShown() }
  mapToggle:Show()
end)

InsecureButton("WowPadPointerOn",  function() WP.SetPointer("on", "the DLL's pointer on"); WP.padRestored = nil end)
InsecureButton("WowPadPointerOff", function() WP.SetPointer("off", "the DLL's pointer off"); WP.padRestored = nil end)
-- "off" comes only from: WowPadPointerOff, WowPadModeDesk's click (the DLL's desktop signal), a typed character (Keyboard.lua's
-- OnChar) and the pad record read at PLAYER_LOGIN (Nav.lua: a record OFF carried over a /reload; a new login). Nothing else calls
-- it with "off"; no local transition calls it at all. Then the shield, the status line and the interface (the fade) follow.
-- cannot hold (an R3 then is unheard): any OFF becomes UNCONFIRMED (the pad record at PLAYER_LOGIN, a typed character).
function WP.SetPointer(state, why)
  if state ~= "on" and state ~= "off" then state = "unconfirmed" end
  if state == "off" and (WP.secure == "pending" or WP.secure == "building") then
    state, why = "unconfirmed", tostring(why) .. ", while the secure setup waits (the DLL's keys unheard)"
  end
  WP.pointerState, WP.pointerWhy = state, why
  WP.pointer = state == "on"
  if WP.UpdateStatus then WP.UpdateStatus() end
  if WP.UpdateShield then WP.UpdateShield() end
  if WP.UI and WP.UI.Update then WP.UI.Update() end
end
InsecureButton("WowPadNoop", function() end)
InsecureButton("WowPadNoInteract", function()
  Print(("Interact: nothing is bound to |cffffff00%s|r. Bind your interact addon there, or /wp interact <KEY>.")
        :format(WowPadDB.interactKey or "F"))
end)
WP.InsecureButton = InsecureButton

-- may never reach the DLL's desktop signal (the chat box takes them), so switch
-- here. In combat the secure mode can't change: stop camera look now and switch
-- when combat ends (or when the pad is used again).
function WP.ForceDesktop(focusOnly)   -- (focusOnly: Keyboard.lua's focus path; since 2z6 it changes nothing here)
  if WP.mode ~= "controller" then return end
  -- so does the add-on, at once. In a fight the secure mode stays "controller" and nothing else would clear it: the next pad
  -- wake came back with pointer mode still on here, the keyboard bars shown (the fade waits for it). The DLL announces pointer
  -- mode again (WowPadPointerOn) before it clicks with it.
  -- DLL stays in pointer mode, so the flag stays too (the fade waits in a fight: no faded bar under a pointer that can click
  -- it). It is cleared by a character typed, by the secure mode leaving controller (OnAttributeChanged) or WowPadPointerOff.
  -- unless focusOnly): a typed character sets it OFF itself (Keyboard.lua's OnChar, in any mode), the chat box's focus alone never.
  if WP.UpdateShield then WP.UpdateShield() end
  if header and not InCombatLockdown() then
    -- is WowPad's in both modes now, so there is nothing to keep)
    header:SetAttribute("mode", "desktop")
  else
    WP.kbDesktop = true
  end
end

-- (Keyboard.lua caught the mode signal there). Out of combat: controller mode now.
-- In combat the secure mode cannot change: camera look comes back at once
-- (kbDesktop cleared) and the mode switches when combat ends.
function WP.PadTookOver()
  WP.kbDesktop = nil
  if not header or WP.mode == "controller" then return end
  if InCombatLockdown() then WP.padWantsController = true
  else header:SetAttribute("mode", "controller") end
end

-- Hide "There is nothing to attack." (X = interact + start attack fires it on
-- anything that isn't hostile). Every other error message still shows.
do
  local MUTED = { ["There is nothing to attack."] = true }
  if ERR_NO_ATTACK_TARGET then MUTED[ERR_NO_ATTACK_TARGET] = true end
  local orig = UIErrorsFrame.AddMessage
  UIErrorsFrame.AddMessage = function(self, msg, ...)
    if msg and MUTED[msg] then return end
    return orig(self, msg, ...)
  end
end

-- LB+RB held: hint at the top centre that the right stick zooms.
local zoomHint = CreateFrame("Frame", "WowPadZoomHint", UIParent)
zoomHint:SetSize(360, 30)
zoomHint:SetPoint("TOP", UIParent, "TOP", 0, -60)
zoomHint:SetFrameStrata("HIGH")
zoomHint:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                       edgeFile = "Interface\\Buttons\\WHITE8X8",
                       edgeSize = 1,
                       insets = { left = 1, right = 1, top = 1, bottom = 1 } })
zoomHint:SetBackdropColor(0.071, 0.078, 0.094, 0.94)
zoomHint:SetBackdropBorderColor(0.898, 0.722, 0.294, 0.70)
local zoomText = zoomHint:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
zoomText:SetPoint("CENTER")
zoomText:SetText("|cffffd100Right stick|r  up / down to zoom the camera")
zoomHint:Hide()
InsecureButton("WowPadZoomOn",  function() zoomHint:Show() end)
InsecureButton("WowPadZoomOff", function() zoomHint:Hide() end)

---------------------------------------------------------------------------
-- Interact: follow whatever is bound to your interact key (default F).
-- Also applies the X-attack setting, the LB/RB swap and healer mode.
-- Secure attributes: out of combat only.
---------------------------------------------------------------------------
-- unbound command still counts.) Cached: the list doesn't change in a session.
local bindingKnown = {}
function WP.HasBindingCommand(cmd)
  if bindingKnown[cmd] == nil then
    bindingKnown[cmd] = false
    for i = 1, (GetNumBindings and GetNumBindings() or 0) do
      if GetBinding(i) == cmd then bindingKnown[cmd] = true; break end
    end
  end
  return bindingKnown[cmd]
end
function WP.UseInteractBinding()
  return not (WowPadDB and WowPadDB.interactMode == "key") and WP.HasBindingCommand("INTERACTMOUSEOVER")
end
function WP.IsActionBarCommand(cmd)
  if type(cmd) ~= "string" then return false end
  return cmd:find("^ACTIONBUTTON%d") or cmd:find("^MULTIACTIONBAR%d") or cmd:find("^BONUSACTIONBUTTON%d")
      or cmd:find("^SHAPESHIFTBUTTON%d") or cmd:find("^ACTIONPAGE") or cmd:find("^CLICK ") ~= nil
end

function WP.RefreshInteract() -- re-run after combat via PLAYER_REGEN_ENABLED
  if not header or InCombatLockdown() then return end
  local idx
  for i, st in ipairs(STATIC) do if st[1] == "INTERACT" then idx = i end end
  local cmd = GetBindingAction(WowPadDB.interactKey or "F")
  local kind, target = "C", "WowPadNoInteract"
  if cmd and cmd ~= "" then kind, target = "B", cmd end
  -- (on many accounts F is an action button).
  if kind == "B" and WP.IsActionBarCommand(cmd) then kind, target, cmd = "C", "WowPadNoInteract", nil end
  -- "nearest enemy if nothing" step before X (see WowPadInteractPrep).
  if WP.UseInteractBinding() then
    if WowPadDB.xAttack == false then kind, target = "C", "WowPadNoop"
    else kind, target = "C", "WowPadInteractPrep" end
    cmd = "INTERACTMOUSEOVER"
  end
  local xKind, xTarget = SlotAction(0, 7)
  -- LB/RB targeting, optionally swapped (menus keep LB = previous, RB = next).
  local swap = WowPadDB.swapBumpers == true
  local lbT = swap and "TARGETNEARESTENEMY" or "TARGETNEARESTFRIEND"
  local rbT = swap and "TARGETNEARESTFRIEND" or "TARGETNEARESTENEMY"
  local lbK, rbK = "B", "B"
  -- Healer mode: the ally bumper targets your last-cycled party member.
  local healer = WowPadDB.wpBumperFlick == true   -- off by default
  if healer then
    if swap then rbK, rbT = "C", "WowPadPartyCurrent" else lbK, lbT = "C", "WowPadPartyCurrent" end
  end
  local lbIdx, rbIdx
  local flick = {}
  for i, st in ipairs(STATIC) do
    if st[1] == "LB" then lbIdx = i elseif st[1] == "RB" then rbIdx = i end
    if st[1]:find("_FLICK_") then flick[st[1]] = i end
  end
  -- Healer mode on the ally bumper (LB, or RB when swapped); the other
  -- bumper's flicks do nothing.
  local fr = swap and "RB" or "LB"
  local flickT = {}
  for sig in pairs(flick) do
    local b = sig:sub(1, 2)
    if b == fr then flickT[sig] = sig:find("DOWN") and "WowPadPartyNext" or "WowPadPartyPrev"
    else flickT[sig] = "WowPadNoop" end
  end
  WP.interactCmd = cmd
  local changed = header:GetAttribute("sy" .. idx) ~= kind or header:GetAttribute("st" .. idx) ~= target
                  or header:GetAttribute("y0_7") ~= xKind or header:GetAttribute("t0_7") ~= xTarget
                  or header:GetAttribute("st" .. lbIdx) ~= lbT or header:GetAttribute("st" .. rbIdx) ~= rbT
                  or header:GetAttribute("sy" .. lbIdx) ~= lbK or header:GetAttribute("sy" .. rbIdx) ~= rbK
  for sig, i in pairs(flick) do
    if header:GetAttribute("st" .. i) ~= flickT[sig] then changed = true end
  end
  if not changed then return end
  header:SetAttribute("sy" .. idx, kind)
  header:SetAttribute("st" .. idx, target)
  header:SetAttribute("y0_7", xKind)
  header:SetAttribute("t0_7", xTarget)
  header:SetAttribute("st" .. lbIdx, lbT)
  header:SetAttribute("st" .. rbIdx, rbT)
  header:SetAttribute("sy" .. lbIdx, lbK)
  header:SetAttribute("sy" .. rbIdx, rbK)
  for sig, i in pairs(flick) do header:SetAttribute("st" .. i, flickT[sig]) end
  header:SetAttribute("refresh", (header:GetAttribute("refresh") or 0) + 1) -- rebind now
end

---------------------------------------------------------------------------
-- Open-window detection (drives mouselook and the menu context)
---------------------------------------------------------------------------
-- Other addons put odd things in UISpecialFrames (Questie: an AceGUI widget
-- table, whose real frame is .frame). Returns a real frame or nil.
function WP.AsFrame(x)
  if type(x) ~= "table" then return nil end
  if type(x.GetObjectType) == "function" and type(x.IsShown) == "function" then return x end
  local f = rawget(x, "frame")
  if type(f) == "table" and type(f.GetObjectType) == "function" and type(f.IsShown) == "function" then return f end
  return nil
end

local function TutorialButtonEnabled(b)
  if not (b and b:GetObjectType() == "Button" and b:IsVisible()) then return false end
  local enabled = b:IsEnabled()
  return enabled and enabled ~= 0
end

-- Its native Okay calls the X's script by default. The movement tutorial's
-- device prompt has the only custom callbacks in the extracted NPE dialogs.
function WP.TutorialPopupButtons(f)
  if not (f and f == NPEDialog and f:IsVisible() and type(f.info) == "table") then return end
  local okay, close = f.OkayButton, f.CloseButton
  local devices = f.info.key == "POPUP_DIALOGUE_DEVICES"
  local nativeClose = close and close == NPEDialogCloseButton and close:GetParent() == f
  local safeClose = nativeClose and (devices or not f.info.onClose)
  local safeOkay = (f.info.onOkButtonClick and devices) or (not f.info.onOkButtonClick and safeClose)
  if not (safeOkay and okay and okay == NPEDialogOkayButton and okay:GetParent() == f
          and TutorialButtonEnabled(okay)) then okay = nil end
  if not (safeClose and TutorialButtonEnabled(close)) then close = nil end
  return okay, close
end

-- Pop-ups that should take menu navigation when they appear (out of combat).
function WP.PopupRoots()
  local list = {}
  local d = LFDDungeonReadyDialog
  if d and d:IsVisible() then list[#list + 1] = d end
  for i = 1, NUM_GROUP_LOOT_FRAMES or 4 do
    local f = _G["GroupLootFrame" .. i]
    if f and f:IsVisible() then list[#list + 1] = f end
  end
  return list
end

function WP.TutorialPopupRoot()
  local windows = WowPadDB and WowPadDB.windows
  if windows and windows.ignore and windows.ignore.NPEDialog then return end
  local okay, close = WP.TutorialPopupButtons(NPEDialog)
  if (okay or close) and not WP.Cloaked(NPEDialog) then return NPEDialog end
end

-- Other addons' windows that don't register with the game's panel system
-- (so GetUIPanel/UISpecialFrames don't list them) but should count as open
-- windows. DialogUI: DGossipFrame (its quest frame is a normal UI panel).
-- Immersion: ImmersionFrame (it takes over the gossip and quest windows).
-- OpenMailFrame: the letter opened from the mailbox (a window of its own).
-- Also the Esc menu and its option windows, which aren't always listed either.
WP.EXTRA_WINDOWS = { "DGossipFrame", "DQuestFrame", "ImmersionFrame", "OpenMailFrame", "GameMenuFrame", "EscapeMenu", "VideoOptionsFrame",
                     "AudioOptionsFrame", "InterfaceOptionsFrame", "KeyBindingFrame" }

-- Bag addons whose windows aren't panels or special frames either. AdiBags:
-- AdiBagsContainer<n>, numbered in the order they were first opened (bags or
-- bank). Treated like the default bags: after the other windows in priority.
WP.BAG_WINDOWS = { "AdiBagsContainer1", "AdiBagsContainer2", "AdiBagsContainer3" }

-- A window some addon keeps "open" but out of sight (New Era cloaks Blizzard's
-- profession window: alpha 0, moved off-screen, still shown). It isn't a
-- window the player can use, so WowPad ignores it.
function WP.Cloaked(f)
  if not (f and f.GetLeft and f.GetEffectiveScale) then return false end
  local a = (f.GetEffectiveAlpha and f:GetEffectiveAlpha()) or (f.GetAlpha and f:GetAlpha()) or 1
  if a < 0.05 then return true end
  local l, r, t, b = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
  if not l then return false end
  local s = f:GetEffectiveScale()
  local us = UIParent:GetEffectiveScale()
  local W, H = (UIParent:GetWidth() or 0) * us, (UIParent:GetHeight() or 0) * us
  return r * s <= 0 or t * s <= 0 or l * s >= W or b * s >= H
end
local function Open(f) return f and f ~= NPEDialog and f:IsShown() and not WP.Cloaked(f) end

---------------------------------------------------------------------------
-- Any other addon's window, found by its looks: a frame on UIParent that is
-- open, takes the mouse, is window-sized and has a close button (an X).
-- Frames already showing when you log in (meters, bars, trackers) only count
-- once they've been closed and opened again. /wp window add / ignore override
-- this per frame (saved by frame name).
---------------------------------------------------------------------------
local function WindowLists()
  WowPadDB.windows = WowPadDB.windows or { add = {}, ignore = {} }
  return WowPadDB.windows
end

local CLOSE_TEX = "ui%-panel%-minimizebutton"   -- UIPanelCloseButton's X
local function IsCloseButton(b)
  if not (b.GetObjectType and b:GetObjectType() == "Button" and b:IsShown()) then return false end
  local n = b:GetName()
  if n and (n:find("CloseButton$") or n:find("Close$")) then return true end
  local t = b.GetNormalTexture and b:GetNormalTexture()
  local path = t and t:GetTexture()
  if type(path) == "string" and path:lower():find(CLOSE_TEX) ~= nil then return true end
  local label = b.GetText and b:GetText()
  if not label then
    for _, r in ipairs({ b:GetRegions() }) do
      if r.GetObjectType and r:GetObjectType() == "FontString" and r:IsShown() then label = r:GetText(); break end
    end
  end
  label = label and label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):lower()
  return label == "x" or label == "close" or (CLOSE and label == CLOSE:lower()) or false
end
WP.IsCloseButton = IsCloseButton

-- The window's X: its CloseButton field, or a button named *Close(Button) or
-- drawn with the standard X, up to two levels down.
function WP.FindCloseButton(f, depth)
  depth = depth or 0
  local cb = rawget(f, "CloseButton") or rawget(f, "closeButton")
  if type(cb) == "table" and cb.IsShown and cb:IsShown() then return cb end
  local kids = { f:GetChildren() }
  for _, c in ipairs(kids) do
    if IsCloseButton(c) then return c end
  end
  if depth < 2 then
    for _, c in ipairs(kids) do
      if c:IsShown() then
        local b = WP.FindCloseButton(c, depth + 1)
        if b then return b end
      end
    end
  end
end

local function LooksLikeWindow(f)
  if not (f:IsVisible() and f.IsMouseEnabled and f:IsMouseEnabled()) then return false end
  local w, h = f:GetWidth(), f:GetHeight()
  if not (w and h and w >= 120 and h >= 80) or WP.Cloaked(f) then return false end
  return WP.FindCloseButton(f) ~= nil
end

local auto, lastScan, settleAt = {}, -1, nil
local hud = setmetatable({}, { __mode = "k" })   -- open since login: not a window (yet)
local function Scan()
  wipe(auto)
  local lists = WindowLists()
  local settled = settleAt and GetTime() >= settleAt
  for _, f in ipairs({ UIParent:GetChildren() }) do
    local n = f:GetName()
    if not (n and (n == "NPEDialog" or n:find("^WowPad") or lists.ignore[n] or lists.add[n])) then
      if LooksLikeWindow(f) then
        if not settled then hud[f] = true elseif not hud[f] then auto[#auto + 1] = f end
      elseif hud[f] and not f:IsVisible() then
        hud[f] = nil
      end
    end
  end
  for n in pairs(lists.add) do
    local f = n ~= "NPEDialog" and WP.AsFrame(_G[n])
    if f and f:IsVisible() and not WP.Cloaked(f) then auto[#auto + 1] = f end
  end
end
do
  local e = CreateFrame("Frame")
  e:RegisterEvent("PLAYER_ENTERING_WORLD")
  e:SetScript("OnEvent", function() settleAt = GetTime() + 3 end)
end

-- Open windows found this way (rescanned at most four times a second).
function WP.AutoWindows()
  if not WowPadDB then return auto end
  local now = GetTime()
  if now - lastScan >= 0.25 then lastScan = now; Scan() end
  return auto
end

-- The window a frame belongs to: its highest named parent below UIParent.
local function NamedWindow(f)
  local best
  while f and f ~= UIParent and f ~= WorldFrame do
    if f:GetName() then best = f end
    f = f.GetParent and f:GetParent()
  end
  return best
end

-- /wp window add | ignore | reset | list
function WP.WindowCommand(sub)
  local lists = WindowLists()
  sub = (sub or ""):lower()
  if sub == "add" or sub == "ignore" then
    local focus = GetMouseFocus()
    local f = (focus and focus ~= WorldFrame) and NamedWindow(focus)
    if not f and sub == "ignore" and WP.Nav then f = WP.Nav.root end
    if not f then
      Print(sub == "add" and "Point the mouse at the window first, then type /wp window add."
                         or "Point the mouse at it (or select something in it) first, then type /wp window ignore.")
      return
    end
    local n = f:GetName()
    if not n then Print("That frame has no name, so WowPad can't remember it."); return end
    if sub == "add" then
      lists.add[n], lists.ignore[n] = true, nil
      hud[f] = nil
      Print(("|cffffff00%s|r now counts as a window."):format(n))
    else
      lists.ignore[n], lists.add[n] = true, nil
      Print(("|cffffff00%s|r is no longer treated as a window."):format(n))
    end
    lastScan = -1
  elseif sub == "reset" then
    wipe(lists.add); wipe(lists.ignore)
    lastScan = -1
    Print("Window add / ignore lists cleared.")
  else
    local a, i = {}, {}
    for n in pairs(lists.add) do a[#a + 1] = n end
    for n in pairs(lists.ignore) do i[#i + 1] = n end
    Print("Added: " .. (#a > 0 and table.concat(a, ", ") or "none")
          .. ".  Ignored: " .. (#i > 0 and table.concat(i, ", ") or "none") .. ".")
    Print("/wp window add | ignore (mouse over the window) | reset")
  end
end

local function AnyWindowOpen()
  if WP.Bar and WP.Bar.editing then return true end
  for _, name in ipairs(WP.EXTRA_WINDOWS) do
    local f = _G[name]
    if f and f.IsShown and Open(f) then return true end
  end
  -- Out of combat only: in combat these must not take the camera away.
  if not InCombatLockdown() and (#WP.PopupRoots() > 0 or WP.TutorialPopupRoot()) then return true end
  for _, o in ipairs(WP.overlays) do
    if o:IsShown() then return true end
  end
  for _, side in ipairs({ "left", "center", "right", "doublewide", "fullscreen" }) do
    local p = GetUIPanel and GetUIPanel(side)
    if p and p ~= NPEDialog and not WP.Cloaked(p) then return true end
  end
  for i = 1, NUM_CONTAINER_FRAMES or 13 do
    local f = _G["ContainerFrame" .. i]
    if f and f:IsShown() then return true end
  end
  for _, name in ipairs(WP.BAG_WINDOWS) do
    if Open(_G[name]) then return true end
  end
  for _, f in ipairs(WP.AutoWindows()) do
    if Open(f) then return true end
  end
  for _, name in ipairs(UISpecialFrames) do
    local f = WP.AsFrame(_G[name])
    if Open(f) then return true end
  end
  for i = 1, STATICPOPUP_NUMDIALOGS or 4 do
    local f = _G["StaticPopup" .. i]
    if f and f:IsShown() then return true end
  end
  if (LootFrame and LootFrame:IsShown()) or (WorldMapFrame and WorldMapFrame:IsShown())
     or (DropDownList1 and DropDownList1:IsShown()) then return true end
  if ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() then return true end
  if ChatFrameEditBox and ChatFrameEditBox:IsShown() then return true end
  if GetCursorInfo() then return true end -- holding an item/spell
  return false
end
WP.AnyWindowOpen = AnyWindowOpen

---------------------------------------------------------------------------
-- Utility ring key: bound to the ring's bar slot. Key down shows the ring;
-- key-up USES NOTHING (3l-3o: it copied the chosen wedge's action onto itself
-- and fired it, so a cleanup's key-up, sent while the pad button was still
-- held, at a physical key's takeover, a focus loss or an unplug, used the
-- item). The wedge is used by WowPadRingUse below, which the DLL clicks ONLY
-- at the pad's own release of the ring button (RING_USE, page AB), just
-- before that key-up. All in the game's secure code, so it works in combat.
-- Centre = cancel.
---------------------------------------------------------------------------
function WP.SetupRingKey()
  if _G.WowPadRingKey or InCombatLockdown() then return end
  local k = CreateFrame("Button", "WowPadRingKey", UIParent, "SecureActionButtonTemplate")
  k:RegisterForClicks("AnyDown", "AnyUp")
  SecureHandlerWrapScript(k, "OnClick", header, [=[
    local ring = owner:GetFrameRef("ringframe")
    if down then
      owner:SetAttribute("ringdir", 0)
      -- header rebound the slot key since, a set or window change, this key may never get its key-up and the flag would be stale)
      if ring then
        ring:SetAttribute("open", 1); ring:SetAttribute("openset", owner:GetAttribute("set")); ring:SetAttribute("openctx", owner:GetAttribute("ctx"))
        ring:Show()
      end
      return false
    end
    if ring then ring:Hide(); ring:SetAttribute("open", 0) end
    owner:SetAttribute("ringdir", 0)
    return false
  ]=])
  -- second click before the next key-down uses nothing). It acts only on a ring the ring KEY opened and has not closed (the ring frame's
  -- "open"): the DLL taps RING_USE at its own release of the ring button even when the add-on had bound that slot key to something else
  -- (a window open: Nav's buttons), and the DLL's wedge signals still set ringdir then: no ring shown = nothing used. No wedge: nothing.
  local u = CreateFrame("Button", "WowPadRingUse", UIParent, "SecureActionButtonTemplate")
  u:RegisterForClicks("AnyDown")
  SecureHandlerWrapScript(u, "OnClick", header, [=[
    local d = owner:GetAttribute("ringdir") or 0
    owner:SetAttribute("ringdir", 0)
    local ring = owner:GetFrameRef("ringframe")
    if not ring or ring:GetAttribute("open") ~= 1 then return false end
    ring:SetAttribute("open", 0)
    if ring:GetAttribute("openset") ~= owner:GetAttribute("set") or ring:GetAttribute("openctx") ~= owner:GetAttribute("ctx") then ring:Hide(); return false end
    ring:Hide()
    if d == 0 then return false end
    local w = owner:GetFrameRef("rw" .. d)
    if not w then return false end
    self:SetAttribute("type", w:GetAttribute("type"))
    self:SetAttribute("spell", w:GetAttribute("spell"))
    self:SetAttribute("item", w:GetAttribute("item"))
    self:SetAttribute("macro", w:GetAttribute("macro"))
    self:SetAttribute("macrotext", w:GetAttribute("macrotext"))
    if not self:GetAttribute("type") then return false end
  ]=])
end

---------------------------------------------------------------------------
-- Mouselook: on in controller mode unless something needs the pointer.
-- Also crosshair peek and the ground-targeting hint.
---------------------------------------------------------------------------
local weStarted, mlElapsed = false, 0

-- Crosshair peek: WoW ignores what's under the pointer during camera look, so
-- when the right stick rests (CAM_IDLE from the DLL) camera look pauses and
-- WoW sees the unit under the crosshair. CAM_ACTIVE arrives before the first
-- stick motion and turns camera look straight back on. /wp peek toggles.
WP.peeking = false
local function CameraWanted()
  return WP.mode == "controller" and not WP.kbDesktop and not WP.pointer and not AnyWindowOpen()
end
-- While peeking the cursor is an invisible image, so WoW's hand/sword icons
-- don't show on the crosshair (tooltips and mouseover still work).
local BLANK_CURSOR = "Interface\\AddOns\\WowPad\\Textures\\blank"
-- Ground-targeted spells (Blizzard, Flare, ...): while one waits for its
-- location, WowPad leaves the game's own cursor alone (the DLL recognises it)
-- and shows a hint; A or the same button places the spell, B cancels. With a
-- window open the addon blanks the cursor instead, so the DLL leaves A alone.
WP.groundTargeting = false
local function PeekCursor() return BLANK_CURSOR end
WP.PeekCursor = PeekCursor
function WP.EndPeek()
  if not WP.peeking then return end
  WP.peeking = false
  -- While aiming, leave the game's cast cursor alone (a reset would flash the
  -- normal pointer, which tells the DLL aiming is over).
  if not (SpellIsTargeting and SpellIsTargeting()) then ResetCursor() end
end
-- Hint under the crosshair while a ground spell waits.
local gtHint = CreateFrame("Frame", "WowPadGroundHint", UIParent)
gtHint:SetSize(10, 10)
gtHint:SetPoint("CENTER", 0, -90)
-- Sits just above the cast bar (wherever your UI put it); if the bar is hidden
-- away by another addon, under the crosshair instead.
local function PlaceHint()
  gtHint:ClearAllPoints()
  local bar = CastingBarFrame
  -- (Not WP.Cloaked: the cast bar fades itself to alpha 0 after every cast.)
  local l, b = bar and bar.GetLeft and bar:GetLeft(), bar and bar.GetBottom and bar:GetBottom()
  local onScreen = l and b and l * bar:GetEffectiveScale() < UIParent:GetWidth() * UIParent:GetEffectiveScale()
                   and b * bar:GetEffectiveScale() < UIParent:GetHeight() * UIParent:GetEffectiveScale()
                   and bar:GetRight() > 0 and bar:GetTop() > 0
  if onScreen then
    gtHint:SetPoint("BOTTOM", bar, "TOP", 0, 12)
  else
    gtHint:SetPoint("CENTER", 0, -90)
  end
end
gtHint:SetFrameStrata("HIGH")
gtHint:Hide()
local gtText = WP.NewKeyLine(gtHint, "GameFontHighlight", 20)   -- icons level with the words
gtText:SetPoint("CENTER")
gtText:SetParts({ { key = "A", text = "or same button: Place" }, { key = "B", text = "Cancel" } }, 14)
-- Called from the mouselook update loop below (every 0.05 s).
local reblank
function WP.GroundTargetTick()
  -- Only in the world (no window open, no pointer mode): in menus the buttons navigate.
  local aiming = SpellIsTargeting and SpellIsTargeting()
  local t = aiming and CameraWanted() and true or false
  -- Aiming with a window open (an enchant scroll from the bags): keep setting
  -- the blank cursor; the DLL reads that as "menu: A still navigates".
  if aiming and not t and WP.mode == "controller" and not WP.pointer then SetCursor(BLANK_CURSOR) end
  if t then
    WP.groundTargeting = true
    if not gtHint:IsShown() then PlaceHint(); gtHint:Show() end
  elseif WP.groundTargeting then
    WP.groundTargeting = false
    gtHint:Hide()
  end
  -- Aiming just ended: show the normal pointer first (that's how the DLL
  -- learns it's over), then blank it again on the next update if peeking.
  if aiming then
    reblank = 1
  elseif reblank == 1 then
    ResetCursor()
    reblank = 2
  elseif reblank == 2 then
    reblank = nil
    if WP.peeking then SetCursor(BLANK_CURSOR) end
  end
end
InsecureButton("WowPadCamIdle", function()
  -- Ground targeting always pauses camera look at rest (even with peek off),
  -- so the game's aiming cursor reaches the DLL; it isn't blanked then.
  local peek = WowPadDB.peek ~= false or (SpellIsTargeting and SpellIsTargeting())
  if peek and CameraWanted() and IsMouselooking() then
    WP.peeking = true
    MouselookStop()
    if not (SpellIsTargeting and SpellIsTargeting()) then SetCursor(BLANK_CURSOR) end
  end
end)
InsecureButton("WowPadCamActive", function()
  if WP.peeking then
    WP.EndPeek()
    if CameraWanted() then MouselookStart(); weStarted = true end
  end
end)
WP.BLANK_CURSOR = BLANK_CURSOR
-- the DLL reads no add-on mode any more.
local mlFrame = CreateFrame("Frame")
mlFrame:SetScript("OnUpdate", function(_, elapsed)
  mlElapsed = mlElapsed + elapsed
  if mlElapsed < 0.05 then return end
  mlElapsed = 0
  if WP.peeking and not CameraWanted() then WP.EndPeek() end
  -- "blank set in the last 300 ms" as "crosshair peek, no window open", the only
  -- moment X may right-click at the crosshair (objects: herbs, ore, chests, mail).
  if WP.peeking and not (SpellIsTargeting and SpellIsTargeting()) then SetCursor(PeekCursor()) end
  WP.GroundTargetTick()
  local want = CameraWanted() and not WP.peeking
  local looking = IsMouselooking()
  if want and not looking then
    MouselookStart(); weStarted = true
  elseif not want and looking and weStarted then
    MouselookStop(); weStarted = false
  elseif not looking then
    weStarted = false
  end
  local ctx = looking and "camera" or "pointer"
  if ctx ~= WP.context then WP.context = ctx; WP.UpdateStatus() end

  -- Menu context for the D-pad/A/B. Secure state can only change out of
  -- combat; PLAYER_REGEN_DISABLED forces "action" just before lockdown.
  if header and not InCombatLockdown() then
    local wantCtx = (WP.pointer or AnyWindowOpen()) and "menu" or "action"
    if header:GetAttribute("ctx") ~= wantCtx then header:SetAttribute("ctx", wantCtx) end
  end
end)

-- Heartbeat=0: the game's own blank cursor at the login screen looked the same,
-- probe 5), and the pulse also made the DLL think "peeking in the world" for
-- 0.15 s after each loading screen. Set WP.GLUE_HEARTBEAT = true together with
-- Heartbeat=1 in wowpad.ini to bring it back.
WP.GLUE_HEARTBEAT = false
-- the DLL types only Enter / Esc / arrows / Tab, and gives the pad back once it sees
-- this add-on alive. The only live channel to the DLL is the cursor (it checks every
-- cursor the game sets), so after each loading screen the add-on shows its blank
-- cursor for 0.15 s, twice (1.5 s and 6 s after PLAYER_ENTERING_WORLD). Skipped
-- while peeking, in pointer mode or while aiming: those set the cursor themselves
-- (and peeking already sets the blank one).
do
  local HB = { { 1.5, true }, { 1.65, false }, { 6, true }, { 6.15, false } }
  local hb = CreateFrame("Frame")
  local hbT, hbI, hbMine = 0, 1, false
  hb:Hide()
  hb:SetScript("OnUpdate", function(self, elapsed)
    hbT = hbT + elapsed
    local step = HB[hbI]
    if not step then self:Hide(); return end
    if hbT < step[1] then return end
    hbI = hbI + 1
    local busy = WP.peeking or WP.pointer or (SpellIsTargeting and SpellIsTargeting())
    if step[2] then
      if not busy then SetCursor(BLANK_CURSOR); hbMine = true end
    elseif hbMine then
      hbMine = false
      if not busy then ResetCursor() end
    end
  end)
  hb:RegisterEvent("PLAYER_ENTERING_WORLD")
  hb:SetScript("OnEvent", function(self)
    if not WP.GLUE_HEARTBEAT then return end
    hbT, hbI = 0, 1
    self:Show()
  end)
end

---------------------------------------------------------------------------
-- Status line (debug / troubleshooting aid; off by default, /wp status
-- toggles). Shows mode, action set, camera/pointer context.
---------------------------------------------------------------------------
local status = CreateFrame("Frame", "WowPadStatus", UIParent)
status:SetFrameStrata("LOW")
status:SetSize(420, 22)
status:SetPoint("TOP", 0, -142)
-- ghost's "Resurrect in a Safe Zone" buttons and swallowed their clicks). Moving it needs `/wp move` (below).
status:SetMovable(true); status:EnableMouse(false); status:RegisterForDrag("LeftButton")
status:SetScript("OnDragStart", status.StartMoving)
status:SetScript("OnDragStop", status.StopMovingOrSizing)
local statusText = status:CreateFontString(nil, "OVERLAY", "GameFontNormal")
statusText:SetPoint("CENTER")
local statusMoving = false
-- to mouse-free (and hidden again when the status line option is off). The position is not saved (as before).
function WP.StatusMove(on)
  if on == nil then on = not statusMoving end
  statusMoving = on and true or false
  status:EnableMouse(statusMoving)
  if statusMoving then
    statusText:SetText("WowPad: drag me, then |cffffff00/wp move|r again")
    status:Show()
  else
    status:StopMovingOrSizing()
    WP.UpdateStatus()
  end
  return statusMoving
end
function WP.StatusMoving() return statusMoving end

function WP.UpdateStatus()
  if statusMoving then status:Show(); return end
  if not WowPadDB or not WowPadDB.showStatus then status:Hide(); return end
  status:Show()
  if WP.mode ~= "controller" then
    statusText:SetText("WowPad: |cffaaaaaaDESKTOP|r")
    return
  end
  local set = WP.Keys(WP.SET_NAMES[WP.set] or "?")
  local buttons = (WP.ctx == "menu" and WP.set == 0) and "  |cff66ccffmenu buttons|r" or ""
  statusText:SetText(("WowPad: |cff55ff55CONTROLLER|r  set: |cffffff00%s|r  %s%s%s"):format(
    set, WP.context or "?", buttons, WP.pointer and "  |cffff9900pointer mode|r"
      or (WP.pointerState == "unconfirmed" and "  |cffff9900pointer mode?|r" or "")))
end

---------------------------------------------------------------------------
-- Events & slash
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("UPDATE_BINDINGS")
ev:RegisterEvent("ADDON_ACTION_BLOCKED")
ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
ev:SetScript("OnEvent", function(_, event, addon, func)
  if event == "PLAYER_LOGIN" then
    WowPadDB = WowPadDB or {}
    -- Settings version 2: debug chat output and the status line are off by
    -- default; settings saved before version 2 get them switched off once.
    if (WowPadDB.version or 1) < 2 then
      WowPadDB.debug, WowPadDB.showStatus, WowPadDB.version = false, false, 2
    end
    if WowPadDB.debug == nil then WowPadDB.debug = false end
    if WowPadDB.showStatus == nil then WowPadDB.showStatus = false end
    if WowPadDB.xAttack == nil then WowPadDB.xAttack = true end
    WowPadDB.interactKey = WowPadDB.interactKey or "F"
    if SetupSecure() then WP.RefreshInteract() else Print("Logged in during combat; controller bindings will be set up when combat ends.") end
    WP.UpdateStatus()
  elseif event == "PLAYER_REGEN_DISABLED" then
    -- Last chance before combat lockdown: buttons back to Jump/slots, and
    -- close our menus (they hold secure buttons, so they can't be hidden later).
    if header and header:GetAttribute("ctx") ~= "action" then header:SetAttribute("ctx", "action") end
    -- first-run card counts as seen only when the player closes it; closed by combat it comes back after the fight)
    WP.closingForCombat = true
    for _, o in ipairs(WP.overlays) do if o:IsShown() then pcall(o.Hide, o) end end
    WP.closingForCombat = nil
  elseif event == "PLAYER_REGEN_ENABLED" then
    if SetupSecure() then WP.RefreshInteract(); WP.UpdateStatus() end
    if WP.kbDesktop and header then
      WP.kbDesktop = nil
      header:SetAttribute("mode", "desktop")
    end
    if WP.padWantsController and header then
      WP.padWantsController = nil
      if WP.mode ~= "controller" then header:SetAttribute("mode", "controller") end
    end
  elseif event == "UPDATE_BINDINGS" then
    if WowPadDB then WP.RefreshInteract() end
  elseif addon == "WowPad" then
    -- ADDON_ACTION_BLOCKED / FORBIDDEN for WowPad: report it (troubleshooting).
    Print(("|cffff5555%s|r: %s%s"):format(event, tostring(func), InCombatLockdown() and " (combat)" or ""))
  end
end)

SLASH_WOWPAD1 = "/wp"
-- boxes, the Sticks page's sliders, the Bars page, and Apply's pending state): a slash handler changes a saved value the open page shows.
local RunSlash
SlashCmdList.WOWPAD = function(msg)
  RunSlash(msg)
  if WP.ControllerPanel and WP.ControllerPanel.Refresh then WP.ControllerPanel.Refresh() end
  if WP.RefreshOptionPages then WP.RefreshOptionPages() end
end
RunSlash = function(msg)
  local rest = msg
  msg = (msg or ""):lower():match("^%s*(%S*)")
  if msg == "debug" then              -- debug aid: extra chat output
    WowPadDB.debug = not WowPadDB.debug
    Print("Debug messages " .. (WowPadDB.debug and "on" or "off"))
  elseif msg == "xattack" then
    WowPadDB.xAttack = not WowPadDB.xAttack
    WP.RefreshInteract()
    Print("X also starts attack: " .. (WowPadDB.xAttack and "on" or "off")
          .. (InCombatLockdown() and " (applies after combat)" or ""))
  elseif msg == "interact" then
    local key = (select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)")) or ""):upper()
    if key == "AUTO" then WowPadDB.interactMode = nil; WP.RefreshInteract()
    elseif key ~= "" then WowPadDB.interactKey = key; WowPadDB.interactMode = "key"; WP.RefreshInteract() end
    if WP.UseInteractBinding() then
      Print("Interact: |cffffff00AUTO|r (aim, or press X to select and X again to interact). /wp interact KEY to follow a key instead.")
    else
      local cmd = GetBindingAction(WowPadDB.interactKey)
      local bad = WP.IsActionBarCommand(cmd)
      Print(("Interact follows key |cffffff00%s|r -> %s"):format(WowPadDB.interactKey,
            bad and ("|cffff5555" .. cmd .. " (an action-bar slot: not used)|r")
            or ((cmd and cmd ~= "") and cmd or "|cffff5555nothing bound|r")))
    end
  elseif msg == "bar" then
    if WP.Bar then WP.Bar.ToggleAlways() end
  elseif msg == "fill" then
    if WP.AutoFill then WP.AutoFill.Command(select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)"))) end
  elseif msg == "interface" then
    local want = (select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)")) or ""):lower()
    if want == "auto" or want == "automatic" then want = "auto" elseif want == "keyboard" or want == "pad" then else want = nil end
    if want and WP.UI and WP.UI.SetLock then WP.UI.SetLock(want) end
    Print("Interface: " .. ((WP.UI and WP.UI.LockName and WP.UI.LockName()) or "?")
          .. "  (/wp interface auto | pad | keyboard)")
  elseif msg == "lite" then
    if InCombatLockdown() then Print("Leave combat first.")
    elseif WP.Bar and WP.Bar.SetLite then
      WP.Bar.SetLite(not WowPadDB.barLite)
      Print("Lite bar (one cluster, LT / RT swap it): " .. (WowPadDB.barLite and "on" or "off"))
    end
  elseif msg == "crosshair" then
    if WP.ToggleCrosshair then WP.ToggleCrosshair() end
  elseif msg == "prompts" then
    WowPadDB.buttonPrompts = (WowPadDB.buttonPrompts == false)
    if WP.Bar and WP.Bar.ShowSetLabels then WP.Bar.ShowSetLabels(WowPadDB.buttonPrompts) end
    Print("Button prompts: " .. (WowPadDB.buttonPrompts and "on" or "off"))
  elseif msg == "peek" then
    WowPadDB.peek = (WowPadDB.peek == false)
    Print("Crosshair peek (tooltips when the right stick rests): " .. (WowPadDB.peek and "on" or "off"))
  elseif msg == "mlprobe" then        -- debug aid: mouselook / mouseover probe
    if WP.MouselookProbe then WP.MouselookProbe() end
  elseif msg == "blizz" then
    if WP.ToggleBlizzBars then WP.ToggleBlizzBars() end
  elseif msg == "edit" then
    if WP.ToggleEdit then WP.ToggleEdit() end
  elseif msg == "scale" then
    local v = tonumber(select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)")))
    if v and WP.Bar then
      WP.Bar.SetScale(v)
    else Print("Usage: /wp scale NUMBER (pad 0.6–2, classic 0.4–1.6)") end
  elseif msg == "navinfo" then        -- debug aid: menu selection details
    if WP.Nav and WP.Nav.Info then WP.Nav.Info() end
  elseif msg == "menu" then
    if WP.RadialInfo then WP.RadialInfo() end
  elseif msg == "firsttime" or msg == "setup" or msg == "welcome" then
    if WP.ShowFirstTime then WP.ShowFirstTime(1) end
  elseif msg == "options" or msg == "config" then
    if WP.OpenOptions then WP.OpenOptions() end
  elseif msg == "sens" then
    local v = tonumber(select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)")))
    if v and WP.SetCamSens then WP.SetCamSens(v) else Print("Usage: /wp sens 0.5  (camera, 0.05-2, then /reload)") end
  elseif msg == "window" then
    WP.WindowCommand(select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)")))
  elseif msg == "move" then
    local on = WP.StatusMove()
    Print(on and "Status label unlocked: drag it, then type /wp move again to lock it."
              or "Status label locked: it no longer takes the mouse.")
  elseif msg == "autoloot" then
    if WP.AutoLoot and WP.AutoLoot.Command then WP.AutoLoot.Command(select(2, (rest or ""):match("^%s*(%S*)%s*(%S*)"))) end
  elseif msg == "status" then         -- debug aid: status line on / off
    WowPadDB.showStatus = not WowPadDB.showStatus
    WP.UpdateStatus()
  else
    Print(("mode=%s set=%s context=%s pointer=%s (%s: %s)"):format(WP.mode, tostring(WP.set), tostring(WP.context), tostring(WP.pointer),
      tostring(WP.pointerState), tostring(WP.pointerWhy)))
    Print("/wp firsttime | options | sens <0.05-2> | edit | bar | lite | interface [auto|pad|keyboard] | fill [all|on|off] | blizz | crosshair | prompts | scale <0.4-1.6> | xattack | interact [KEY] | window add|ignore|reset | status | move | autoloot [on|off] | menu | debug")
  end
end
