-- ActionBar.lua - the controller action bar and the utility ring.
--
-- One frame (WowPadBar) holding four clusters drawn like the pad, WoW
-- Forever style:
--     Default (no trigger)   top    : D-pad = 4 slots, face = fixed (jump/back/attack/menu)
--     Left    (LT held)      left   : D-pad + face = 8 slots
--     Right   (RT held)      right  : 8 slots
--     Bottom  (LT+RT held)   bottom : 8 slots
-- Lite mode shows a single cluster that switches to the held set.
-- The slot buttons are the WowPadSlot<set>_<i> secure buttons the header binds
-- the pad keys to, so what you see is exactly what the pad fires.
--
-- Contents are saved per character and per spec (WowPadCharDB); the bar's
-- position and scale are account-wide (WowPadDB.bar). Real action bars are
-- never touched. Assigning/moving happens out of combat (secure attributes).

local WP = WowPad
local Bar = {}
WP.Bar = Bar

-- Compact WoW Forever proportions: buttons nearly touching, the left/right
-- sets sit half a row lower than the top set and half a row higher than the
-- bottom set, so the four sets interleave in a flat band.
local SIZE, STEP, HALF = 32, 26.5, 52.5  -- button size, spacing in a pad shape (~2px between rings), D-pad/face offset from the cluster centre
local SIDE, VERT = 189, 50               -- left/right and top/bottom set offsets from the centre
-- the D-pad set on the left and the face buttons on the right, far enough apart for the four trigger-set tabs between them.
-- It has its own saved place (WowPadDB.bar.cross); the keyboard interface's bar (WowPadDB.bar, .lite) is never written by it.
local CROSS_HALF = 88                    -- D-pad / face offset from the cross's centre (classic: HALF = 52.5)
-- (PAD, outside the clamp), so its buttons span 0 .. 85 and its "No trigger" .. "LT+RT" texts 6 .. 79 above the screen's bottom.
-- The CoA bar (CoAMultiCastActionBarFrame: BOTTOM on MainMenuBar's TOP + 45; MainMenuBar is 53 high at the bottom) starts at
-- Sideways the buttons span the centre -130.5 .. +130.5: ElvUI 7.27's default player frame (BOTTOMLEFT at BOTTOM -413,68,
-- 270 wide, so to -143) and target frame (to +143) are clear; its default micro bar is at the top left (TOPLEFT 4,-4).
local CROSS_Y = -10
local LAYOUT_VERSION = 2                 -- bump when the shape changes (resets saved position/scale)
WowPad.BAR_LAYOUT_VERSION = LAYOUT_VERSION
local CLUSTERS = {                       -- set -> centre offset inside the bar
  [0] = { 0, VERT },
  [1] = { -SIDE, 0 },
  [2] = { SIDE, 0 },
  [3] = { 0, -VERT },
}
-- slot index -> position inside a cluster (D-pad on the left, face on the right)
local SLOT_POS = {
  [1] = { -HALF, STEP }, [2] = { -HALF, -STEP }, [3] = { -HALF - STEP, 0 }, [4] = { -HALF + STEP, 0 }, -- U D L R
  [5] = { HALF, -STEP }, [6] = { HALF + STEP, 0 }, [7] = { HALF - STEP, 0 }, [8] = { HALF, STEP },     -- A B X Y
}
local TEX = "Interface\\AddOns\\WowPad\\Textures\\"  -- ring / glow / disc (round slots)

-- Round icon: SetPortraitToTexture circle-crops a texture (3.3.5 has no masks).
local function RoundIcon(tex, path)
  if path then SetPortraitToTexture(tex, path) else tex:SetTexture(nil) end
end
local FACE_KEY = { [5] = "A", [6] = "B", [7] = "X", [8] = "Y" }   -- icon in the chosen style (Glyphs.lua)
-- One arrow (Textures/dpadarrow, points up) turned per direction with SetTexCoord.
local DPAD_ARROW = {
  [1] = { 0, 0, 0, 1, 1, 0, 1, 1 },   -- up
  [2] = { 1, 1, 1, 0, 0, 1, 0, 0 },   -- down (180)
  [3] = { 1, 0, 0, 0, 1, 1, 0, 1 },   -- left (90 counter-clockwise)
  [4] = { 0, 1, 1, 1, 0, 0, 1, 0 },   -- right (90 clockwise)
}
-- Default set face buttons are fixed functions (display only).
local FIXED = {
  [5] = { "Interface\\Icons\\Ability_Rogue_Sprint", "Jump" },
  [6] = { "Interface\\Icons\\Spell_Shadow_SacrificialShield", "Back / clear target" },
  [7] = { "Interface\\Icons\\Ability_MeleeDamage", "Interact + attack" },
  [8] = { "Interface\\Icons\\Ability_Hunter_SniperShot", "Target menu" },
}

local bar, clusters, slots = nil, {}, {}   -- slots["set_i"] = button
Bar.editing = false
Bar.shape = "classic"
local laidShape = "classic"   -- the shape the slot buttons and clusters are laid out for now
local crossTabs = {}
Bar.crossTabs = crossTabs

function Bar.Lite() return Bar.shape == "cross" or (WowPadDB ~= nil and WowPadDB.barLite == true) end
-- the slot's place inside its cluster for the applied shape (cross: both halves moved out to make room for the tabs)
local function SlotPlace(pos, i)
  if Bar.shape ~= "cross" then return pos end
  local d = CROSS_HALF - HALF
  return { pos[1] + (i <= 4 and -d or d), pos[2] }
end

local function Key(set, i) return set .. "_" .. i end
local function Shown(region, on) if on then region:Show() else region:Hide() end end
local function SpecTable()
  WowPadCharDB = WowPadCharDB or {}
  WowPadCharDB.specs = WowPadCharDB.specs or {}
  local spec = GetActiveTalentGroup and GetActiveTalentGroup() or 1
  WowPadCharDB.specs[spec] = WowPadCharDB.specs[spec] or {}
  return WowPadCharDB.specs[spec], spec
end

---------------------------------------------------------------------------
-- Slot contents -> secure attributes / display info
---------------------------------------------------------------------------
local ATTRS = { "type", "spell", "item", "macro", "macrotext" }

-- harmful spells / items, when that add-on is loaded and switched on. Off or
-- not installed: the slot is set exactly as before.
local function AutoTargetMacro(d)
  local at = rawget(_G, "AutoTarget")
  if type(at) ~= "table" or type(at.IsEnabled) ~= "function" or not at.IsEnabled() then return nil end
  if type(at.SlotMacro) ~= "function" then return nil end
  return at.SlotMacro(d)
end

local function ApplyAttributes(btn, d)
  for _, a in ipairs(ATTRS) do btn:SetAttribute(a, nil) end
  if not d then return end
  local atText = AutoTargetMacro(d)
  if atText then
    btn:SetAttribute("type", "macro"); btn:SetAttribute("macrotext", atText)
  elseif d.kind == "spell" then
    btn:SetAttribute("type", "spell"); btn:SetAttribute("spell", d.name)
  elseif d.kind == "item" then
    btn:SetAttribute("type", "item"); btn:SetAttribute("item", "item:" .. d.id)
  elseif d.kind == "macro" then
    btn:SetAttribute("type", "macro"); btn:SetAttribute("macro", d.name)
  elseif d.kind == "macrotext" then
    btn:SetAttribute("type", "macro"); btn:SetAttribute("macrotext", d.text)
  end
end

-- The spell a slot effectively uses (for cooldown/range/usable).
local function SlotSpell(d)
  if not d then return end
  if d.kind == "spell" then return d.name end
  if d.kind == "macro" then return (GetMacroSpell(d.name)) end
end
local function SlotItem(d)
  if not d then return end
  if d.kind == "item" then return d.id end
  if d.kind == "macro" then
    local _, link = GetMacroItem(d.name)
    return link and tonumber(link:match("item:(%d+)"))
  end
end

local function SlotIcon(d)
  if not d then return nil end
  if d.kind == "spell" then return GetSpellTexture(d.name) or d.icon end
  if d.kind == "item" then return GetItemIcon(d.id) or d.icon end
  if d.kind == "macro" then local _, icon = GetMacroInfo(d.name); return icon or d.icon end
  return d.icon
end

