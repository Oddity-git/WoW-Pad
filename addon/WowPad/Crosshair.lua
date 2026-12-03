-- Crosshair.lua - crosshair dot while the right stick drives the camera
-- (controller mode, camera look on or paused for peek), plus mouseover
-- tooltips like a mouse cursor would give. Also draws the pointer in pointer
-- /wp mlprobe diagnostic.
--
-- WoW (3.3.5) doesn't track units under the pointer during camera look, so
-- tooltips appear when the right stick rests and camera look briefly pauses
-- ("peek", see Core.lua).
-- Dot colour: red = attackable, green = friendly, yellow = neutral, white = nothing.
-- /wp crosshair toggles it, /wp peek toggles the idle peek.

local WP = WowPad

local C = CreateFrame("Frame", "WowPadCrosshair", UIParent)
C:SetSize(10, 10)
C:SetFrameStrata("HIGH")
C:Hide()
local dot = C:CreateTexture(nil, "OVERLAY")
dot:SetAllPoints()
dot:SetTexture("Interface\\AddOns\\WowPad\\Textures\\dot")

local ownTooltip, lastGUID, acc = false, nil, 0

-- I know"): what X would do RIGHT NOW, beside the crosshair dot (the dot sits on the unit or object under the crosshair,
-- which is what X acts on: a right click there, then INTERACTMOUSEOVER). Shown only while the crosshair peeks (the right
-- stick at rest: while the camera turns WoW sees nothing under the dot, and X then interacts with the target instead).
-- Units: Attack (one you can attack), Talk (a friendly or neutral NPC), Loot (a dead monster you tapped); "Too far",
-- dimmed, when it is out of interact reach (CheckInteractDistance index 3, about 10 yards; the game's own talk range is
-- shorter, so a few "Talk" prompts at 6-10 yards still need a step). Objects (herbs, ore, chests, mailboxes): the world
-- tooltip WoW shows for them: Gather (it names Herbalism or Mining), else Use. Nothing is switched for this: no nameplate
-- setting, no CVar (a glyph ON the nameplate would need friendly nameplates on, nameplateShowFriends = 1, which shows every
-- friendly player's plate too: not done). In the chosen button style; WowPadDB.buttonPrompts = false turns it off.
local prompt = CreateFrame("Frame", "WowPadXPrompt", C)
prompt:SetSize(10, 22)
prompt:SetPoint("LEFT", C, "RIGHT", 8, 0)
prompt:Hide()
local promptLine = WP.NewKeyLine(prompt, "GameFontHighlight", 20)
promptLine:SetPoint("LEFT", prompt, "LEFT", 0, 0)
local promptWord
local GATHER = { "Herbalism", "Mining" }
-- The world object under the crosshair, by the tooltip WoW shows for it (no unit): its lines, or nil.
local function WorldObjectLines()
  if not (GameTooltip and GameTooltip.IsShown and GameTooltip:IsShown()) then return nil end
  if GameTooltip.GetUnit and GameTooltip:GetUnit() then return nil end
  if ownTooltip then return nil end
  if GameTooltip.GetOwner and GameTooltip:GetOwner() ~= UIParent then return nil end
  local out = {}
  for i = 1, math.min(GameTooltip.NumLines and GameTooltip:NumLines() or 0, 6) do
    local fs = _G["GameTooltipTextLeft" .. i]
    local t = fs and fs.GetText and fs:GetText()
    if t and t ~= "" then out[#out + 1] = t end
  end
  return #out > 0 and out or nil
end
-- What X would do now: word, inReach (nil = nothing to show).
function WP.XPromptWord()
  if not WP.peeking then return nil end
  if UnitExists("mouseover") then
    if UnitIsDead("mouseover") then
      if UnitIsPlayer("mouseover") then return nil end
      if UnitIsTappedByPlayer and UnitIsTappedByPlayer("mouseover") then return "Loot", CheckInteractDistance("mouseover", 3) end
      return nil
    end
    if UnitCanAttack("player", "mouseover") then return "Attack", true end
    if UnitIsPlayer("mouseover") then return nil end
    return "Talk", CheckInteractDistance("mouseover", 3)
  end
  local lines = WorldObjectLines()
  if not lines then return nil end
  for _, l in ipairs(lines) do
    for _, g in ipairs(GATHER) do if l:find(g, 1, true) then return "Gather", true end end
  end
  return "Use", true
end
local function UpdatePrompt()
  local word, near
  if WP.Nav and WP.Nav.PromptsOn and WP.Nav.PromptsOn() then word, near = WP.XPromptWord() end
  if not word then
    if prompt:IsShown() then prompt:Hide() end
    promptWord = nil
    return
  end
  local text = (near or word == "Attack") and word or (word .. " (too far)")
  if text ~= promptWord then
    promptWord = text
    promptLine:SetParts({ { key = "X", text = text } }, 4)
  end
  prompt:SetAlpha((near or word == "Attack") and 1 or 0.55)
  if not prompt:IsShown() then prompt:Show() end
end
WP.UpdateXPrompt = UpdatePrompt

local function HideOurTooltip()
  if ownTooltip and GameTooltip:IsOwned(UIParent) then GameTooltip:Hide() end
  ownTooltip, lastGUID = false, nil
end
C:SetScript("OnHide", HideOurTooltip)

-- The dot sits exactly on WoW's (hidden, frozen) pointer: that is the spot
-- WoW checks for units when camera look pauses (peek). The DLL parks the
-- pointer at [Camera] CrosshairY in wowpad.ini when you pick up the pad.
local function FollowPointer()
  local x, y = GetCursorPosition()
  local s = UIParent:GetEffectiveScale()
  C:ClearAllPoints()
  C:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / s, y / s)
end

local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(_, elapsed)
  acc = acc + elapsed
  if acc < 0.03 then return end
  acc = 0
  local active = WowPadDB and WowPadDB.crosshair ~= false and WP.mode == "controller"
                 and (IsMouselooking() or WP.peeking)
  if not active then
    if C:IsShown() then C:Hide() end
    return
  end
  FollowPointer()
  if not C:IsShown() then C:Show() end
  -- WoW swaps in its hand/sword cursor when the mouseover changes; keep ours invisible.
  if WP.peeking and not (SpellIsTargeting and SpellIsTargeting()) and UnitExists("mouseover") then SetCursor((WP.PeekCursor and WP.PeekCursor()) or WP.BLANK_CURSOR) end

  if UnitExists("mouseover") then
    if UnitCanAttack("player", "mouseover") then dot:SetVertexColor(1, 0.25, 0.2)
    elseif UnitIsFriend("player", "mouseover") then dot:SetVertexColor(0.3, 1, 0.3)
    else dot:SetVertexColor(1, 0.85, 0.2) end
    local guid = UnitGUID("mouseover")
    if not ownTooltip or guid ~= lastGUID or not GameTooltip:IsShown() then
      GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
      GameTooltip:SetUnit("mouseover")
      ownTooltip, lastGUID = true, guid
    end
  else
    dot:SetVertexColor(1, 1, 1)
    HideOurTooltip()
  end
  UpdatePrompt()
end)

