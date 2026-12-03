-- with the controller (picking from the spellbook) instead of dragging with the mouse" as TODO) - the « put on pad » picker.
-- The owner's choice 6 (2026-11-17 08:34: « as long as we show the keybind like we agreed »); polish-study/STUDY-POLISH.md 3.2.
--  * Opens with Y on a spell in the spellbook (CoA's AscensionSpellbookFrame: the button's .spell / .bookType / .isPassive, read
--    in the client's own FrameXML/Ascension_Spellbook/Ascension_Spellbook.lua SpellButtonMixin:SetSpell; the stock 3.3.5
--    SpellBookFrame's SpellButton<i> too) and with L3 on a bag item. Its button is shown where it acts: "Y Put on pad" /
--    "L3 Put on pad" in the hint bar and a Y / L3 badge at the gold box's corner (Nav.lua).
--  * Refused with one chat line, the picker not opened: a passive ("Passive: nothing to press"), a pet ability (the bar cannot
--    hold them yet), an item with no use.
--  * A WowPad window (WP.overlays: a Nav root, pinned like the item menu): the four sets drawn like the pad bar, each slot with its
--    pad button and what it holds now. A on an empty slot puts it there at once (one line; the picker closes). A on a filled slot
--    asks "Replace Rend with Cure on LT + A?" in the picker, No selected first (Nav's 0.4 s new-window wait on it). Y on a filled
--    slot clears it at once; Y again on that slot within UNDO_S puts it back. B closes. A slot that holds it already says so.
--  * Writes only the pad's own slot data, through Bar.AssignSlot (the drag's own path: secure attributes, out of combat only). No
--    cursor: nothing is picked up (the spellbook's click-to-cast never runs), no binding, no CVar, no ElvUI, no action bar.
--    the fight's start closes it (Core.lua PLAYER_REGEN_DISABLED, every WowPad window; one chat line says so) and the header gives
--    every pad key back to the world (the action context): A jumps. 3a's brief wanted the pad's A to queue a placement in a fight; no input
--    path in a fight was added. The one placement function (P.Place) still never forces a change in the combat lockdown: a change that meets
--    it is QUEUED and done at PLAYER_REGEN_ENABLED if the slot still holds what it held when asked (one line either way): a guard,
--    not a pad feature.
--    in; a spec change closes the picker and drops the question, the undo and the queue; a write meeting another spec does nothing.
--  * Placement and confirmation only on A (a LEFT click): X (a right click) assigns and answers nothing (3b, SHOULD FIX 5).

local WP = WowPad
local Nav = WP.Nav
local P = { queue = {} }
WP.Picker = P
P.UNDO_S = 8
local TEX = "Interface\\AddOns\\WowPad\\Textures\\"

local PRE = { [0] = "", [1] = "LT + ", [2] = "RT + ", [3] = "LT+RT + " }
local function Spec() return (GetActiveTalentGroup and GetActiveTalentGroup()) or 1 end   -- (ActionBar.lua's SpecTable key)
P.Spec = Spec
function P.SlotName(set, i) return (WP.KeysPlain or function(s) return s end)(PRE[set] .. (WP.SLOT_LABELS[i] or "?")) end
local function Say(msg) DEFAULT_CHAT_FRAME:AddMessage(msg) end
local function Same(a, b)
  if a == nil or b == nil then return a == b end
  if a.kind ~= b.kind then return false end
  if a.kind == "spell" or a.kind == "macro" then return a.name == b.name end
  if a.kind == "item" then return a.id == b.id end
  return a.text == b.text
end
P.Same = Same
function P.Name(d)
  if not d then return "nothing" end
  if d.kind == "spell" or d.kind == "macro" then return tostring(d.name) end
  if d.kind == "item" then return (GetItemInfo and GetItemInfo(d.id)) or ("item " .. tostring(d.id)) end
  return tostring(d.label or d.text or "?")
end
local function Icon(d)
  if not d then return nil end
  if d.kind == "spell" then return (GetSpellTexture and GetSpellTexture(d.name)) or d.icon end
  if d.kind == "item" then return (GetItemIcon and GetItemIcon(d.id)) or d.icon end
  return d.icon
end
local function Bar() return WP.Bar end
-- The slots the picker offers: the pad bar's own (the default set's D-pad, the three trigger sets), never the utility ring's.
function P.Offered(set, i)
  local b = Bar()
  if not (b and b.HasSlot and b.HasSlot(set, i)) then return false end
  if WowPadDB and tonumber(WowPadDB.wpRingSlot) == set * 10 + i then return false end
  return true
end

---------------------------------------------------------------------------
-- The one placement function
---------------------------------------------------------------------------
-- d = what to put (nil = clear); expect = what the slot held when the player chose (nil = it was empty); spec = the specialization
-- the choice was made in (the bar writes the ACTIVE one: a different one now = "spec", nothing done). Returns "placed", "queued"
-- (the combat lockdown: done after the fight), "changed" (the slot no longer holds expect: nothing done), "spec" or "failed".
function P.Place(set, i, d, expect, spec)
  local b = Bar()
  if not (b and b.SlotData and b.AssignSlot) then return "failed" end
  if spec ~= nil and spec ~= Spec() then return "spec" end
  if not Same(b.SlotData(set, i), expect) then return "changed" end
  if InCombatLockdown() then
    P.queue[set .. "_" .. i] = { set = set, i = i, d = d, expect = expect, spec = spec }
    if d then Say(("%s goes on %s when the fight is over."):format(P.Name(d), P.SlotName(set, i)))
    else Say(("%s is cleared when the fight is over."):format(P.SlotName(set, i))) end
    return "queued"
  end
  if not b.AssignSlot(set, i, d) then return "failed" end
  return "placed"
end
function P.RunQueue()
  if InCombatLockdown() then return end
  local b = Bar()
  for key, q in pairs(P.queue) do
    P.queue[key] = nil
    local where = P.SlotName(q.set, q.i)
    if q.spec ~= nil and q.spec ~= Spec() then
      Say(("The specialization changed: %s was not put on %s."):format(P.Name(q.d), where))
    elseif not (b and Same(b.SlotData(q.set, q.i), q.expect)) then
      Say(("%s changed during the fight: %s was not put there."):format(where, P.Name(q.d)))
    elseif b.AssignSlot(q.set, q.i, q.d) then
      if q.d then Say(("%s is on %s (after the fight)."):format(P.Name(q.d), where))
      else Say(("Cleared %s (after the fight)."):format(where)) end
    end
  end
  if P.frame and P.frame:IsShown() then P.Refresh() end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local F = CreateFrame("Frame", "WowPadPadPicker", UIParent)
local WIDTH, HEIGHT = 654, 508
F:SetSize(WIDTH, HEIGHT)
F:SetPoint("CENTER", 0, 12)
local function FitPicker()
  F:SetScale(math.min(1, (UIParent:GetWidth() - 28) / WIDTH, (UIParent:GetHeight() - 96) / HEIGHT))
end
F:SetFrameStrata("DIALOG")
F:EnableMouse(true)
F:SetBackdrop({
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32,
  insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
F:SetBackdropColor(0.17, 0.145, 0.12, 1)
F:Hide()
table.insert(WP.overlays, F)
P.frame = F

local title = F:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -18)
title:SetText("Put on pad")
local whatIcon = F:CreateTexture(nil, "ARTWORK")
whatIcon:SetSize(28, 28)
whatIcon:SetPoint("TOPLEFT", F, "TOP", -110, -40)
local what = F:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
what:SetPoint("LEFT", whatIcon, "RIGHT", 6, 0)
P.what = what
local msg = F:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
msg:SetPoint("BOTTOM", F, "BOTTOM", 0, 82)
P.msg = msg
local close = CreateFrame("Button", "WowPadPadPickerCloseButton", F, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

-- Four equal panels keep the controller glyphs and empty sockets readable.
local CLUSTER = { [0] = { -155, 95 }, [1] = { 155, 95 }, [2] = { -155, -53 }, [3] = { 155, -53 } }
local H, S = 55, 33
local POS = {   -- slot -> place in its cluster: D-pad on the left, face buttons on the right (the bar's SLOT_POS, smaller)
  [1] = { -H, S }, [2] = { -H, -S }, [3] = { -H - S, 0 }, [4] = { -H + S, 0 },
  [5] = { H, -S }, [6] = { H + S, 0 }, [7] = { H - S, 0 }, [8] = { H, S },
}
local DPAD_ARROW = {
  [1] = { 0, 0, 0, 1, 1, 0, 1, 1 }, [2] = { 1, 1, 1, 0, 0, 1, 0, 0 },
  [3] = { 1, 0, 0, 0, 1, 1, 0, 1 }, [4] = { 0, 1, 1, 1, 0, 0, 1, 0 },
}
local FACE = { [5] = "A", [6] = "B", [7] = "X", [8] = "Y" }
local headings = {}
local function HeadingArt()
  return TEX .. (WP.ButtonStyle() == "ps" and "trigger_sets_ps" or "trigger_sets")
end
P.slots = {}
local slotList = {}
local function Glyph(b)
  if DPAD_ARROW[b.i] then
    b.glyph:SetTexture(TEX .. "dpadarrow")
    b.glyph:SetTexCoord(unpack(DPAD_ARROW[b.i]))
  else
    b.glyph:SetTexture(WP.FaceTexture(FACE[b.i]))
  end
end
for set = 0, 3 do
  local c = CLUSTER[set]
  local panel = F:CreateTexture(nil, "BACKGROUND")
  panel:SetTexture("Interface\\Buttons\\WHITE8X8")
  panel:SetVertexColor(0.31, 0.275, 0.22, 1)
  panel:SetPoint("CENTER", F, "CENTER", c[1], c[2])
  panel:SetSize(302, 140)
  local mark = F:CreateTexture(nil, "ARTWORK")
  mark:SetTexture(HeadingArt())
  mark:SetTexCoord(0, 0.5, set / 4, (set + 1) / 4)
  mark:SetSize(62, 31)
  mark:SetPoint("TOP", panel, "TOP", 0, -1)
  headings[set] = mark
  for i = 1, 8 do
    if set > 0 or i <= 4 then   -- the default set's A / B / X / Y are fixed buttons (jump, back, interact, target menu)
      local b = CreateFrame("Button", ("WowPadPadPickerSlot%d_%d"):format(set, i), F)
      b:SetSize(32, 32)
      local x = POS[i][1] + (set == 0 and H or 0)
      b:SetPoint("CENTER", F, "CENTER", c[1] + x, c[2] + POS[i][2] - 15)
      b.set, b.i, b.pickerSlot = set, i, true
      b.empty = b:CreateTexture(nil, "BACKGROUND")
      b.empty:SetTexture("Interface\\Buttons\\WHITE8X8")
      b.empty:SetVertexColor(0.18, 0.17, 0.15, 1)
      b.empty:SetAllPoints()
      b.icon = b:CreateTexture(nil, "ARTWORK")
      b.icon:SetAllPoints()
      local rim = b:CreateTexture(nil, "OVERLAY")
      rim:SetTexture("Interface\\Buttons\\UI-Quickslot2")
      rim:SetPoint("CENTER")
      rim:SetSize(52, 52)
      b.same = b:CreateTexture(nil, "OVERLAY")
      b.same:SetTexture(TEX .. "ring")
      b.same:SetVertexColor(1, 0.82, 0.1, 1)
      b.same:SetSize(38, 38)
      b.same:SetPoint("CENTER")
      b.same:Hide()
      local gf = CreateFrame("Frame", nil, b)
      gf:SetAllPoints()
      b.glyph = gf:CreateTexture(nil, "OVERLAY")
      b.glyph:SetSize(18, 18)
      b.glyph:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 1, -1)
      Glyph(b)
      b:SetHighlightTexture(TEX .. "glow", "ADD")
      b:RegisterForClicks("AnyUp")
      -- 3b (SHOULD FIX 5): only A (a LEFT click) places; X is a right click here and does nothing
      b:SetScript("OnClick", function(self, button) if button == "LeftButton" then P.Choose(self.set, self.i) end end)
      b:SetScript("OnEnter", function(self)
        if not (GameTooltip and GameTooltip.SetOwner) then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        local d = Bar() and Bar().SlotData and Bar().SlotData(self.set, self.i)
        GameTooltip:SetText(P.SlotName(self.set, self.i) .. ": " .. (d and P.Name(d) or "empty"))
        GameTooltip:Show()
      end)
      b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
      P.slots[set .. "_" .. i] = b
      slotList[#slotList + 1] = b
    end
  end
end
table.insert(WP.styleHooks or {}, function()
  for _, b in ipairs(slotList) do Glyph(b) end
  for _, mark in pairs(headings) do mark:SetTexture(HeadingArt()) end
end)
UIParent:HookScript("OnSizeChanged", function() if F:IsShown() then FitPicker() end end)

-- the question (in the picker itself, so the pad answers it here: a popup would sit behind this window in Nav's order)
local ask = CreateFrame("Frame", "WowPadPadPickerAsk", F)
ask:SetSize(420, 66)
ask:SetPoint("BOTTOM", F, "BOTTOM", 0, 14)
ask:Hide()
local askText = ask:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
askText:SetPoint("TOP", 0, -2)
askText:SetWidth(410)
P.askText = askText
local yes = CreateFrame("Button", "WowPadPadPickerYes", ask, "UIPanelButtonTemplate")
yes:SetSize(110, 24)
yes:SetPoint("BOTTOMLEFT", ask, "BOTTOM", 8, 4)
yes:SetText(YES or "Yes")
local no = CreateFrame("Button", "WowPadPadPickerNo", ask, "UIPanelButtonTemplate")
no:SetSize(110, 24)
no:SetPoint("BOTTOMRIGHT", ask, "BOTTOM", -8, 4)
no:SetText(NO or "No")
P.yes, P.no, P.ask = yes, no, ask

---------------------------------------------------------------------------
-- State and drawing
---------------------------------------------------------------------------
P.data, P.asking, P.undo, P.focus = nil, nil, nil, nil
function P.Refresh()
  local b = Bar()
  if not (b and b.SlotData) then return end
  for _, s in ipairs(slotList) do
    if P.Offered(s.set, s.i) then
      local d = b.SlotData(s.set, s.i)
      local icon = Icon(d)
      if icon then s.icon:SetTexture(icon); s.icon:Show(); s.empty:Hide() else s.icon:Hide(); s.empty:Show() end
      if d and P.data and Same(d, P.data) then s.same:Show() else s.same:Hide() end
      if P.asking then s:Disable() else s:Enable() end
      s:Show()
    else
      s:Hide()
    end
  end
  if P.data then
    whatIcon:SetTexture(Icon(P.data))
    what:SetText(P.Name(P.data))
  end
  local u = P.undo
  if u and GetTime() < u.untilT then
    msg:SetText(WP.Text(("Cleared %s from %s. {Y} on it again: undo"):format(P.Name(u.d), P.SlotName(u.set, u.i)), 14))
  elseif P.note then
    msg:SetText(P.note)
  else
    msg:SetText("")
  end
end
local function Restart(focus)   -- the gold box starts again on P.Pref()
  P.focus = focus
  if Nav.memory then Nav.memory[F] = nil end
  if Nav.root == F and Nav.Select then Nav.Select(nil) end
end
-- Where the gold box starts: the question's No; else the slot just asked about; else the slot that holds it already, the first
-- empty slot (the bar's fill order), the first slot.
function P.Pref()
  if P.asking then return no end
  if P.focus and P.slots[P.focus] and P.slots[P.focus]:IsShown() then return P.slots[P.focus] end
  local b = Bar()
  local order = (WP.AutoFill and WP.AutoFill.ORDER) or {}
  for _, si in ipairs(order) do
    local s = P.slots[si[1] .. "_" .. si[2]]
    if s and s:IsShown() and P.data and Same(b.SlotData(si[1], si[2]), P.data) then return s end
  end
  for _, si in ipairs(order) do
    local s = P.slots[si[1] .. "_" .. si[2]]
    if s and s:IsShown() and not b.SlotData(si[1], si[2]) then return s end
  end
  for _, s in ipairs(slotList) do if s:IsShown() then return s end end
end
function P.Open(d)
  if InCombatLockdown() or not d then return false end
  FitPicker()
  P.data, P.asking, P.undo, P.note = d, nil, nil, nil
  P.spec = Spec()   -- 3b: every write of this picker is pinned to the specialization it opened in
  ask:Hide()
  P.Refresh()
  Restart(nil)
  if F:IsShown() then
    if Nav.MarkFresh then Nav.MarkFresh() end
  else
    F:Show()
  end
  return true
end
F:SetScript("OnHide", function()
  -- comes back with the UI: nothing is closed, so nothing is forgotten (Card.lua does the same)
  if F:IsShown() then return end
  -- 3b (item 6, the known limit): a fight's start closes this window (Core.lua); say so once instead of leaving the player
  -- wondering why A jumps. 3d: Core.lua hides it BEFORE the lockdown begins (PLAYER_REGEN_DISABLED), so the test is
  -- WP.closingForCombat (Core.lua sets it around the hide), as Card.lua's; InCombatLockdown() stays for a hide inside the fight
  if P.data and (WP.closingForCombat or InCombatLockdown()) then Say("A fight started: the pad picker closed, nothing was put on the pad.") end
  P.data, P.asking, P.undo, P.note, P.focus, P.spec = nil, nil, nil, nil, nil, nil
  ask:Hide()
end)

---------------------------------------------------------------------------
-- The pad's presses (A = the slot's OnClick through Nav; Y = P.YDown from Nav; B = Nav closes the window)
---------------------------------------------------------------------------
function P.Ask(set, i, old)
  P.asking = { set = set, i = i, old = old, spec = P.spec }
  askText:SetText(("Replace %s with %s on %s?"):format(P.Name(old), P.Name(P.data), P.SlotName(set, i)))
  ask:Show()
  P.Refresh()
  Restart(set .. "_" .. i)
  if Nav.MarkFresh then Nav.MarkFresh() end   -- Nav's new-window wait: a mashed A cannot answer it
end
local function EndAsk()
  P.asking = nil
  ask:Hide()
  P.Refresh()
end
function P.Choose(set, i)   -- A (or a left click) on a slot
  if not (F:IsShown() and P.data) or P.asking or not P.Offered(set, i) then return end
  if P.spec ~= Spec() then P.SpecChanged(); return end
  local cur = Bar().SlotData(set, i)
  local where = P.SlotName(set, i)
  if cur and Same(cur, P.data) then
    P.note = ("%s is already on %s."):format(P.Name(P.data), where)
    P.Refresh()
    return
  end
  if cur then P.Ask(set, i, cur); return end
  local r = P.Place(set, i, P.data, nil, P.spec)
  if r == "placed" then
    Say(("%s is on %s."):format(P.Name(P.data), where))
    F:Hide()
  elseif r == "spec" then
    P.SpecChanged()
  elseif r == "changed" then
    P.note = where .. " changed: nothing done."
    P.Refresh()
  elseif r == "queued" then
    F:Hide()
  end
end
yes:SetScript("OnClick", function(_, button)
  if button ~= "LeftButton" then return end   -- 3b: only A answers Yes; X (a right click) answers nothing
  local a = P.asking
  if not (a and P.data) then return end
  local d = P.data
  EndAsk()
  local r = P.Place(a.set, a.i, d, a.old, a.spec)
  local where = P.SlotName(a.set, a.i)
  if r == "placed" then
    Say(("%s is on %s (it replaced %s)."):format(P.Name(d), where, P.Name(a.old)))
    F:Hide()
  elseif r == "queued" then
    F:Hide()
  elseif r == "spec" then
    P.SpecChanged()
  else
    P.note = where .. " changed meanwhile: nothing replaced."
    P.Refresh()
  end
end)
no:SetScript("OnClick", function(_, button)
  if button ~= "LeftButton" then return end
  local a = P.asking
  EndAsk()
  if a then Restart(a.set .. "_" .. a.i) end
end)
-- Y on a filled slot: clear it at once; on an empty slot just cleared (UNDO_S): put it back.
function P.Clear(set, i)
  if not P.Offered(set, i) then return end
  if P.spec ~= Spec() then P.SpecChanged(); return end
  local cur = Bar().SlotData(set, i)
  local u = P.undo
  local where = P.SlotName(set, i)
  if cur then
    local r = P.Place(set, i, nil, cur, P.spec)
    if r == "spec" then P.SpecChanged(); return end
    if r == "placed" then
      P.undo = { set = set, i = i, d = cur, spec = P.spec, untilT = GetTime() + P.UNDO_S }
      P.note = nil
      Say(("Cleared %s from %s."):format(P.Name(cur), where))
    end
  elseif u and u.set == set and u.i == i and GetTime() < u.untilT then
    local r = P.Place(set, i, u.d, nil, u.spec)
    P.undo = nil
    if r == "spec" then P.SpecChanged(); return end
    if r == "placed" then
      P.note = ("%s is back on %s."):format(P.Name(u.d), where)
      Say(P.note)
    end
  else
    P.note = where .. " is empty."
  end
  P.Refresh()
end
-- Y's key-down from Nav (Active only). true = taken (Nav does nothing else with it).
function P.YDown()
  if F:IsShown() and Nav.root == F then
    if Nav.Fresh and Nav.Fresh() then return true end   -- the new-window wait (a mashed Y)
    if P.asking then return true end
    local n = Nav.cur
    if n and n.pickerSlot then P.Clear(n.set, n.i) end
    return true
  end
  local idx, book, passive = P.SpellOf(Nav.cur)
  if idx then P.FromSpell(idx, book, passive); return true end
  return false
end

---------------------------------------------------------------------------
-- Where it opens from
---------------------------------------------------------------------------
local function Under(n, rootName)
  local f, depth = n, 0
  while f and depth < 8 do
    if f.GetName and f:GetName() == rootName then return true end
    f, depth = f.GetParent and f:GetParent(), depth + 1
  end
  return false
end
-- A spellbook button's spell: index, book type, passive (CoA's own buttons, or the stock SpellButton<i>), else nil.
function P.SpellOf(n)
  if type(n) ~= "table" then return nil end
  local idx, book = rawget(n, "spell"), rawget(n, "bookType")
  if type(idx) == "number" and type(book) == "string" and Under(n, "AscensionSpellbookFrame") then
    return idx, book, rawget(n, "isPassive") == true
  end
  local name = n.GetName and n:GetName()
  local sbf = _G.SpellBookFrame
  if name and name:find("^SpellButton%d+$") and type(_G.SpellBook_GetSpellID) == "function"
     and type(sbf) == "table" and sbf.IsVisible and sbf:IsVisible() then
    local id = _G.SpellBook_GetSpellID(n:GetID())
    if type(id) == "number" and id > 0 then return id, sbf.bookType or BOOKTYPE_SPELL or "spell", false end
  end
  return nil
end
function P.SpellData(idx, book, passive)   -- the slot data, or nil, the line that refuses it
  if book == (BOOKTYPE_PET or "pet") then return nil, "Pet abilities can't go on the controller bar yet." end
  local name = GetSpellName and GetSpellName(idx, book)
  if not name then return nil, nil end
  if passive or (IsPassiveSpell and IsPassiveSpell(idx, book)) then return nil, ("Passive: nothing to press (%s)."):format(name) end
  return { kind = "spell", name = name, icon = GetSpellTexture and GetSpellTexture(idx, book) }
end
function P.FromSpell(idx, book, passive)
  local d, why = P.SpellData(idx, book, passive)
  if not d then if why then Say(why) end; return false end
  return P.Open(d)
end
-- A bag item's slot data, or nil, the line that refuses it.
function P.ItemData(n)
  if type(GetContainerNumSlots) ~= "function" or type(GetContainerItemLink) ~= "function" then return nil, nil end
  if not Nav.BagSlot then return nil, nil end
  local bag, slot = Nav.BagSlot(n)
  if not bag then return nil, nil end
  local link = GetContainerItemLink(bag, slot)
  local id = link and tonumber(link:match("item:(%d+)"))
  if not id then return nil, nil end
  local use = (GetItemSpell and GetItemSpell(link)) or (IsEquippableItem and IsEquippableItem(link))
  if not use then return nil, ("Nothing to press: %s has no use."):format(link) end
  return { kind = "item", id = id, icon = (GetItemIcon and GetItemIcon(id)) or nil }
end
function P.FromBag()   -- L3 in the bags (Nav.lua's WowPadNavDestroy)
  if InCombatLockdown() then return false end
  local d, why = P.ItemData(Nav.cur)
  if not d then if why then Say(why) end; return false end
  return P.Open(d)
end

---------------------------------------------------------------------------
-- What Nav shows (the hint bar, the badge on the gold box)
---------------------------------------------------------------------------
-- The "put on pad" button for the selected control: key, text (nil = none). Only where the press acts: a spell that is not
-- passive or a pet's, a bag item with a use, while the item menu (upstream) does not hold L3.
function P.HintFor(n, root)
  if not n or root == F then return nil end
  local idx, book, passive = P.SpellOf(n)
  if idx then
    if book == (BOOKTYPE_PET or "pet") or passive or (IsPassiveSpell and IsPassiveSpell(idx, book)) then return nil end
    return "Y", "Put on pad"
  end
  if WP.ItemMenuHasActions and WP.ItemMenuHasActions() then return nil end
  if P.ItemData(n) then return "L3", "Put on pad" end
  return nil
end
-- The picker's own hint bar.
function P.Hints()
  if P.asking then return { { key = "A", text = "Select" }, { key = "B", text = "Close" } } end
  local n = Nav.cur
  local out = {}
  if n and n.pickerSlot then
    local d = Bar().SlotData(n.set, n.i)
    local u = P.undo
    if d and P.data and Same(d, P.data) then out[#out + 1] = { key = "A", text = "Already here" }
    elseif d then out[#out + 1] = { key = "A", text = "Replace (asks first)" }
    else out[#out + 1] = { key = "A", text = "Put here" } end
    if d then out[#out + 1] = { key = "Y", text = "Clear" }
    elseif u and u.set == n.set and u.i == n.i and GetTime() < u.untilT then out[#out + 1] = { key = "Y", text = "Undo" } end
  else
    out[#out + 1] = { key = "A", text = "Select" }
  end
  out[#out + 1] = { key = "B", text = "Close" }
  return out
end

-- 3b (BLOCKER 3): the specialization changed (or a write met another one): the open picker, its question, its undo and every queued
-- entry of the old spec are void; nothing is written to the other spec's slots
function P.SpecChanged()
  local open = F:IsShown() and P.data
  P.asking, P.undo = nil, nil
  ask:Hide()
  local cur = Spec()
  for key, q in pairs(P.queue) do
    if q.spec ~= nil and q.spec ~= cur then
      P.queue[key] = nil
      Say(("The specialization changed: %s was not put on %s."):format(P.Name(q.d), P.SlotName(q.set, q.i)))
    end
  end
  if open then
    F:Hide()   -- (OnHide forgets the picker's data; not in a fight: that line is the fight's)
    Say("Your specialization changed: the pad picker closed, nothing was put on the pad.")
  end
end
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
ev:SetScript("OnEvent", function(_, event)
  if event == "ACTIVE_TALENT_GROUP_CHANGED" then P.SpecChanged() else P.RunQueue() end
end)
local acc = 0
F:SetScript("OnUpdate", function(_, elapsed)   -- the undo line ends after UNDO_S
  acc = acc + (elapsed or 0)
  if acc < 0.25 then return end
  acc = 0
  if P.undo and GetTime() >= P.undo.untilT then P.undo = nil; P.Refresh() end
end)