---------------------------------------------------------------------------
-- buttons) and a short flash when the ability is ready again. Pictures and text only (fine in combat); the cooldown sweep,
-- the press recess and the range / usable tint (Bar.UpdateUsable: the icon's colour) are untouched.
--  * Shown for a real cooldown only: longer than the global cooldown (CD.MIN = 1.5 s) and enabled (this client's
--    CooldownFrame_SetTimer, FrameXML/Cooldown.lua, takes enable as a boolean or 1 / 0: both read here).
--  * The text: hours "2h" / minutes "3m" (rounded up), whole seconds "12" from 3 s up (no decimals above 3 s), then
--    tenths "2.4". It always shows at most the time left.
--  * Cheap: the cooldown is read where it was already read (UpdateButton: once per slot per game event); a slot whose
--    cooldown did not change does nothing there. ONE shared driver frame runs only while a number or a flash shows; per
--    frame it compares the time with the next due moment and returns; a slot's text is written only when its shown value
--    changes (once a second above 3 s, ten times a second below), and the cooldown is never read again by the driver.
--  * The flash: the slot's glow shown for CD.FLASH_S when a cooldown that showed a number ends (by itself or reset early),
--    never on a data change, a login or an event that only repeats the same cooldown. When the global cooldown hides its last
--    moments (the game reports the short one), the number runs on to the end of that one and the flash comes then.
---------------------------------------------------------------------------
local CD = { MIN = 1.5, DEC = 3, FLASH_S = 0.35 }
Bar.CD = CD
local cdDue = {}             -- button -> the next moment it needs the driver (text change, end, end of its flash)
local cdNext = nil           -- the earliest of them
local cdDriver = CreateFrame("Frame")
cdDriver:Hide()
CD.driver = cdDriver
function CD.Text(left)
  if left >= 3600 then return ("%dh"):format(math.ceil(left / 3600)) end
  if left >= 60 then return ("%dm"):format(math.ceil(left / 60)) end
  if left >= CD.DEC then return ("%d"):format(math.floor(left)) end
  return ("%.1f"):format(math.floor(left * 10) / 10)
end
-- seconds until the text of a cooldown with `left` seconds left changes (or it ends)
function CD.Next(left)
  local edge
  if left >= 3600 then edge = math.max(60 * 60 * (math.ceil(left / 3600) - 1), 60 * 59 + 59.999)
  elseif left >= 60 then edge = math.max(60 * (math.ceil(left / 60) - 1), 59.999)
  elseif left >= CD.DEC then edge = math.floor(left) - 0.0001
  else edge = math.floor(left * 10) / 10 - 0.0001 end
  return math.max(left - edge, 0.01)
end
local function CdSchedule(btn, at)
  cdDue[btn] = at
  if at and (not cdNext or at < cdNext) then cdNext = at end
  if at then cdDriver:Show() end
end
local function CdFlash(btn)
  local c = btn.cd3c
  if not (c and btn.cdFlash) then return end
  btn.cdFlash:Show()
  c.flashUntil = GetTime() + CD.FLASH_S
  CdSchedule(btn, math.min(cdDue[btn] or c.flashUntil, c.flashUntil))
end
-- One slot at `now`: its text, its end, its flash. Returns the next moment it needs the driver, or nil.
local function CdStep(btn, now)
  local c = btn.cd3c
  local due
  if c.flashUntil then
    if now >= c.flashUntil then btn.cdFlash:Hide(); c.flashUntil = nil else due = c.flashUntil end
  end
  if c.key then
    local left = c.start + c.duration - now
    if left <= 0 then
      c.key, c.text = nil, nil
      btn.cdText:SetText(""); btn.cdText:Hide()
      if c.data == btn.data then CdFlash(btn); due = c.flashUntil end
    else
      local txt = CD.Text(left)
      if txt ~= c.text then c.text = txt; btn.cdText:SetText(txt); btn.cdText:Show() end
      local at = now + CD.Next(left)
      due = due and math.min(due, at) or at
    end
  end
  return due
end
cdDriver:SetScript("OnUpdate", function(self)
  local now = GetTime()
  if cdNext and now < cdNext then return end        -- the one comparison per frame
  cdNext = nil
  for btn, at in pairs(cdDue) do
    if at and now >= at then at = CdStep(btn, now); cdDue[btn] = at end
    if at and (not cdNext or at < cdNext) then cdNext = at end
  end
  if not cdNext then self:Hide() end
end)
-- From UpdateButton: the slot's cooldown as the game gives it (start, duration, enable).
function CD.Set(btn, start, duration, enable)
  if not btn.cdText then return end
  local c = btn.cd3c
  if not c then c = {}; btn.cd3c = c end
  local en = enable == true or (type(enable) == "number" and enable > 0)
  local now = GetTime()
  local on = en and type(start) == "number" and type(duration) == "number" and start > 0 and duration > CD.MIN
             and start + duration > now
  local key = on and (start .. ":" .. duration) or nil
  -- the global cooldown hides the last moments of this cooldown (the game then reports the 1.5 s one): the ability is not ready
  -- before the end of that one, so the number runs on to it and the flash comes then, not now
  if not on and c.key and c.data == btn.data and en and type(start) == "number" and type(duration) == "number" and start > 0
     and duration > 0 and start + duration > now then
    local endAt = start + duration
    if c.start + c.duration ~= endAt then c.duration = endAt - c.start; CdSchedule(btn, now); cdNext = now end
    return
  end
  if key == c.key and (not key or c.data == btn.data) then return end   -- the same cooldown again: nothing
  local was = c.key ~= nil and c.data == btn.data
  c.key, c.text, c.data = key, nil, btn.data
  if key then
    c.start, c.duration = start, duration
    CdSchedule(btn, now)
    cdNext = now
  else
    btn.cdText:SetText(""); btn.cdText:Hide()
    if was then CdFlash(btn) elseif not c.flashUntil then cdDue[btn] = nil end   -- ended early (a reset): ready now
  end
end

---------------------------------------------------------------------------
-- Visual updates (safe in combat: only textures/text/cooldown frames)
---------------------------------------------------------------------------
local RING_ICON = "Interface\\Icons\\INV_Jewelry_Ring_03"
local function UpdateButton(btn)
  local d = btn.data
  local icon = SlotIcon(d)
  if WP.RingSlotKey and btn.key == WP.RingSlotKey() then d, icon = nil, RING_ICON end   -- the ring's own button
  if icon ~= btn.iconPath then RoundIcon(btn.icon, icon); btn.iconPath = icon end
  Shown(btn.icon, icon ~= nil)
  Shown(btn.empty, icon == nil)
  if btn.glyph then
    btn.glyph:ClearAllPoints()
    -- small in the bottom-right corner over a skill, big in the middle of an
    -- empty slot
    if icon then btn.glyph:SetSize(16, 16); btn.glyph:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 2, -2)
    else btn.glyph:SetSize(20, 20); btn.glyph:SetPoint("CENTER", btn, "CENTER") end
  end

  -- cooldown
  local start, duration, enable = 0, 0, 0
  local spell, item = SlotSpell(d), SlotItem(d)
  if spell then start, duration, enable = GetSpellCooldown(spell)
  elseif item then start, duration, enable = GetItemCooldown(item) end
  if start then CooldownFrame_SetTimer(btn.cooldown, start, duration, enable) end
  CD.Set(btn, start, duration, enable)

  -- count (items, and macros that use an item)
  if item and (d.kind == "item" or IsConsumableItem(item)) then
    local n = GetItemCount(item, nil, true)
    btn.count:SetText((n and n > 1) and n or "")
  else
    btn.count:SetText("")
  end
  Bar.UpdateUsable(btn)
end

-- Lit while the slot's spell waits for your next swing (Heroic Strike, Raptor
-- Strike, Maul...) or repeats (Auto Shot, Shoot), like Blizzard's buttons.
function Bar.UpdateState(btn)
  local spell = SlotSpell(btn.data)
  local on = spell and ((IsCurrentSpell and IsCurrentSpell(spell)) or (IsAutoRepeatSpell and IsAutoRepeatSpell(spell)))
  btn:SetChecked(on and true or false)
end

function Bar.UpdateUsable(btn)
  local d = btn.data
  if not d then btn:SetChecked(false) return end
  Bar.UpdateState(btn)
  local spell, item = SlotSpell(d), SlotItem(d)
  local usable, noMana, inRange = true, false, nil
  if spell then
    usable, noMana = IsUsableSpell(spell)
    if UnitExists("target") then inRange = IsSpellInRange(spell, "target") end
  elseif item then
    usable, noMana = IsUsableItem(item)
    if UnitExists("target") then inRange = IsItemInRange(item, "target") end
  end
  if inRange == 0 then
    btn.icon:SetVertexColor(0.85, 0.2, 0.2)
  elseif noMana then
    btn.icon:SetVertexColor(0.4, 0.4, 1.0)
  elseif usable then -- IsUsableSpell/IsUsableItem return nil (not false) when unusable
    btn.icon:SetVertexColor(1, 1, 1)
  else
    btn.icon:SetVertexColor(0.4, 0.4, 0.4)
  end
end