-- Pointer mode (R3): on Wayland the desktop keeps drawing the hardware cursor
-- where it was (programs can't move it), so the DLL hides it and we draw one
-- at WoW's own pointer, using the game's cursor art.
--
-- sheet, spellbook...). There the right stick moves WoW's pointer too (the DLL
-- sends mouse motion whenever camera look is off), so on Wayland hover effects and
-- tooltips moved under a pointer nobody could see (owner, first real pad session:
-- "an invisible cursor going around"). Now, in controller mode with a window open,
-- the real cursor is swapped for WowPad's menu cursor (one dark pixel: no stale
-- desktop arrow, and the DLL never takes it for the "blank" world-peek cursor, so X
-- never right-clicks behind a window) and this gold diamond is drawn where WoW's
-- pointer really is, with the held item's icon beside it. The world map keeps its
-- own diamond (MapCursor.lua), the main menu wheel its own pointer.
local P = CreateFrame("Frame", "WowPadPointer", UIParent)
P:SetFrameStrata("TOOLTIP")
P:SetFrameLevel(100)
P:Hide()
local ptex = P:CreateTexture(nil, "OVERLAY")
ptex:SetAllPoints()
local held = P:CreateTexture(nil, "OVERLAY")
held:SetPoint("TOPLEFT", P, "CENTER", 4, -4)
held:Hide()
local ART = {
  point    = "Interface\\Cursor\\Point",
  attack   = "Interface\\Cursor\\Attack",
  speak    = "Interface\\Cursor\\Speak",
  diamond  = "Interface\\AddOns\\WowPad\\Textures\\mapcursor",
}
WP.MENU_CURSOR = "Interface\\AddOns\\WowPad\\Textures\\menucursor"
local function PhysHeight()
  local h = tonumber((GetCVar("gxResolution") or ""):match("%d+x(%d+)"))
  return h or 768
end

-- context), not the map (own cursor) and not the main menu wheel (own pointer).
function WP.WindowPointerWanted()
  if not (WP.mode == "controller" and not WP.pointer and WowPadDB and WowPadDB.windowPointer ~= false) then return false end
  if WP.ctx ~= "menu" or WP.set ~= 0 or InCombatLockdown() then return false end
  if WP.MapCursorWanted and WP.MapCursorWanted() then return false end
  if WP.Radial and WP.Radial:IsShown() then return false end
  return WP.AnyWindowOpen ~= nil and WP.AnyWindowOpen() and true or false
end

