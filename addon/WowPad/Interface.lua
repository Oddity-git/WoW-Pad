--
-- The PAD interface: the keyboard action bars fade out, the controller bar takes the cross shape at the bottom centre (the D-pad
-- set on the left, the face buttons on the right, the four trigger-set tabs between: ActionBar.lua, Bar.SetShape), and a
-- legend top-left says what each button does now. The KEYBOARD interface: everything as before (bars back, the cross and the
-- legend gone, the old controller bar by the old rules).
--
--  * Which one: the lock (WowPadDB.uiLock, the Controller tab or /wp interface): Automatic (nothing saved: the pad interface
--    while WP.mode is "controller", the keyboard one otherwise: the DLL's mode, a real key or mouse brings the keyboard back
--    after the existing quiet time), Always pad, Always keyboard.
--    MOUSE of the faded bars' buttons (see "A faded bar does not act" below). Nothing of ElvUI's settings is written: no
--    profile, no setting, no CVar, no move. If ElvUI sets a bar's alpha while it is faded (mouse-over fades, its
--    own updates), that value is remembered and 0 is put back at once; leaving the pad interface restores the alpha ElvUI last
--    wanted, never a guessed 1 (hooksecurefunc on SetAlpha, with an own-write flag so our own writes are not taken for
--    ElvUI's).
--  * Combat: only alpha changes (the bars and the legend) and the secure header's own state driver (the bar shows / hides with
--    the mode). The buttons' mouse never changes in combat (2z3: given back at PLAYER_REGEN_DISABLED, taken again after). The layout (the cross's shape and place, the header's "lite" / "alwaysbar") is a secure change: it waits for the
--    end of the fight (PLAYER_REGEN_ENABLED). Never a protected call in combat.
--  * The legend's text is read from what is really bound: the header's attributes (the slot actions of the default set and the
--    static bindings, as RefreshInteract sets them), so the swap of the bumpers, healer mode and "X also attacks" show at once.
--    LT / RT is held those buttons fire that set's pad slots (shown on the cross), so their rows then name the slot's ability
--    (or "(empty)") instead of the default set's verbs (Jump, Back, ...).
--    the cross shape), the legend on the left (2z3: below the stock party frames, or below ElvUI's default micro bar; numbers
--    at the legend's SetPoint). Nothing here writes a place; the keyboard interface's places (WowPadDB.bar, .lite,
--    the movers) are untouched. There is no mouse-taking frame of ours (the legend never takes the mouse).

local WP = WowPad
local UI = {}
WP.UI = UI

UI.state = "keyboard"     -- the interface in force now (alpha, legend): "pad" or "keyboard"

local NAMES = { auto = "Automatic", pad = "Always pad", keyboard = "Always keyboard" }

---------------------------------------------------------------------------
-- The lock and the wanted interface
---------------------------------------------------------------------------
function UI.Lock()
  local v = WowPadDB and WowPadDB.uiLock
  if v == "pad" or v == "keyboard" then return v end
  return "auto"
end
function UI.LockName() return NAMES[UI.Lock()] end

function UI.Wanted()
  local lock = UI.Lock()
  if lock ~= "auto" then return lock end
  if WP.Bar and WP.Bar.editing then return "pad" end
  -- (padWantsController: the pad was touched in combat; the secure mode follows after the fight, the interface follows now)
  return ((WP.mode == "controller" or WP.padWantsController) and not WP.kbDesktop) and "pad" or "keyboard"
end

---------------------------------------------------------------------------
-- Fading the keyboard bars: SetAlpha only
---------------------------------------------------------------------------
-- The game's bars (BlizzBars.lua may have moved them out of sight already: then fading changes nothing visible) and ElvUI's.
local GAME_BARS = { "MainMenuBar", "MultiBarBottomLeft", "MultiBarBottomRight", "MultiBarLeft", "MultiBarRight",
                    "ShapeshiftBarFrame", "PetActionBarFrame", "PossessBarFrame", "BonusActionBarFrame" }
local saved, hooked, own = {}, {}, false   -- frame -> the alpha it had (while faded) ; frames hooked ; our own write

-- does not act. Out of combat every frame of a faded bar that takes the mouse (the bar, its buttons, three levels down) is
-- given EnableMouse(false), and exactly those get it back when the bar comes back. A protected button's mouse cannot change in
-- combat, so it is given back at PLAYER_REGEN_DISABLED (the last moment before the lockdown: a swap to the keyboard in the fight
-- then finds bars that click) and taken again after the fight; in the fight, while the pad's pointer mode is on (the only pad
-- clicks that land on bars: R3, then RT / LT), the fade waits (UI.Update): the bars show, so a pointer click lands on a button
-- the player sees. No frame of ours takes the mouse; nothing of ElvUI's settings is written.
local noMouse = {}                -- frame -> true: we took its mouse (given back exactly, never to a frame we did not take)
local fight = (InCombatLockdown and InCombatLockdown()) and true or false   -- REGEN_DISABLED .. REGEN_ENABLED (a /reload in a fight)
UI.noMouse = noMouse