-- Button style changed (Glyphs.lua): face icons on the bar.
table.insert(WP.styleHooks, function()
  for _, btn in pairs(slots) do
    if btn.faceKey then btn.glyph:SetTexture(WP.FaceTexture(btn.faceKey)) end
  end
  for _, f in pairs(Bar.fixedFrames or {}) do
    if f.faceKey then f.glyph:SetTexture(WP.FaceTexture(f.faceKey)) end
  end
  for _, icon in pairs(crossTabs) do
    icon:SetTexture(TEX .. (WP.ButtonStyle() == "ps" and "trigger_sets_ps" or "trigger_sets"))
  end
  Bar.HighlightSet(WP.set)   -- lite badge text
end)

function Bar.UpdateAll()
  for _, btn in pairs(slots) do UpdateButton(btn) end
end

function Bar.HighlightSet(set)
  for s, c in pairs(clusters) do
    -- Gold outline on the held set (normal bar only; lite shows one set anyway).
    for _, o in ipairs(c.outlines) do Shown(o, s == set and not (Bar.shape == "cross" or (WowPadDB and WowPadDB.barLite))) end
  end
  -- Atlas rows identify the triggers. The right column adds the current-set marker.
  local cur = (set and set >= 0) and set or 0
  for s, t in pairs(Bar.crossTabs or {}) do
    local left = s == cur and 0.5 or 0
    t:SetTexCoord(left, left + 0.5, s / 4, (s + 1) / 4)
  end
  -- Lite: badge says which set is up (texts are fine to change in combat).
  if Bar.badge then
    local lite = Bar.shape ~= "cross" and WowPadDB and WowPadDB.barLite   -- (the cross has its tabs)
    local name = set and set > 0 and ({ "LT", "RT", "LT+RT" })[set]
    -- so the old badge shows only when the button prompts (and with them the set labels) are off
    local labels = not (WowPadDB and WowPadDB.buttonPrompts == false)
    if lite and name and not labels then Bar.badge:SetText(WP.Keys(name)); Bar.badge:Show() else Bar.badge:Hide() end
  end
end

---------------------------------------------------------------------------
-- Assigning (drag & drop, out of combat)
---------------------------------------------------------------------------
local function DataFromCursor()
  local kind, a1, a2 = GetCursorInfo()
  if kind == "spell" then
    if a2 ~= BOOKTYPE_SPELL and a2 ~= "spell" then return nil, "Pet abilities can't go on the controller bar yet." end
    local name = GetSpellName(a1, a2)
    return name and { kind = "spell", name = name, icon = GetSpellTexture(a1, a2) }
  elseif kind == "item" then
    return { kind = "item", id = a1, icon = GetItemIcon(a1) }
  elseif kind == "macro" then
    local name, icon = GetMacroInfo(a1)
    return name and { kind = "macro", name = name, icon = icon }
  elseif kind == "companion" then
    local _, _, spellID, icon = GetCompanionInfo(a2, a1)
    local name = spellID and GetSpellInfo(spellID)
    return name and { kind = "spell", name = name, icon = icon }
  elseif kind == "equipmentset" then
    local icon = GetEquipmentSetInfoByName and GetEquipmentSetInfoByName(a1)
    return { kind = "macrotext", text = "/equipset " .. a1, icon = icon, label = a1 }
  end
  return nil
end

local function SetSlot(btn, d)
  local tbl = SpecTable()
  tbl[btn.key] = d
  btn.data = d
  ApplyAttributes(btn, d)
  UpdateButton(btn)
  if WP.UI and WP.UI.RefreshLegend then WP.UI.RefreshLegend() end
end

-- slot buttons are secure). Same path as a drag onto the slot.
function Bar.SlotData(set, i) local b = slots[Key(set, i)]; return b and b.data end
function Bar.HasSlot(set, i) return slots[Key(set, i)] ~= nil end
function Bar.AssignSlot(set, i, d)
  if InCombatLockdown() then return false end
  local b = slots[Key(set, i)]
  if not b then return false end
  SetSlot(b, d)
  return true
end

local function PickupData(d)
  if not d then return end
  if d.kind == "spell" then
    local i = 1
    while true do
      local n = GetSpellName(i, BOOKTYPE_SPELL)
      if not n then break end
      if n == d.name then PickupSpell(i, BOOKTYPE_SPELL) return end
      i = i + 1
    end
  elseif d.kind == "item" then PickupItem(d.id)
  elseif d.kind == "macro" then PickupMacro(d.name)
  end
end

local function OnReceiveDrag(btn)
  if InCombatLockdown() then WP.Print("Can't change the controller bar in combat.") return end
  if not GetCursorInfo() then return end
  local d, err = DataFromCursor()
  if not d then if err then WP.Print(err) end return end
  local old = btn.data
  ClearCursor()
  SetSlot(btn, d)
  if old then PickupData(old) end -- swap, like normal action bars
end

local function OnDragStart(btn)
  if InCombatLockdown() or not (Bar.editing or IsShiftKeyDown()) then return end
  local d = btn.data
  if not d then return end
  SetSlot(btn, nil)
  PickupData(d)
end

local function ShowTooltip(btn)
  local d = btn.data
  GameTooltip:SetOwner(btn, "ANCHOR_TOP")
  if btn.fixed then
    GameTooltip:SetText(btn.fixed)
  elseif not d then
    GameTooltip:SetText(Bar.editing and "Empty: drop a spell, item or macro here" or "Empty")
  elseif d.kind == "spell" then
    local link = GetSpellLink(d.name)
    if link then GameTooltip:SetHyperlink(link) else GameTooltip:SetText(d.name) end
  elseif d.kind == "item" then
    GameTooltip:SetHyperlink("item:" .. d.id)
  elseif d.kind == "macro" then
    GameTooltip:SetText(d.name)
    local spell = GetMacroSpell(d.name)
    if spell then GameTooltip:AddLine(spell, 1, 1, 1) end
  else
    GameTooltip:SetText(d.label or d.text or "?")
  end
  if Bar.editing and d then GameTooltip:AddLine("Drag out to remove, right-click to clear", 0.6, 0.8, 1) end
  GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Loading the current spec's layout
---------------------------------------------------------------------------
function Bar.Load()
  if not bar or InCombatLockdown() then return end
  local tbl = SpecTable()
  for key, btn in pairs(slots) do
    btn.data = tbl[key]
    ApplyAttributes(btn, btn.data)
  end
  Bar.UpdateAll()
  if WP.UI and WP.UI.RefreshLegend then WP.UI.RefreshLegend() end
end

---------------------------------------------------------------------------
-- Position / scale (account-wide)
---------------------------------------------------------------------------
-- Normal and lite layouts keep separate positions/sizes (WowPadDB.bar and
-- WowPadDB.bar.lite), so switching never disturbs the other one.
function Bar.Pos()
  if not WowPadDB.bar or WowPadDB.bar.layout ~= LAYOUT_VERSION then
    WowPadDB.bar = { layout = LAYOUT_VERSION }
  end
  if Bar.shape == "cross" then
    return WP.PadLayout.Position("cross")
  end
  if WowPadDB.barLite then
    WowPadDB.bar.lite = WowPadDB.bar.lite or {}
    return WowPadDB.bar.lite
  end
  return WowPadDB.bar
end

local function SavePosition()
  if Bar.shape == "cross" then WP.PadLayout.Save("cross", bar); return end
  local x, y = bar:GetCenter()
  local p = Bar.Pos()
  p.x, p.y = x, y
  p.anchor, p.ax, p.ay = nil, nil, nil
end

-- layout it was dragged in, BEFORE that layout changes (Bar.SetLite, Bar.SetShape) or a fight begins. The mouse release that
-- comes after saves nothing more (2z3 saved it into whatever layout was applied at the release). No protected call here:
-- GetCenter, a saved-variable write, and Snap.lua's driver (a plain frame) hidden.
local function FinishDrag()
  if bar and WP.SnapDragging and WP.SnapDragging() == bar then
    WP.SnapDragStop()
    SavePosition()
    return true
  end
  return false
end
Bar.FinishDrag = FinishDrag

local PAD = 10   -- transparent margin around the clusters (edit-mode background)

-- of the bottom action bars of a UI add-on, read from the live frames at run time
-- (out of combat): it goes to the lowest free spot above the bars that share its
-- columns. Re-checked at login, on a UI scale / resolution change, after combat
-- and when the pet bar appears. Never writes to the other add-on; nothing is saved
-- (a different layout or screen is measured again). A bar you dragged is left alone.
local AVOID_ALL = { "ElvUI_Bar1", "ElvUI_Bar2", "ElvUI_Bar3", "ElvUI_Bar4", "ElvUI_Bar5", "ElvUI_Bar6",
                    "ElvUI_Bar7", "ElvUI_Bar8", "ElvUI_Bar9", "ElvUI_Bar10", "ElvUI_BarPet", "ElvUI_StanceBar" }