local function HeldIcon()
  local kind, a1, a2 = GetCursorInfo()
  if kind == "item" then return GetItemIcon and GetItemIcon(a1) end
  if kind == "spell" and a1 then return GetSpellTexture(a1, a2) end
  if kind == "macro" then local _, icon = GetMacroInfo(a1); return icon end
  if kind == "money" then return "Interface\\Icons\\INV_Misc_Coin_01" end
end

local curArt, inWindow
local winCache, winAcc = false, 1
local pdriver = CreateFrame("Frame")
pdriver:SetScript("OnUpdate", function(_, elapsed)
  -- the window test walks many frames: 20 times a second is enough; the drawing follows every frame
  winAcc = winAcc + (elapsed or 0)
  if winAcc >= 0.05 then winAcc = 0; winCache = WP.WindowPointerWanted() end
  local win = winCache
  -- Only needed with the hardware cursor; WoW's software cursor already follows its pointer.
  local r3 = WP.pointer and WP.mode == "controller" and WowPadDB and WowPadDB.drawPointer ~= false
             and not (WP.MapCursorWanted and WP.MapCursorWanted())
  if not ((r3 or win) and GetCVar("gxCursor") == "1") then
    if inWindow then
      inWindow = false
      -- give the game its own cursor back (not while a spell waits: its cast cursor is the DLL's aiming sign)
      if not (SpellIsTargeting and SpellIsTargeting()) then ResetCursor() end
    end
    if P:IsShown() then P:Hide() end
    return
  end
  local x, y = GetCursorPosition()
  local s = UIParent:GetEffectiveScale()
  local px = 768 / (PhysHeight() * s)   -- UIParent units per screen pixel
  P:ClearAllPoints()
  local art
  if win then
    -- A spell waiting for an item (enchant from the bags): Core.lua sets the blank
    -- cursor then, which tells the DLL "window open, A navigates"; leave it alone.
    if not (SpellIsTargeting and SpellIsTargeting()) then SetCursor(WP.MENU_CURSOR) end
    inWindow = true
    P:SetSize(28 * px, 28 * px)          -- 28 screen pixels, centred on WoW's pointer
    P:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / s, y / s)
    art = ART.diamond
    -- full colour while the stick leads; dimmed while the D-pad moved the gold box
    -- (A acts on the box; the diamond still shows where the game's hover is)
    P:SetAlpha((WP.Nav and WP.Nav.byDpad) and 0.55 or 1)
    local icon = HeldIcon()
    if icon then
      held:SetTexture(icon); held:SetSize(26 * px, 26 * px); held:Show()
    else
      held:Hide()
    end
  else
    if inWindow then inWindow = false end
    held:Hide()
    P:SetAlpha(1)
    local size = 32 * px                 -- 32 screen pixels, like the real cursor
    P:SetSize(size, size)
    P:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s, y / s)
    art = ART.point
    if UnitExists("mouseover") then
      if UnitCanAttack("player", "mouseover") then art = ART.attack
      elseif not UnitIsPlayer("mouseover") then art = ART.speak end
    end
  end
  if curArt ~= art then ptex:SetTexture(art); curArt = art end
  if not P:IsShown() then P:Show() end
end)

-- /wp mlprobe: where is WoW's hidden pointer, and is there a mouseover unit?
function WP.MouselookProbe()
  local t, n = 0, 0
  local f = CreateFrame("Frame")
  WP.Print("Probe: keep the dot on an NPC for a few seconds...")
  f:SetScript("OnUpdate", function(self, e)
    t = t + e
    if t < 0.5 then return end
    t, n = 0, n + 1
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    local cx, cy = UIParent:GetCenter()
    WP.Print(("pointer %d,%d  centre %d,%d  mouselook=%s  peek=%s  mouseover=%s"):format(
      x / s, y / s, cx, cy, IsMouselooking() and 1 or 0, WP.peeking and 1 or 0, tostring(UnitName("mouseover"))))
    if n >= 16 then self:SetScript("OnUpdate", nil) end
  end)
end

-- Once per UI load: tip to turn on Hardware Cursor (Video options) when it's off
-- and peek is on, so the crosshair can hide WoW's hand/sword cursor.
local hint = CreateFrame("Frame")
hint:RegisterEvent("PLAYER_ENTERING_WORLD")
hint:SetScript("OnEvent", function(self)
  self:UnregisterAllEvents()
  if GetCVar("gxCursor") == "0" and WowPadDB and WowPadDB.peek ~= false then
    WP.Print("Tip: turn on |cffffff00Hardware Cursor|r in Video options so the crosshair can hide the hand/sword cursor.")
  end
end)

function WP.ToggleCrosshair()
  WowPadDB.crosshair = (WowPadDB.crosshair == false)
  WP.Print("Crosshair: " .. (WowPadDB.crosshair and "on" or "off"))
end