local function MouseFrames(f, depth, out)
  if type(f.IsMouseEnabled) == "function" and f:IsMouseEnabled() then out[#out + 1] = f end
  if depth < 3 and type(f.GetChildren) == "function" then
    for _, c in ipairs({ f:GetChildren() }) do MouseFrames(c, depth + 1, out) end
  end
  return out
end
local function TakeMouse(f)
  for _, d in ipairs(MouseFrames(f, 0, {})) do
    if not noMouse[d] and pcall(d.EnableMouse, d, false) then noMouse[d] = true end
  end
end
local function GiveBack(d)
  pcall(d.EnableMouse, d, true)
  noMouse[d] = nil
end
local function GiveMouse()
  if InCombatLockdown() then return end   -- (never happens: nothing is taken in a fight, all is given back at its start)
  for d in pairs(noMouse) do GiveBack(d) end
end
UI.GiveMouse = GiveMouse
-- fight nothing is taken). The stock vehicle UI does that: VehicleMenuBar_MoveMicroButtons moves the game's micro buttons from
-- MainMenuBarArtFrame (in the faded MainMenuBar) onto the visible VehicleMenuBarArtFrame, and back on leaving the vehicle (then
-- the next fade takes them again). "In a faded bar" = the frame itself or one of its parents, six levels up, is faded now.
local function InFaded(d)
  local f = d
  for _ = 0, 6 do
    if not f then return false end
    if saved[f] ~= nil then return true end
    f = type(f.GetParent) == "function" and f:GetParent() or nil
  end
  return false
end
local function FreeStrays()
  if InCombatLockdown() then return end
  for d in pairs(noMouse) do if not InFaded(d) then GiveBack(d) end end
end
UI.FreeStrays = FreeStrays

local function SetA(f, a)
  own = true
  pcall(f.SetAlpha, f, a)
  own = false
end

local function Hook(f)
  if hooked[f] or type(hooksecurefunc) ~= "function" then return end
  hooked[f] = true
  pcall(hooksecurefunc, f, "SetAlpha", function(self, a)
    if own or saved[self] == nil then return end
    saved[self] = a          -- what the other add-on wants now: put back when the pad interface ends
    SetA(self, 0)            -- ... and keep it faded meanwhile
  end)
end