local AVOID_MAIN = { "ElvUI_Bar1", "ElvUI_Bar2", "ElvUI_Bar3", "ElvUI_Bar4", "ElvUI_Bar5", "ElvUI_Bar6",
                     "ElvUI_Bar7", "ElvUI_Bar8", "ElvUI_Bar9", "ElvUI_Bar10" }
local CLEAR_GAP = 4          -- UIParent units between the bars and ours
local MAX_TOP = 0.32         -- our bar's top stays in the lowest third of the screen (unit frames, chat above)
local FALLBACK_CLEAR = 44    -- ElvUI loaded but its bars unreadable: keep this much (units) free at the bottom
Bar.AVOID = AVOID_ALL

local function Rects(names)
  local ui = UIParent:GetEffectiveScale()
  local out = {}
  for _, n in ipairs(names) do
    local f = rawget(_G, n)
    if type(f) == "table" and f.IsVisible and f:IsVisible() and f.GetRect then
      local l, b, w, h = f:GetRect()
      if l and w and h and w > 1 and h > 1 then
        local k = f:GetEffectiveScale() / ui
        out[#out + 1] = { l * k, b * k, (l + w) * k, (b + h) * k, main = n:find("^ElvUI_Bar%d") ~= nil }
      end
    end
  end
  return out
end
local function MainOnly(rects)
  local out = {}
  for _, r in ipairs(rects) do if r.main then out[#out + 1] = r end end
  return out
end

-- Lowest visible-bottom y (UIParent units) at or above y0 where [left, right] x
-- [y, y + height] touches none of the rects; nil if that is above the limit.
local function LowestFree(rects, left, right, y0, height, limit)
  for _ = 1, 30 do
    local moved = false
    for _, r in ipairs(rects) do
      if r[3] > left and r[1] < right and r[2] < y0 + height + CLEAR_GAP and r[4] + CLEAR_GAP > y0 then
        y0 = r[4] + CLEAR_GAP
        moved = true
      end
    end
    if not moved then break end
  end
  if y0 + height > limit then return nil end
  return y0
end

-- (E.CreatedMovers[name].parent), plus a few names in case that list is unreadable.
-- Only used to find room BESIDE the bars (step 2 below). Frames bigger than half the
-- screen (raid holders and the like) are left out.
local AVOID_HUD = { "LeftChatPanel", "RightChatPanel", "ElvUI_MicroBar", "ElvUF_Player", "ElvUF_Target",
                    "ElvUF_Pet", "ElvUF_TargetTarget", "ElvUF_Focus" }
local function HudRects()
  local ui = UIParent:GetEffectiveScale()
  local uw, uh = UIParent:GetWidth(), UIParent:GetHeight()
  local out, seen = {}, {}
  local function add(f)
    if type(f) ~= "table" or seen[f] or f == bar or not (f.IsVisible and f.GetRect) or not f:IsVisible() then return end
    seen[f] = true
    local l, b, w, h = f:GetRect()
    if not (l and w and h and w > 1 and h > 1) then return end
    local k = f:GetEffectiveScale() / ui
    if w * k > uw * 0.5 or h * k > uh * 0.5 then return end
    out[#out + 1] = { l * k, b * k, (l + w) * k, (b + h) * k }
  end
  for _, n in ipairs(AVOID_HUD) do add(rawget(_G, n)) end
  local E = type(rawget(_G, "ElvUI")) == "table" and ElvUI[1]
  if type(E) == "table" and type(E.CreatedMovers) == "table" then
    for _, m in pairs(E.CreatedMovers) do
      if type(m) == "table" then add(m.parent) end
    end
  end
  return out
end
Bar.HudRects = HudRects

-- touches none of the rects and stays on screen; nil if there is none.
local BESIDE_STEP = 8
local function BesideX(rects, left, width, y0, height, uw)
  local function free(x)
    if x < 2 or x + width > uw - 2 then return false end
    for _, r in ipairs(rects) do
      if r[3] + CLEAR_GAP > x and r[1] < x + width + CLEAR_GAP and r[2] < y0 + height + CLEAR_GAP and r[4] + CLEAR_GAP > y0 then
        return false
      end
    end
    return true
  end
  for k = 0, math.ceil(uw / BESIDE_STEP) do
    if free(left - k * BESIDE_STEP) then return left - k * BESIDE_STEP end
    if k > 0 and free(left + k * BESIDE_STEP) then return left + k * BESIDE_STEP end
  end
end

-- The bar's place (its own units: x offset, bottom offset) for an edge-anchored default.
-- three bar rows from y 158 to about 341) showed the four clusters UNDER his bars, on
-- the screen's bottom edge: build 2b only lifted the bar when it touched a bar. Now,
-- for a default that was never dragged, with shown ElvUI bars in its columns:
--   1. above those bars, centred, if its top stays in the lowest third of the screen;
--   2. else beside them (never under them: the columns of the bars it would have
--      sat under count down to the screen edge), at the bottom, as near the centre as it fits, clear of the chat panels,
--      unit frames, micro bar and every other frame ElvUI places;
--   3. else as before (the lowest free spot at the bottom).
-- The lite bar (one cluster) follows the same rules. Nothing is saved.
-- Pure part (no frames read here), so the offline tests can feed it a layout:
-- wb, hb = the bar's unscaled size; uw, uh = UIParent's size; all = rects of the
-- shown ElvUI bars; hud = function returning the other rects (called only for step 2).
local function ComputePlace(p, lite, wb, hb, uw, uh, all, hud)
  local ax, ay = p.ax or 0, p.ay or 0
  local s = p.scale or 1
  local inset = lite and PAD or 0
  wb, hb = wb * s, hb * s
  local barLeft
  if p.anchor == "BOTTOMLEFT" then barLeft = (p.ax or 0) * s
  elseif p.anchor == "BOTTOMRIGHT" then barLeft = uw + (p.ax or 0) * s - wb
  else barLeft = uw / 2 + (p.ax or 0) * s - wb / 2 end
  local left, right = barLeft + inset * s, barLeft + wb - inset * s
  local height = hb - 2 * inset * s
  local base = (ay + inset) * s                       -- the fixed default's visible bottom
  local limit = uh * MAX_TOP
  if #all == 0 then
    return ax, math.max(base, FALLBACK_CLEAR) / s - inset   -- fixed numbers: bars not created / not readable
  end
  -- 1. above the shown bars in its columns (bars low on the screen only)
  local top0, inCols = base, false
  for _, r in ipairs(all) do
    if r[3] > left and r[1] < right and r[2] < limit then
      inCols = true
      if r[4] + CLEAR_GAP > top0 then top0 = r[4] + CLEAR_GAP end
    end
  end
  if inCols then
    local y = LowestFree(all, left, right, top0, height, limit)
    if y then return ax, y / s - inset end
    -- 2. beside them, at the bottom (centred anchor only)
    if p.anchor == "BOTTOM" then
      local obstacles = {}
      for _, r in ipairs(all) do
        if r[3] > left and r[1] < right and r[2] < limit then
          obstacles[#obstacles + 1] = { r[1], 0, r[3], r[4] }   -- a bar it would sit under: its column, down to the edge
        else
          obstacles[#obstacles + 1] = r
        end
      end
      for _, r in ipairs(hud()) do obstacles[#obstacles + 1] = r end
      local x = BesideX(obstacles, left, right - left, base, height, uw)
      if x then return ax + (x - left) / s, base / s - inset end
    end
  end
  -- (no bar in its columns: as before; it may still touch a bar beside it)
  -- 3. as before
  local y = LowestFree(all, left, right, base, height, limit)
      or LowestFree(MainOnly(all), left, right, base, height, limit)   -- pet / stance bar may be covered
      or base
  return ax, y / s - inset
end
Bar.ComputePlace = ComputePlace

local function ClearPlace(p, lite)
  if not (p.anchor and p.anchor:find("^BOTTOM") and IsAddOnLoaded and IsAddOnLoaded("ElvUI")) then return p.ax or 0, p.ay or 0 end
  return ComputePlace(p, lite, bar:GetWidth(), bar:GetHeight(), UIParent:GetWidth(), UIParent:GetHeight(),
                      Rects(AVOID_ALL), HudRects)
end

local function LayoutSlots()
  if laidShape == Bar.shape then return end
  laidShape = Bar.shape
  local half = Bar.shape == "cross" and CROSS_HALF or HALF
  for set, c in pairs(clusters) do
    c:SetSize(2 * (half + STEP) + SIZE, 2 * STEP + SIZE)
    if c.setLabel then   -- the cross has its tabs: the "Hold LT" label over the cluster would say the same twice
      if Bar.shape == "cross" or WowPadDB.buttonPrompts == false then c.setLabel:Hide() else c.setLabel:Show() end
    end
  end
  for key, btn in pairs(slots) do
    local set, i = key:match("^(%d+)_(%d+)$")
    set, i = tonumber(set), tonumber(i)
    if set and set <= 3 and clusters[set] then
      local pos = SlotPlace(SLOT_POS[i], i)
      btn:ClearAllPoints()
      btn:SetPoint("CENTER", clusters[set], "CENTER", pos[1], pos[2])
    end
  end
  for i, f in pairs(Bar.fixedFrames or {}) do
    local pos = SlotPlace(SLOT_POS[i], i)
    f:ClearAllPoints()
    f:SetPoint("CENTER", clusters[0], "CENTER", pos[1], pos[2])
  end
  for s, t in pairs(crossTabs) do Shown(t, Bar.shape == "cross") end
end

-- buttons). Then the cross goes up to the lowest spot above it (and above the CoA bar, if shown in its columns), still centred,
-- with its top in the lowest third of the screen; no such spot: CROSS_Y. Pure part (the tests feed it rects): rects in UIParent
-- units { left, bottom, right, top }; the cross's buttons span the centre +-half, from CROSS_Y + PAD, height high.
local CROSS_CLEAR = { "ElvUI_MicroBar", "CoAMultiCastActionBarFrame" }
local function CrossPlace(micro, rects, uw, uh, half, height, scale)
  scale = scale or 1
  local left, right, base = uw / 2 - half, uw / 2 + half, CROSS_Y + PAD
  local hit = false
  for _, r in ipairs(micro) do
    if r[3] + CLEAR_GAP > left and r[1] < right + CLEAR_GAP and r[2] < base + height + CLEAR_GAP and r[4] + CLEAR_GAP > base then
      hit = true
    end
  end
  if not hit then return CROSS_Y end
  local y = LowestFree(rects, left, right, base, height, uh * MAX_TOP)
  return y and (y / scale - PAD) or CROSS_Y
end
Bar.CrossPlace = CrossPlace
-- Reads the live frames (out of combat: ApplyPosition is never run in a fight). Nothing is written to ElvUI.
-- waits for the fight's end). Hooks only read: nothing is written to ElvUI.
local microHooked = false
local function WatchMicro()
  if microHooked or type(hooksecurefunc) ~= "function" then return end
  local f = rawget(_G, CROSS_CLEAR[1])
  if type(f) ~= "table" then return end
  microHooked = true
  for _, m in ipairs({ "SetPoint", "Show", "SetShown" }) do
    if type(f[m]) == "function" then pcall(hooksecurefunc, f, m, function() Bar.Reposition(0.5) end) end
  end
  if type(f.HookScript) == "function" then pcall(f.HookScript, f, "OnShow", function() Bar.Reposition(0.5) end) end
end
local function CrossY()
  if not (IsAddOnLoaded and IsAddOnLoaded("ElvUI")) then return CROSS_Y end
  WatchMicro()
  local micro = Rects({ CROSS_CLEAR[1] })
  if #micro == 0 then return CROSS_Y end
  local scale = bar:GetScale()
  return CrossPlace(micro, Rects(CROSS_CLEAR), UIParent:GetWidth(), UIParent:GetHeight(),
                    (bar:GetWidth() / 2 - PAD) * scale, (bar:GetHeight() - 2 * PAD) * scale, scale)
end

local function ApplyPosition()
  local p = Bar.Pos()
  local lite = Bar.Lite()
  LayoutSlots()
  -- Lite: one cluster, and it may sit flush on the screen edge (the clamp
  -- ignores the transparent margin).
  if Bar.shape == "cross" then
    bar:SetSize(2 * (CROSS_HALF + STEP) + SIZE + 2 * PAD, 2 * STEP + SIZE + 2 * PAD)
    bar:SetClampRectInsets(PAD, -PAD, -PAD, PAD)
  elseif lite then
    bar:SetSize(2 * (HALF + STEP) + SIZE + 2 * PAD, 2 * STEP + SIZE + 2 * PAD)
    bar:SetClampRectInsets(PAD, -PAD, -PAD, PAD)
  else
    bar:SetSize(2 * SIDE + 2 * (HALF + STEP) + SIZE + 2 * PAD, 2 * VERT + 2 * STEP + SIZE + 2 * PAD)
    bar:SetClampRectInsets(0, 0, 0, 0)
  end
  for set, c in pairs(clusters) do
    c:ClearAllPoints()
    if lite then c:SetPoint("CENTER", bar, "CENTER", 0, 0)
    else c:SetPoint("CENTER", bar, "CENTER", CLUSTERS[set][1], CLUSTERS[set][2]) end
  end
  bar:SetScale(Bar.shape == "cross" and WP.PadLayout.Scale("cross") or p.scale or 1)
  bar:ClearAllPoints()
  if Bar.shape == "cross" then
    if not WP.PadLayout.Restore("cross", bar) then bar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, CrossY()) end
  elseif p.x then
    bar:SetPoint("CENTER", UIParent, "BOTTOMLEFT", p.x, p.y)
  elseif p.anchor then
    -- any screen width; offsets are in the bar's own (scaled) units.
    local x, y = ClearPlace(p, lite)
    bar:SetPoint(p.anchor, UIParent, p.anchor, x, y)
  else
    bar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, lite and 20 or 120)
  end
end

function Bar.PlaceCross()
  if bar and Bar.shape == "cross" and not InCombatLockdown() then ApplyPosition() end
end

function Bar.SetScale(scale)
  if InCombatLockdown() or not bar then return end
  if Bar.shape == "cross" then return WP.PadLayout.SetScale("cross", scale) end
  scale = math.max(0.4, math.min(1.6, scale))
  local x, y = bar:GetCenter()
  local old = bar:GetScale()
  local p = Bar.Pos()
  p.scale = scale
  if x then p.x, p.y = x * old / scale, y * old / scale; p.anchor = nil end
  ApplyPosition()
end

---------------------------------------------------------------------------
-- Lite mode: one cluster; holding a trigger shows that set in its place.
---------------------------------------------------------------------------
local tabs = {}
local LITE_NAMES = { [0] = "Default", [1] = "LT", [2] = "RT", [3] = "LT+RT" }

local function UpdateTabs()
  local view = WP.header and WP.header:GetAttribute("liteview") or 0
  for s, t in pairs(tabs) do
    Shown(t, Bar.editing and Bar.Lite())
    if s == view then t:LockHighlight() else t:UnlockHighlight() end
  end
end

function Bar.SetLite(on)
  if InCombatLockdown() or not bar then WP.Print("Not in combat.") return end
  FinishDrag()
  WowPadDB.barLite = on and true or false
  ApplyPosition()
  WP.header:SetAttribute("liteview", 0)
  WP.header:SetAttribute("lite", Bar.Lite() and 1 or 0)
  Bar.HighlightSet(WP.set)
  UpdateTabs()
end

---------------------------------------------------------------------------
-- Edit mode
---------------------------------------------------------------------------
local editHelp
function Bar.SetEditing(on)
  if InCombatLockdown() or not bar then
    if on then WP.Print("Can't edit the controller bar in combat.") end
    return
  end
  if not on then FinishDrag(); WP.PadLayout.Show(false) end
  Bar.editing = on
  if WP.UI and WP.UI.Update then WP.UI.Update() end
  -- Assigned actions stay ready if combat starts during editing. PreClick
  -- suppresses individual out-of-combat edit clicks, then PostClick restores them.
  bar:EnableMouse(on)
  bar:EnableMouseWheel(on) -- only while editing, so camera zoom works over the bar
  Shown(bar.editBg, on)
  Shown(editHelp, on and Bar.shape ~= "cross")
  WP.PadLayout.Show(on and Bar.shape == "cross")
  editHelp:ClearAllPoints()
  editHelp:SetPoint("BOTTOM", bar, "TOP", 0, Bar.Lite() and 30 or 6)
  if not on and WP.header then WP.header:SetAttribute("liteview", 0) end
  WP.header:SetAttribute("editing", on and 1 or 0) -- keeps the bar visible in desktop mode
  if WP.Extra then WP.Extra.SetEditing(on) end     -- XP and pet bar movers
  if WP.RadialSetEditing then WP.RadialSetEditing(on) end   -- main menu wheel mover (Radial.lua)
  UpdateTabs()
  if on then
    WP.Print("Edit mode: drag spells, items or macros onto slots; drag the bar to move it; "
             .. "mouse wheel over it to resize; right-click a slot to clear. /wp edit to finish.")
  else
    WP.Print("Controller bar saved.")
  end
end
function WP.ToggleEdit() Bar.SetEditing(not Bar.editing) end

-- choice is never written by the lock). Out of combat only (a secure attribute).
function Bar.AlwaysAttr()
  if WP.UI and WP.UI.Lock and WP.UI.Lock() == "pad" then return 1 end
  return WowPadDB.barAlways == false and 0 or 1
end
-- different (no needless re-bind).
function Bar.SyncHeader()
  if InCombatLockdown() or not WP.header then return false end
  local h = WP.header
  local lite, always = Bar.Lite() and 1 or 0, Bar.AlwaysAttr()
  if h:GetAttribute("lite") ~= lite then h:SetAttribute("liteview", 0); h:SetAttribute("lite", lite) end
  if h:GetAttribute("alwaysbar") ~= always then h:SetAttribute("alwaysbar", always) end
  return true
end

-- combat: the caller retries after the fight). The keyboard shape is 2x's, byte for byte.
function Bar.SetShape(shape)
  if shape ~= "cross" then shape = "classic" end
  if not bar then Bar.shape = shape; return true end
  if InCombatLockdown() then return false end
  -- (2z2 stopped it without saving and let the release save); its release then saves nothing. The cross is never dragged.
  if Bar.shape ~= shape then FinishDrag() end
  Bar.shape = shape
  if Bar.editing then WP.PadLayout.Show(shape == "cross" and WP.UI.legend ~= nil) end
  ApplyPosition()
  Bar.SyncHeader()
  Bar.HighlightSet(WP.set)
  UpdateTabs()
  if WP.UpdateBarSizeSlider then WP.UpdateBarSizeSlider() end
  return true
end

-- /wp bar: always visible (default) vs controller mode only.
function Bar.ToggleAlways()
  if InCombatLockdown() or not bar then WP.Print("Not in combat.") return end
  WowPadDB.barAlways = (WowPadDB.barAlways == false)
  WP.header:SetAttribute("alwaysbar", Bar.AlwaysAttr())
  WP.Print("Controller bar: " .. (WowPadDB.barAlways and "always visible" or "controller mode only"))
end

---------------------------------------------------------------------------
-- Construction (out of combat, via setup hook)
---------------------------------------------------------------------------
local function MakeCluster(set)
  -- Secure (protected) so the header may show/hide it in combat (lite mode).
  local c = CreateFrame("Frame", "WowPadBarCluster" .. set, bar, "SecureHandlerBaseTemplate")
  c:SetSize(2 * (HALF + STEP) + SIZE, 2 * STEP + SIZE)
  c:SetPoint("CENTER", bar, "CENTER", CLUSTERS[set][1], CLUSTERS[set][2])
  c.outlines = {}
  clusters[set] = c
  -- pages, it has SETS, changed by holding a trigger. Each set's cluster is labelled with the trigger(s) that bring it up
  -- (LT, RT, LT+RT; in the chosen button style), the default set "No trigger". The keyboard bars' page arrows (the stock
  -- action bar's, ElvUI's paging) get no pad glyph: no pad button changes the keyboard bar's page. Text only: the label
  -- changes nothing secure (shown with its cluster, in combat too). WowPadDB.buttonPrompts = false hides them.
  local lbl = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  lbl:SetPoint("BOTTOM", c, "TOP", 0, 2)
  if set == 0 then lbl:SetText("No trigger") else WP.KeyText(lbl, ({ "Hold LT", "Hold RT", "Hold LT+RT" })[set]) end
  c.setLabel = lbl
  if WowPadDB and WowPadDB.buttonPrompts == false then lbl:Hide() end
  return c