-- pet bar (ElvUI's or the stock one) is the player's only one: it is never faded or mouse-disabled. Nothing written to ElvUI.
local PET_BARS = { PetActionBarFrame = true, ElvUI_BarPet = true }
local function OwnPetBarOff() return WowPadDB ~= nil and WowPadDB.showPet == false end
-- a kept pet bar's parent chain is not faded. A bar to fade that holds a kept one (MainMenuBar) is replaced by its other children
-- (MainMenuBarArtFrame with ActionButton1-12 and the micro buttons, the XP / reputation bars, the stance / possess / bonus bars,
-- ...), each faded and mouse-taken as a bar; the chain down to the kept bar keeps its alpha. Reads only (GetParent /
-- GetChildren); no frame is moved or reparented.
local function Holds(f, k)   -- is f an ancestor of k (six levels up)?
  local p = k
  for _ = 1, 6 do
    p = type(p.GetParent) == "function" and p:GetParent() or nil
    if not p then return false end
    if p == f then return true end
  end
  return false
end
local function BarFrames()
  local out, seen, kept = {}, {}, {}
  if OwnPetBarOff() then
    for n in pairs(PET_BARS) do
      local k = rawget(_G, n)
      if type(k) == "table" then kept[#kept + 1] = k; seen[k] = true end
    end
  end
  local function take(f, depth)
    if seen[f] or type(f.SetAlpha) ~= "function" or type(f.GetAlpha) ~= "function" then return end
    for _, k in ipairs(kept) do
      if depth < 4 and type(f.GetChildren) == "function" and Holds(f, k) then   -- split: its other children instead
        seen[f] = true
        for _, c in ipairs({ f:GetChildren() }) do if type(c) == "table" then take(c, depth + 1) end end
        return
      end
    end
    seen[f] = true; out[#out + 1] = f
  end
  local function add(n)
    local f = rawget(_G, n)
    if type(f) == "table" then take(f, 0) end
  end
  for _, n in ipairs(GAME_BARS) do add(n) end
  for _, n in ipairs((WP.Bar and WP.Bar.AVOID) or {}) do add(n) end
  return out
end

local function Fade(on)
  local free = not fight and not InCombatLockdown()
  local frames, wanted = BarFrames(), {}
  for _, f in ipairs(frames) do wanted[f] = true end
  for f, a in pairs(saved) do
    if not wanted[f] then saved[f] = nil; SetA(f, a) end
  end
  for _, f in ipairs(frames) do
    if on then
      Hook(f)
      if saved[f] == nil then saved[f] = f:GetAlpha() end
      SetA(f, 0)
      if free then TakeMouse(f) end
    elseif saved[f] ~= nil then
      local a = saved[f]
      saved[f] = nil
      SetA(f, a)
    end
  end
  if not on and free then GiveMouse() end
  if on and free then FreeStrays() end
end
UI.Fade = Fade

---------------------------------------------------------------------------
-- The legend: what each button does now (from the real bindings)
---------------------------------------------------------------------------
local VERB = {
  JUMP = "Jump", WowPadBackButton = "Back", INTERACTMOUSEOVER = "Talk / use", STARTATTACK = "Attack",
  WowPadUnitMenu = "Target menu", WowPadRingKey = "Utility ring",
  TARGETNEARESTFRIEND = "Target a friend", TARGETNEARESTENEMY = "Target an enemy", WowPadPartyCurrent = "Target a party member",
  TOGGLEWORLDMAP = "Map", OPENALLBAGS = "Bags", WowPadStart = "Menu", TOGGLEAUTORUN = "Autorun",
}
UI.VERB = VERB
local FACE_ROWS = { { 5, "A" }, { 6, "B" }, { 7, "X" }, { 8, "Y" } }

-- The target the header has for a static signal ("LB", "START", ...), else the table's own.
local function StaticTarget(sig)
  for i, s in ipairs(WP.STATIC or {}) do
    if s[1] == sig then
      local h = WP.header
      return (h and h:GetAttribute("st" .. i)) or s[3]
    end
  end
end
-- The target of a slot of the default set.
local heldSet = 0
local function SetOf(v)
  v = tonumber(v) or 0
  if v < 0 or v > 3 then v = 0 end
  return v
end
-- The target of a face button (slot 5..8) in the set held now. With a trigger held it is a pad slot (no row: the cross shows it).
local function FaceTarget(i)
  local h = WP.header
  local t = h and h:GetAttribute("t" .. heldSet .. "_" .. i)
  if t then return t end
  if WP.SlotAction then local _, target = WP.SlotAction(heldSet, i); return target end
end

-- Rows { key = "A", text = "Jump" } in the order they are shown. A button with no known action is left out.
local function SlotText(set, i)
  local d = WP.Bar and WP.Bar.SlotData and WP.Bar.SlotData(set, i)
  if type(d) ~= "table" then return "(empty)" end
  if d.kind == "item" and d.id and type(GetItemInfo) == "function" then
    local okItem, name = pcall(GetItemInfo, d.id)
    if okItem and name then return name end
  end
  return d.name or d.label or d.text or "(empty)"
end

function UI.LegendRows()
  local rows = {}
  local function add(key, text) if text then rows[#rows + 1] = { key = key, text = text } end end
  -- button fires that set's pad slot: the row says the slot's ability (or "(empty)"), never the default set's verb.
  for _, r in ipairs(FACE_ROWS) do
    local t = FaceTarget(r[1])
    local text = VERB[t]
    if not text and t == ("WowPadSlot%d_%d"):format(heldSet, r[1]) then text = SlotText(heldSet, r[1]) end
    -- interact binding when the player follows a key like F). The row reads both: a face target of "no action" (X auto-attack off)
    -- with an interact signal says "Talk / use"; both together say both.
    if heldSet == 0 and r[1] == 7 then
      local it = VERB[StaticTarget("INTERACT")]
      if it and text and it ~= text then text = it .. " + " .. text:lower()
      elseif it and not text then text = it end
    end
    add(r[2], text)
  end
  add("LB", VERB[StaticTarget("LB")])
  add("RB", VERB[StaticTarget("RB")])
  add("LT / RT", "Hold: other ability sets")
  local map, bags = VERB[StaticTarget("BACK_TAP")], VERB[StaticTarget("BACK_HOLD")]
  if map then add("Back", bags and (map .. " (hold: " .. bags:lower() .. ")") or map) end
  add("Start", VERB[StaticTarget("START")])
  return rows
end

local legend
local lines = {}
UI.lines = lines
local PADX, PADY, ROWH = 10, 8, 20

-- Numbers in UIParent units. The legend's top stays where 2z3 put it: TOPLEFT 12,-412 (game UI: below the 4th stock party
-- frame, which ends at -402) or 12,-48 (ElvUI: below its default micro bar). With the game's UI, the room down to the chat is
-- measured: from the legend's top to the highest of ChatFrame1 / ChatFrame1Tab (read live, when it sits in the legend's
-- column), minus a 6 gap; unreadable: the stock numbers (FloatingChatFrame.xml: ChatFrame1 BOTTOMLEFT 32,95, 120 high, its tab 2
-- above it and 32 high: 249). In that room, in this order: one column at full size; one column scaled down to no less than 0.85;
-- else two columns (rows top-down, then the second column) scaled to fit, no less than 0.6 (below that it may still touch the
-- chat: a chat window dragged up by the player). At UI scale 1 (768 high) the room is 768 - 412 - 6 - the chat's top:
-- (2 x 132 + 14 + 20) x 0.87 = 259 wide, x 12 .. 271 (below the party frames; the focus frame, TOPLEFT 250,-240, 100 high,
-- size, as 2z3.
-- A scaled frame's offsets are in its own units: the anchor is divided by the scale so the top-left corner stays put.
-- A plain frame (never protected): fine in a fight. ElvUI's legend: one column at full size, as 2z3.
local LEG_X, LEG_TOP_GAME, LEG_TOP_ELV = 12, -412, -48
local COLGAP, CHAT_GAP, MIN_ONE, MIN_TWO, STOCK_CHAT_TOP = 14, 6, 0.85, 0.6, 249
local fit = { cols = 1, scale = 1 }
UI.legendFit = fit

-- The top of the chat (UIParent units) if it sits in the legend's column (left of `right`); the stock numbers if unreadable.
local function ChatTop(right)
  local ui = UIParent:GetEffectiveScale()
  local top, read = nil, false
  for _, n in ipairs({ "ChatFrame1", "ChatFrame1Tab" }) do
    local f = rawget(_G, n)
    if type(f) == "table" and type(f.GetTop) == "function" and type(f.GetLeft) == "function" and f:IsShown() then
      local t, l = f:GetTop(), f:GetLeft()
      if t and l then
        read = true
        local k = f:GetEffectiveScale() / ui
        if l * k < right and (not top or t * k > top) then top = t * k end
      end
    end
  end
  if not read then return STOCK_CHAT_TOP end
  return top
end
UI.ChatTop = ChatTop

-- The columns and scale for n rows of width w (pure: the tests feed it numbers): room = the free height under the top, or nil.
local function Fit(n, w, room)
  local h1 = n * ROWH + 2 * PADY
  local h2 = math.ceil(n / 2) * ROWH + 2 * PADY
  if not room or n == 0 or h1 <= room then return 1, 1 end
  if room / h1 >= MIN_ONE then return 1, room / h1 end
  return 2, math.max(MIN_TWO, math.min(1, room / h2))
end
UI.LegendFitFor = Fit

function UI.PlaceLegend()
  if not legend or WP.SnapDragging() == legend then return end
  local n, w = #(UI.legendRows or {}), math.max(UI.legendW or 0, 60)
  local elv = IsAddOnLoaded and IsAddOnLoaded("ElvUI")
  local top = elv and LEG_TOP_ELV or LEG_TOP_GAME
  local cols, scale = 1, 1
  local zoom = WP.PadLayout.Scale("legend")
  if WP.PadLayout.HasCenter("legend") then
    cols = WP.PadLayout.Position("legend").cols == 2 and 2 or 1
  elseif not elv then
    local chat = ChatTop(LEG_X + zoom * (2 * w + COLGAP + 2 * PADX))
    local room = chat and (UIParent:GetHeight() + top - (chat + CHAT_GAP)) / zoom
    if WP.PadLayout.SavedScale("legend") and room then
      -- An explicit size must visibly resize the glyphs. Wrap the rows to
      -- fit the gap above chat, then let the player move the guide if desired.
      cols = math.max(1, math.min(2, math.ceil(n / math.max(1, math.floor((room - 2 * PADY) / ROWH)))))
    else
      cols, scale = Fit(n, w, room)
    end
  end
  scale = scale * zoom
  fit.cols, fit.scale = cols, scale
  local per = math.max(math.ceil(n / cols), 1)
  for i = 1, n do
    local c, r = math.floor((i - 1) / per), (i - 1) % per
    lines[i]:ClearAllPoints()
    lines[i]:SetPoint("TOPLEFT", legend, "TOPLEFT", PADX + c * (w + COLGAP), -PADY - r * ROWH - 2)
  end
  legend:SetSize(cols * w + (cols - 1) * COLGAP + 2 * PADX, per * ROWH + 2 * PADY)
  legend:SetScale(scale)
  legend:ClearAllPoints()
  if not WP.PadLayout.Restore("legend", legend) then
    legend:SetPoint("TOPLEFT", UIParent, "TOPLEFT", LEG_X / scale, top / scale)
  end
end

function UI.RefreshLegend()
  if not legend then return end
  local rows = UI.LegendRows()
  UI.legendRows = rows
  local w = 0
  for i, r in ipairs(rows) do
    local line = lines[i]
    if not line then
      line = WP.NewKeyLine(legend, "GameFontHighlightSmall", 16)
      lines[i] = line
    end
    local lw = line:SetParts({ { key = r.key, text = r.text } }, 4) or 0
    line:Show()
    if lw > w then w = lw end
  end
  for i = #rows + 1, #lines do lines[i]:Hide() end
  UI.legendW = w
  UI.PlaceLegend()
end

local function LegendAlpha()
  if not legend then return end
  -- Not while a window is open (the windows carry their own strips and the buttons mean something else there)
  local show = UI.state == "pad" and (WP.Bar.editing or WP.ctx ~= "menu")
  legend:SetAlpha(show and 1 or 0)
end

---------------------------------------------------------------------------
-- Swapping
---------------------------------------------------------------------------
local function ApplyLayout()
  local Bar = WP.Bar
  if not Bar then return end
  local shape = UI.state == "pad" and "cross" or "classic"
  local was = Bar.shape
  if Bar.shape ~= shape then Bar.SetShape(shape) else Bar.SyncHeader() end
  -- or lock change, pointer on / off, a box taking the keyboard, the end of a fight, a loading screen, the UI's size): ElvUI's micro
  -- bar moved with its mover or hidden is seen there (no new hook on ElvUI; out of combat only: this runs only out of combat)
  -- (SetShape places it itself when the shape changes)
  if shape == "cross" and was == "cross" and Bar.Reposition then Bar.Reposition() end
  UI.layoutPending = false
end

-- buttons have it in a fight: noMouse above). True only when Lua's copy of the DLL's pointer mode is OFF (Core.lua's
-- WP.pointerState: UNCONFIRMED counts as ON) and no edit box has the keyboard (the DLL's keys are unheard in a focused box: a
-- signal sent then is lost, so OFF is not known to hold). UI.Update (the fade) asks it; nothing else decides that.
-- (WP.pointerState is nil only where Core.lua is not loaded, the offline worlds that run this file alone: WP.pointer then.)
function UI.MayHideUnderMouse()
  local s = WP.pointerState
  if s == nil then s = (WP.pointer == true) and "on" or "off" end
  if s ~= "off" or WP.pointer == true then return false end
  local f = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
  if f or WP.editFocus then return false end
  return true
end

-- Every change of the wanted interface: the alpha at once (any time, combat included); the layout when it may be changed.
function UI.Update()
  if not WowPadDB then return end
  UI.state = UI.Wanted()
  UI.fadeWaits = UI.state == "pad" and (fight or InCombatLockdown()) and not UI.MayHideUnderMouse()
  Fade(UI.state == "pad" and not UI.fadeWaits)
  LegendAlpha()
  if InCombatLockdown() then UI.layoutPending = true else ApplyLayout() end
end

function UI.SetLock(v)
  if v ~= "pad" and v ~= "keyboard" then v = nil end   -- Automatic is not saved
  WowPadDB.uiLock = v
  UI.Update()
  if WP.ControllerPanel and WP.ControllerPanel.Refresh then WP.ControllerPanel.Refresh() end
  return UI.Lock()
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------
-- The two cases WP.modeHooks cannot see: the keyboard took over while the mode could not change (combat), and the pad came back.
for _, name in ipairs({ "ForceDesktop", "PadTookOver" }) do
  local orig = WP[name]
  if type(orig) == "function" then
    WP[name] = function(...)
      local r = orig(...)
      if UI.Update then UI.Update() end
      return r
    end
  end
end
table.insert(WP.modeHooks, function() UI.Update() end)
for _, n in ipairs({ "WowPadPointerOn", "WowPadPointerOff" }) do
  local b = rawget(_G, n)
  if b and b.HookScript then b:HookScript("OnClick", function() UI.Update() end) end
end
-- FrameXML, VehicleMenuBar.lua): the fade looks again a moment after (a stray gets its mouse back; back home, taken again).
-- A moment after, not at once: ElvUI 7.27 hooks the same function (MicroBar.lua, SecureHook -> UpdateMicroButtonsParent) and
-- moves the buttons back onto its own visible ElvUI_MicroBar AFTER this hook (installed earlier, so run first); looking at once
-- would take their mouse in MainMenuBarArtFrame just before ElvUI moves them, clickable-looking and dead.
local VEHICLE_LOOK = 0.2
if type(rawget(_G, "VehicleMenuBar_MoveMicroButtons")) == "function" and type(hooksecurefunc) == "function" then
  hooksecurefunc("VehicleMenuBar_MoveMicroButtons", function() if UI.LookSoon then UI.LookSoon(VEHICLE_LOOK) end end)