end
function Bar.ShowSetLabels(on)
  for _, c in pairs(clusters) do
    if c.setLabel then if on and Bar.shape ~= "cross" then c.setLabel:Show() else c.setLabel:Hide() end end
  end
  Bar.HighlightSet(WP.set)
end

-- Gold outline shown on every button of the set you're holding: a thin ring
-- (Textures/outline.tga, scripts/make_outline.py), the same for all four sets.
-- It lives on its own frame above the button: in the button's own OVERLAY
-- layer the slot ring could end up drawn on top of it (the order of textures
-- in one layer isn't fixed), hiding all but a 1-pixel sliver.
local function AddOutline(parent, set)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetAllPoints()
  holder:SetFrameLevel(parent:GetFrameLevel() + 5)
  local o = holder:CreateTexture(nil, "OVERLAY")
  o:SetTexture(TEX .. "outline")
  o:SetBlendMode("ADD")
  o:SetSize(SIZE * 1.15, SIZE * 1.15)   -- hugs the ring
  o:SetPoint("CENTER")
  o:Hide()
  if clusters[set] then table.insert(clusters[set].outlines, o) end
end

---------------------------------------------------------------------------
-- Press feedback (Blizzard-style "recess"): the icon sinks in and darkens for
-- a moment whenever the slot fires. Visual only: textures, so fine in combat.
---------------------------------------------------------------------------
local PRESS_TIME, PRESS_INSET, PRESS_DARK = 0.12, 2, 0.55
local pressed = {}
local pressDriver = CreateFrame("Frame")
pressDriver:Hide()
local function Release(btn)
  pressed[btn] = nil
  btn.icon:ClearAllPoints()
  btn.icon:SetAllPoints(btn)
  if btn.data then UpdateButton(btn) else btn.icon:SetVertexColor(1, 1, 1) end  -- back to its usable tint
end
pressDriver:SetScript("OnUpdate", function(self, e)
  local any = false
  for btn, t in pairs(pressed) do
    t = t - e
    if t <= 0 then Release(btn) else pressed[btn] = t; any = true end
  end
  if not any then self:Hide() end
end)
function Bar.Press(btn)
  if not btn or not btn.icon or not btn:IsVisible() then return end
  btn.icon:ClearAllPoints()
  btn.icon:SetPoint("TOPLEFT", btn, "TOPLEFT", PRESS_INSET, -PRESS_INSET)
  btn.icon:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -PRESS_INSET, PRESS_INSET)
  local r, g, b = btn.icon:GetVertexColor()
  btn.icon:SetVertexColor(r * PRESS_DARK, g * PRESS_DARK, b * PRESS_DARK)
  pressed[btn] = PRESS_TIME
  pressDriver:Show()
end

-- The fixed A/B/X/Y of the default set aren't buttons that get clicked, so
-- watch what they trigger: jump, start attack (or the no-op X when attacking
-- is off), our back / target menu buttons.
local function HookFixedPresses()
  local function F(i) return function() if WP.mode == "controller" and WP.set == 0 then Bar.Press(Bar.fixedFrames and Bar.fixedFrames[i]) end end end
  if not Bar.hookedJump then
    Bar.hookedJump = true
    if JumpOrAscendStart then hooksecurefunc("JumpOrAscendStart", F(5)) end
    if StartAttack then hooksecurefunc("StartAttack", F(7)) end
  end
  for i, name in pairs({ [6] = "WowPadBackButton", [7] = "WowPadNoop", [8] = "WowPadUnitMenu" }) do
    local b = _G[name]
    if b and not b.wpPressHooked then b.wpPressHooked = true; b:HookScript("PostClick", F(i)) end
  end
end
Bar.HookFixedPresses = HookFixedPresses

local function MakeFixed(c, i)
  local f = CreateFrame("Button", nil, c)
  f:SetSize(SIZE, SIZE)
  f:SetPoint("CENTER", c, "CENTER", SLOT_POS[i][1], SLOT_POS[i][2])
  local tex = f:CreateTexture(nil, "ARTWORK")
  tex:SetAllPoints()
  RoundIcon(tex, FIXED[i][1])
  local ring = f:CreateTexture(nil, "OVERLAY")
  ring:SetTexture(TEX .. "ring")
  ring:SetSize(SIZE * 1.12, SIZE * 1.12)
  ring:SetPoint("CENTER")
  local gf = CreateFrame("Frame", nil, f)
  gf:SetAllPoints()
  gf:SetFrameLevel(f:GetFrameLevel() + 6)   -- above the set outline (+5)
  f.glyph = gf:CreateTexture(nil, "OVERLAY")
  f.glyph:SetSize(16, 16)
  f.glyph:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 2, -2)
  f.faceKey = FACE_KEY[i]
  f.glyph:SetTexture(WP.FaceTexture(f.faceKey))
  AddOutline(f, 0)
  f.fixed = FIXED[i][2]
  f.icon = tex
  Bar.fixedFrames = Bar.fixedFrames or {}
  Bar.fixedFrames[i] = f
  f:SetScript("OnEnter", ShowTooltip)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function MakeSlot(c, set, i, opts)
  opts = opts or {}
  local name = ("WowPadSlot%d_%d"):format(set, i)
  -- ActionButtonTemplate is a CheckButton template (Blizzard's bars are CheckButtons too).
  local btn = CreateFrame("CheckButton", name, c, "SecureActionButtonTemplate, ActionButtonTemplate")
  btn:SetSize(SIZE, SIZE)
  local pos = opts.pos or SLOT_POS[i]
  btn:SetPoint("CENTER", c, "CENTER", pos[1], pos[2])
  btn:RegisterForClicks("AnyDown")      -- key bindings click on press only (no double cast)
  btn:RegisterForDrag("LeftButton")
  btn.key = Key(set, i)
  btn.icon = _G[name .. "Icon"]
  btn.count = _G[name .. "Count"]
  btn.cooldown = _G[name .. "Cooldown"]
  -- Round look: drop the template's square frame/pressed/checked art, add a ring.
  for _, t in ipairs({ btn:GetNormalTexture(), btn:GetPushedTexture(), btn:GetCheckedTexture(), _G[name .. "Border"] }) do
    if t then t:SetTexture(nil) end
  end
  local ring = btn:CreateTexture(nil, "OVERLAY")
  ring:SetTexture(TEX .. "ring")
  ring:SetSize(SIZE * 1.12, SIZE * 1.12)
  ring:SetPoint("CENTER")
  btn:SetHighlightTexture(TEX .. "glow", "ADD")
  -- Checked = queued / repeating (Heroic Strike, Raptor Strike, Auto Shot...): gold glow.
  btn:SetCheckedTexture(TEX .. "glow")
  if btn.GetCheckedTexture and btn:GetCheckedTexture() then btn:GetCheckedTexture():SetBlendMode("ADD") end
  -- The cooldown sweep is always square in 3.3.5: inset it so the ring hides the corners.
  btn.cooldown:ClearAllPoints()
  btn.cooldown:SetPoint("TOPLEFT", 3, -3)
  btn.cooldown:SetPoint("BOTTOMRIGHT", -3, 3)
  local hotkey = _G[name .. "HotKey"]
  if hotkey then hotkey:SetText(""); hotkey:Hide() end
  if opts.noGlyph then
    -- ring wedges: no button glyph
  elseif DPAD_ARROW[i] then
    -- on its own child frame so it always draws above the ring and cooldown
    local gf = CreateFrame("Frame", nil, btn)
    gf:SetAllPoints()
    gf:SetFrameLevel(btn:GetFrameLevel() + 6)   -- above the set outline (+5)
    btn.glyph = gf:CreateTexture(nil, "OVERLAY")
    btn.glyph:SetTexture(TEX .. "dpadarrow")
    btn.glyph:SetTexCoord(unpack(DPAD_ARROW[i]))
  else
    -- face button: its icon (Xbox or PlayStation), placed like the D-pad arrows
    local gf = CreateFrame("Frame", nil, btn)
    gf:SetAllPoints()
    gf:SetFrameLevel(btn:GetFrameLevel() + 6)   -- above the set outline (+5)
    btn.glyph = gf:CreateTexture(nil, "OVERLAY")
    btn.faceKey = FACE_KEY[i]
    btn.glyph:SetTexture(WP.FaceTexture(btn.faceKey))
  end
  btn.empty = btn:CreateTexture(nil, "BACKGROUND")
  btn.empty:SetTexture(TEX .. "disc")
  btn.empty:SetAllPoints()
  if not opts.noGlyph then
    local tf = CreateFrame("Frame", nil, btn)
    tf:SetAllPoints()
    tf:SetFrameLevel(btn:GetFrameLevel() + 7)
    btn.cdText = tf:CreateFontString(nil, "OVERLAY", "NumberFontNormalLarge")
    btn.cdText:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn.cdText:SetTextColor(1, 0.95, 0.6)
    btn.cdText:Hide()
    btn.cdFlash = tf:CreateTexture(nil, "OVERLAY")
    btn.cdFlash:SetTexture(TEX .. "glow")
    btn.cdFlash:SetBlendMode("ADD")
    btn.cdFlash:SetAllPoints(btn)
    btn.cdFlash:Hide()
  end
  AddOutline(btn, set)
  btn:SetScript("OnReceiveDrag", OnReceiveDrag)
  btn:SetScript("OnDragStart", OnDragStart)
  btn:SetScript("OnEnter", ShowTooltip)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- Mouse click with something on the cursor = place it (don't cast the old one first).
  btn:SetScript("PreClick", function(self)
    if not InCombatLockdown() and (Bar.editing or GetCursorInfo()) then self:SetAttribute("type", nil) end
  end)
  btn:SetScript("PostClick", function(self, mouse)
    Bar.UpdateState(self)                          -- clicking a CheckButton toggles it; show the real state
    if not Bar.editing or InCombatLockdown() then Bar.Press(self) end   -- press feedback (before the combat return)
    if InCombatLockdown() then return end
    if GetCursorInfo() then
      OnReceiveDrag(self)
      ApplyAttributes(self, self.data) -- invalid drops also restore the original action
    elseif Bar.editing and mouse == "RightButton" then SetSlot(self, nil)
    else ApplyAttributes(self, self.data) end
  end)
  slots[btn.key] = btn
end

table.insert(WP.setupHooks, function()
  bar = CreateFrame("Frame", "WowPadBar", UIParent, "SecureHandlerBaseTemplate")
  bar:SetFrameStrata("MEDIUM")
  bar:SetMovable(true)
  bar:SetClampedToScreen(true)
  bar:RegisterForDrag("LeftButton")
  -- Drag the bar background in any layout. Skill slots keep their own drag handlers.
  bar:SetScript("OnDragStart", function(self) if Bar.editing and not InCombatLockdown() then WP.SnapDragStart(self) end end)
  -- ended it already, in its own store)
  bar:SetScript("OnDragStop", function(self) FinishDrag() end)
  bar:SetScript("OnMouseWheel", function(_, delta)
    if Bar.editing then Bar.SetScale((Bar.shape == "cross" and WP.PadLayout.Scale("cross") or Bar.Pos().scale or 1) + delta * 0.05) end   -- lite has its own size
  end)
  -- Edit mode: a blue box with rounded corners behind the bar.
  bar.editBg = CreateFrame("Frame", nil, bar)
  bar.editBg:SetAllPoints()
  bar.editBg:SetFrameLevel(math.max(bar:GetFrameLevel() - 1, 0))
  bar.editBg:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                           edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                           tile = true, tileSize = 16, edgeSize = 18,
                           insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  bar.editBg:SetBackdropColor(0.2, 0.5, 1, 0.25)
  bar.editBg:SetBackdropBorderColor(0.35, 0.7, 1, 0.7)
  bar.editBg:Hide()
  editHelp = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  editHelp:SetPoint("BOTTOM", bar, "TOP", 0, 6)
  editHelp:SetText("EDIT MODE - drag spells here, drag bar to move, wheel to resize, right-click to clear  (/wp edit to finish)")
  editHelp:Hide()
  bar:Hide()
  Bar.frame = bar

  -- Lite mode: set badge, and edit-mode tabs to pick which set you're editing.
  local b = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b:SetPoint("BOTTOM", bar, "TOP", 0, -4)
  b:Hide()
  Bar.badge = b
  for s = 0, 3 do
    local t = CreateFrame("Button", "WowPadBarLiteTab" .. s, bar, "UIPanelButtonTemplate")
    t:SetSize(s == 0 and 62 or 50, 20)
    WP.KeyText(t, LITE_NAMES[s])
    t:SetScript("OnClick", function()
      if InCombatLockdown() then return end
      WP.header:SetAttribute("liteview", s)
      UpdateTabs()
    end)
    t:Hide()
    tabs[s] = t
  end
  tabs[0]:SetPoint("BOTTOMRIGHT", bar, "TOP", -52, 4)
  tabs[1]:SetPoint("LEFT", tabs[0], "RIGHT", 2, 0)
  tabs[2]:SetPoint("LEFT", tabs[1], "RIGHT", 2, 0)
  tabs[3]:SetPoint("LEFT", tabs[2], "RIGHT", 2, 0)
  -- Passive glyphs inherit the cross bar's scale and Edit Mode position.
  -- Raise this column 12 units above its old centre so the two-trigger cap clears the XP strip.
  for s = 0, 3 do
    local t = bar:CreateTexture(nil, "OVERLAY")
    t:SetSize(40, 20)
    t:SetTexture(TEX .. (WP.ButtonStyle() == "ps" and "trigger_sets_ps" or "trigger_sets"))
    t:SetPoint("CENTER", bar, "CENTER", 0, 42 - s * 20)
    t:Hide()
    crossTabs[s] = t
  end

  for set = 0, 3 do
    local c = MakeCluster(set)
    for i = 1, 8 do
      if set == 0 and i >= 5 then MakeFixed(c, i) else MakeSlot(c, set, i) end
    end
  end
  ApplyPosition()

  -- The header shows/hides the bar (always, or controller/edit mode only)
  -- and, in lite mode, which cluster; works in combat.
  SecureHandlerSetFrameRef(WP.header, "bar", bar)
  for set = 0, 3 do SecureHandlerSetFrameRef(WP.header, "c" .. set, clusters[set]) end
  WP.header:SetAttribute("lite", Bar.Lite() and 1 or 0)
  WP.header:SetAttribute("alwaysbar", Bar.AlwaysAttr())
  WP.header:SetAttribute("refresh", (WP.header:GetAttribute("refresh") or 0) + 1)

  Bar.Load()
  Bar.HighlightSet(WP.set)
  HookFixedPresses()
  local at = rawget(_G, "AutoTarget")
  if type(at) == "table" and type(at.RegisterCallback) == "function" then
    at.RegisterCallback(function() Bar.Load() end)
  end
end)

-- (ElvUI places its bars during its own login; the pet bar comes and goes).
-- Out of combat only (the bar is a secure frame); in combat it waits.
local placeEv, placeWait, placePending = CreateFrame("Frame"), nil, false
function Bar.Reposition(delay)
  if not bar then return end
  if delay then placeWait = math.max(placeWait or 0, delay); placeEv:Show() return end
  if InCombatLockdown() then placePending = true return end
  placePending = false
  if not Bar.editing then ApplyPosition() end
end
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED",
                     "PLAYER_REGEN_ENABLED", "UNIT_PET", "UPDATE_BONUS_ACTIONBAR" }) do
  placeEv:RegisterEvent(e)