end

table.insert(WP.setupHooks, function()
  legend = CreateFrame("Frame", "WowPadLegend", UIParent)
  legend:SetFrameStrata("LOW")
  legend:SetClampedToScreen(true)
  legend:SetSize(120, 100)
  legend:EnableMouse(false)             -- only the separate edit handle takes the mouse
  legend:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                       edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                       tile = true, tileSize = 16, edgeSize = 12,
                       insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  legend:SetBackdropColor(0.06, 0.05, 0.03, 0.72)
  legend:SetBackdropBorderColor(0.9, 0.72, 0.31, 0.55)
  -- A1): numbers in UIParent units, from the frames' own anchors.
  --  * Game UI: below the stock party frames. PlayerFrame TOPLEFT -8,-4, 232 x 100 (to -104); PartyMemberFrame1 TOPLEFT 10,-160,
  --    It also clears TargetFrame / FocusFrame (x from 250). The stock chat box (BOTTOMLEFT 32,95, 430 x 120, its tabs to about
  --  * ElvUI: below ElvUI 7.27's default micro bar (MicrobarMover TOPLEFT 4,-4: 11 buttons 20 x 28, 5 apart, 3 inset = 276 x
  --    34, to -38): the legend's top is -48. Its default party (BOTTOMLEFT 4,195, growing up) and unit frames (BOTTOM -413 / +413,
  --    68) are far below / to the side.
  legend:SetAlpha(0)
  UI.legend = legend
  UI.RefreshLegend()   -- (it places the legend: TOPLEFT 12,-412 game UI / 12,-48 ElvUI, then the fit)
  -- the bindings change (RefreshInteract writes the header's attributes, then bumps "refresh") and the window context changes
  if WP.header and WP.header.HookScript then
    heldSet = SetOf(WP.header:GetAttribute("set"))
    WP.header:HookScript("OnAttributeChanged", function(_, name, value)
      if name == "refresh" then UI.RefreshLegend()
      elseif name == "ctx" then LegendAlpha()
      elseif name == "set" then
        local s = SetOf(value)
        if s ~= heldSet then heldSet = s; UI.RefreshLegend() end
      end
    end)
  end
  table.insert(WP.styleHooks, function() UI.RefreshLegend() end)
  UI.Update()
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
for _, e in ipairs({ "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "UPDATE_CHAT_WINDOWS", "UNIT_ENTERED_VEHICLE",
                     "UNIT_EXITED_VEHICLE" }) do
  ev:RegisterEvent(e)
end
local late
function UI.LookSoon(t)
  if not late or late > t then late = t end
  ev:Show()
end
ev:SetScript("OnEvent", function(_, event, unit)
  if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" or event == "UPDATE_CHAT_WINDOWS" then
    if UI.PlaceLegend then UI.PlaceLegend() end
  elseif event == "UNIT_ENTERED_VEHICLE" or event == "UNIT_EXITED_VEHICLE" then
    if unit == "player" then UI.LookSoon(1) end
  elseif event == "PLAYER_REGEN_DISABLED" then
    fight = true
    GiveMouse()
    UI.Update()
  elseif event == "PLAYER_REGEN_ENABLED" then
    fight = false
    UI.Update()
  else
    UI.Update()
    late = 3                     -- once more after the other UI has built its bars
    ev:Show()
  end
end)
ev:SetScript("OnUpdate", function(self, elapsed)
  if not late then self:Hide() return end
  late = late - elapsed
  if late > 0 then return end
  late = nil
  self:Hide()
  UI.Update()
  if UI.PlaceLegend then UI.PlaceLegend() end
end)
ev:Hide()