end
placeEv:SetScript("OnEvent", function(_, event, unit)
  if event == "PLAYER_REGEN_ENABLED" then
    if Bar.finishEditAfterCombat then Bar.finishEditAfterCombat = nil; Bar.SetEditing(false) end
    if placePending then Bar.Reposition(0.2) end
  elseif event == "UNIT_PET" then
    if unit == "player" then Bar.Reposition(0.5) end
  elseif event == "PLAYER_ENTERING_WORLD" then
    Bar.Reposition(1); placeEv.again = 4          -- once soon, once after the other UI settled
  else
    Bar.Reposition(0.5)
  end
end)
placeEv:SetScript("OnUpdate", function(self, elapsed)
  if not placeWait then self:Hide() return end
  placeWait = placeWait - elapsed
  if placeWait > 0 then return end
  placeWait = nil
  Bar.Reposition()
  if self.again then placeWait, self.again = self.again, nil else self:Hide() end
end)
placeEv:Hide()

-- Some of the buttons the fixed A/B/X/Y watch are made by other files' setup.
local pressHookEv = CreateFrame("Frame")
pressHookEv:RegisterEvent("PLAYER_ENTERING_WORLD")
pressHookEv:SetScript("OnEvent", function() if Bar.frame then HookFixedPresses() end end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "ACTIVE_TALENT_GROUP_CHANGED", "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_USABLE",
                     "BAG_UPDATE", "BAG_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_COOLDOWN", "PLAYER_TARGET_CHANGED",
                     "UPDATE_MACROS", "LEARNED_SPELL_IN_TAB", "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD",
                     "CURRENT_SPELL_CAST_CHANGED", "START_AUTOREPEAT_SPELL", "STOP_AUTOREPEAT_SPELL",
                     "ACTIONBAR_UPDATE_STATE" }) do
  ev:RegisterEvent(e)
end
ev:SetScript("OnEvent", function(_, event)
  if not bar then return end
  if event == "ACTIVE_TALENT_GROUP_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
    Bar.Load()
  elseif event == "PLAYER_REGEN_DISABLED" then
    -- protected bar in the lockdown; its own guard stops it there too, whatever the order of this event and the lockdown)
    FinishDrag()
    if Bar.editing then
      WP.PadLayout.Show(false)
      if InCombatLockdown() then
        Bar.editing = false
        Bar.finishEditAfterCombat = true
      else
        Bar.SetEditing(false)
      end
    end
  elseif event == "CURRENT_SPELL_CAST_CHANGED" or event == "START_AUTOREPEAT_SPELL"
      or event == "STOP_AUTOREPEAT_SPELL" or event == "ACTIONBAR_UPDATE_STATE" then
    for _, btn in pairs(slots) do Bar.UpdateState(btn) end
  else
    Bar.UpdateAll()
  end
end)

-- Range / usability poll.
local acc = 0
local poll = CreateFrame("Frame")
poll:SetScript("OnUpdate", function(_, elapsed)
  acc = acc + elapsed
  if acc < 0.2 or not bar or not bar:IsVisible() then return end
  acc = 0
  for _, btn in pairs(slots) do Bar.UpdateUsable(btn) end
end)

---------------------------------------------------------------------------
-- Utility ring: hold the button on its bar slot, point the right stick at a
-- wedge (the DLL reports which), let go to use it. 8 wedges = bar slots of set
-- 9 ("9_1".."9_8"), so dragging, icons, cooldowns and per-character saving
-- work like any slot. The game's secure code shows the ring and fires the
-- wedge (works in combat): see WP.SetupRingKey in Core.lua.
---------------------------------------------------------------------------
-- Same look as the Start menu wheel (WP.BuildWheelArt, Radial.lua).
local RING_R, RING_WHEEL, RING_ICON_SCALE = 120, 400, 44 / 32
local Ring = {}
WP.Ring = Ring

-- Which bar slot holds the ring button ("set_i"), from WowPadDB.wpRingSlot (set*10+i).
function WP.RingSlotKey()
  local v = WowPadDB and tonumber(WowPadDB.wpRingSlot) or 0
  if v <= 0 then return nil end
  return math.floor(v / 10) .. "_" .. (v % 10)
end

table.insert(WP.setupHooks, function()
  local r = CreateFrame("Frame", "WowPadRing", UIParent, "SecureHandlerBaseTemplate")
  r:SetSize(RING_WHEEL + 20, RING_WHEEL + 20)
  r:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  r:SetFrameStrata("DIALOG")
  r:Hide()
  local hub
  hub, Ring.Glow = WP.BuildWheelArt(r, RING_WHEEL)
  hub:SetPoint("CENTER")
  Ring.label = r:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  Ring.label:SetPoint("CENTER")
  Ring.label:SetWidth(RING_R * 1.3)
  Ring.help = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  Ring.help:SetPoint("TOP", r, "BOTTOM", 0, -4)
  Ring.help:SetText("UTILITY RING - drag spells, items, macros or mounts onto the wedges; right-click clears")
  Ring.help:Hide()
  Ring.frame, Ring.wedges = r, {}
  -- Edit mode: the hub is the drag / wheel handle (the wedges stay free for
  -- dragging spells onto them). Saved in WowPadDB.movers.ring.
  WP.MakeMover(r, "ring", "Ring", RING_WHEEL * 0.42)
  WP.ApplyMoverPos(r)
  for d = 1, 8 do
    local a = math.rad((d - 1) * 45)                 -- wedge 1 = up, clockwise
    -- Icons as big as the main menu's: scaled, so the offset is divided back.
    local k = RING_ICON_SCALE
    MakeSlot(r, 9, d, { pos = { math.sin(a) * RING_R / k, math.cos(a) * RING_R / k }, noGlyph = true })
    local w = slots["9_" .. d]
    w:SetScale(k)
    Ring.wedges[d] = w
    SecureHandlerSetFrameRef(WP.header, "rw" .. d, w)
  end
  SecureHandlerSetFrameRef(WP.header, "ringframe", r)
  if WP.SetupRingKey then WP.SetupRingKey() end
  Bar.Load()
end)

-- Wedge highlight + name in the middle (the header reports the stick's wedge).
function Ring.Highlight(d)
  d = tonumber(d) or 0
  if Ring.Glow then Ring.Glow(d > 0 and d or nil) end
  local w = Ring.wedges and Ring.wedges[d]
  local data = w and w.data
  local name = data and (data.name or (data.id and GetItemInfo(data.id)))
  if Ring.label then Ring.label:SetText(name or "") end
end

-- Edit mode shows the ring too (when one is set up), for filling its wedges.
local origSetEditing = Bar.SetEditing
function Bar.SetEditing(on)
  origSetEditing(on)
  if not Ring.frame or InCombatLockdown() then return end
  local show = on and WP.RingSlotKey() ~= nil
  if show then Ring.frame:Show() else Ring.frame:Hide() end
  if show then Ring.help:Show() else Ring.help:Hide() end
  if show then Ring.frame.mover:Show() else Ring.frame.mover:Hide() end
  Ring.Highlight(0)
end
