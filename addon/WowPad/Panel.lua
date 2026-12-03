-- Interface options: Esc > Interface > AddOns > Controller, or /wp options. The owner (2026-11-17): « we probably need a
-- controller support tab in the interface menu ».
--  * Every controller setting a player may want to change that applies AT ONCE: the button names (Xbox / PlayStation),
--    the button prompts, X also attacks, the LB / RB swap, the on-screen keyboard, the crosshair dot and its tooltips,
--    the status label (on / off; unlock to move it = /wp move), the first-run card and the Controller Map. Each change is
--    written at once to WowPad's own saved variables (WowPadDB), so a /reload keeps it. Nothing here reads or writes ElvUI.
--    change it (Esc > Interface > Controls, the game's own page); builds 2w / 2x put its value back after the game's Controls page and
--    AutoLoot.lua to write it (the one explicit act; the same as /wp autoloot on | off). The one-time turn-on for new characters is gone.
--    WowPadCharDB.autoPlace through AutoFill.lua; 2x reduced had removed it with its learn rule), with one help line.
--  * Settings the DLL reads at a /reload (stick speeds, invert, peek delay, healer mode, walk / run, smooth camera, the
--    utility ring) cannot apply at once: they stay on the sub-pages "Sticks" and "Bars" (Options.lua), listed under
--    Controller.
--  * Pad: only check boxes and buttons (the kinds of control the gold box walks, Nav.lua). A changes the selected box; B
--    is the Interface window's Cancel. Okay / Cancel / Defaults do nothing on this page (its changes are already saved).
--    this page IS that tab (since 2w). 3i adds the rows still missing: « Rumble » (WowPadDB.rumble, Rumble.lua; = /wp rumble),
--    « Auto loot » (build 3o: the game's setting itself, written only by the player's tick; = /wp autoloot on | off), and the two pointer toggles that had no page entry
--    (WowPadDB.windowPointer: the gold pointer in windows; WowPadDB.drawPointer: the gold pointer in pointer mode, R3). Every
--    saved key is the one the add-on already used, so nobody's settings change. Button names: the PlayStation art exists
--    (Textures/btn_ps_*.tga) for the face buttons; the other buttons are named in words in both styles.

local WP = WowPad
local P = CreateFrame("Frame", "WowPadPanel", UIParent)
P.name = "Controller"
P:Hide()
WP.ControllerPanel = P   -- registered by Options.lua (before its sub-pages "Sticks" and "Bars")

local AUTOLOOT = "autoLootDefault"
local controls, buttons, built = {}, {}, false
local autoLootLine

-- nothing to do here.
P.okay = function() end
P.cancel = function() end
P.default = function() end

-- The current auto loot value, read only (GetCVar under pcall: a client without the setting shows no value).
function P.AutoLootText()
  local ok, v = pcall(GetCVar, AUTOLOOT)
  local now = (ok and v == "1" and "on") or (ok and v == "0" and "off") or nil
  return "Auto loot: Esc > Interface > Controls" .. (now and (" (now " .. now .. ")") or "")
end

function P.Refresh()
  if not built then return end
  for _, c in ipairs(controls) do c:SetChecked(c.get() and true or false) end
  for _, b in ipairs(buttons) do if b.label then b:SetText(b.label()) end end
  if autoLootLine then autoLootLine:SetText(P.AutoLootText()) end
end
P.refresh = P.Refresh

local function Check(name, label, tip, x, y, get, set, keys)
  local c = CreateFrame("CheckButton", name, P, "InterfaceOptionsCheckButtonTemplate")
  c:SetPoint("TOPLEFT", x, y)
  local t = _G[name .. "Text"]
  if keys then
    WP.KeyText(t, label, true)
    -- a label with a button picture draws high: keep it level with its box (as the old options page did)
    t:ClearAllPoints()
    t:SetPoint("LEFT", c, "RIGHT", 0, 1 + WP.IconNudge(t:GetText()))
  else
    t:SetText(label)
  end
  c.tooltipText = tip
  c.get = get
  c:SetScript("OnClick", function(self)
    -- click reaches a disabled box's script): the tick the click drew is put back from the saved value
    if c.unavailable then P.Refresh(); return end
    set(self:GetChecked() and true or false)
    P.Refresh()
  end)
  controls[#controls + 1] = c
  return c
end

local function Button(name, label, x, y, w, fn)
  local b = CreateFrame("Button", name, P, "UIPanelButtonTemplate")
  b:SetSize(w or 190, 22)
  b:SetPoint("TOPLEFT", x, y)
  if type(label) == "function" then b.label = label; b:SetText(label()) else b:SetText(label) end
  b:SetScript("OnClick", fn)
  buttons[#buttons + 1] = b
  return b
end

local function Header(text, x, y)
  local h = P:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  h:SetPoint("TOPLEFT", x, y)
  h:SetText(text)
  return h
end

local function Note(text, x, y, w)
  local n = P:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  n:SetPoint("TOPLEFT", x, y)
  n:SetWidth(w)
  n:SetJustifyH("LEFT")
  n:SetText(text)
  return n
end

-- Close the Interface window, then open something of WowPad's (the status label to drag, the card, the map).
local function LeaveOptions()
  if InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then InterfaceOptionsFrame:Hide() end
end

-- other notes). Radio-style check boxes: the gold box walks check boxes and buttons.
local function BuildInterfaceSection(L, w, top)
  top = top or -386
  Header("Interface", L, top)
  for k, spec in ipairs({
    { "auto", "Automatic",
      "The pad interface (cross bar, button legend, the keyboard bars faded) appears when you press a pad button; the keyboard "
      .. "interface is back when you use the mouse or a key. In a fight only the fading changes at once." },
    { "pad", "Always pad", "Always the pad interface, whatever you use." },
    { "keyboard", "Always keyboard", "Always the keyboard interface: the cross bar and the legend never show." },
  }) do
    Check("WowPadPanelUI" .. spec[1], spec[2], spec[3], L, top - 18 - (k - 1) * 24,
      function() return WP.UI and WP.UI.Lock and WP.UI.Lock() == spec[1] or false end,
      function() if WP.UI and WP.UI.SetLock then WP.UI.SetLock(spec[1]) end end)
  end
  Note("Type /wp edit to move the action buttons and button guide. Use their + and - controls to change size.", L + 4, top - 94, w - 2 * L)
end

local function Build()
  built = true
  local L = 16
  -- the page's width: its own (anchored to the window's page area), else that area's, else its edges; else the stock 415
  local w = P:GetWidth()
  local box = InterfaceOptionsFramePanelContainer
  if (type(w) ~= "number" or w < 400) and box and box.GetWidth then w = box:GetWidth() end
  if type(w) ~= "number" or w < 400 then
    local l, r = P:GetLeft(), P:GetRight()
    if l and r then w = r - l end
  end
  if type(w) ~= "number" or w < 400 then w = 415 end
  local R = math.max(220, math.floor(w / 2) + 4)   -- the second column: half the page (this client's page is ~620 wide)
  local NW = math.max(170, w - R - 20)              -- note width in the second column

  local title = P:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", L, -16)
  title:SetText("Controller")
  local sub = P:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  WP.KeyText(sub, "Changes apply at once and are kept. With the controller: D-pad to move, {A} to change, {B} to leave.", true, 14)

  -- Left column: buttons and the crosshair
  Header("Buttons", L, -64)
  Check("WowPadPanelXbox", "Xbox names (A B X Y)",
    "The names and pictures of the buttons everywhere: on the controller bar, in every hint, on the first-run card.",
    L, -82, function() return WP.ButtonStyle() == "xbox" end, function() WP.SetButtonStyle("xbox") end)
  Check("WowPadPanelPS", "PlayStation names",
    "Cross, Circle, Square and Triangle, L1 / R1, L2 / R2, Share and Options instead of the Xbox names.",
    L, -106, function() return WP.ButtonStyle() == "ps" end, function() WP.SetButtonStyle("ps") end)
  Check("WowPadPanelPrompts", "Show the button to press",
    "The button that acts, shown where it acts: X beside the crosshair dot, A / B / LB / RB in windows, the set names on "
    .. "the controller bar.",
    L, -130, function() return WowPadDB.buttonPrompts ~= false end,
    function(v)
      WowPadDB.buttonPrompts = v
      if WP.Bar and WP.Bar.ShowSetLabels then WP.Bar.ShowSetLabels(v) end
    end)
  Check("WowPadPanelXAttack", "{X} also starts auto attack",
    "X talks, loots and opens; on an enemy it also starts attacking.",
    L, -154, function() return WowPadDB.xAttack ~= false end,
    function(v) WowPadDB.xAttack = v; if WP.RefreshInteract then WP.RefreshInteract() end end, true)
  Check("WowPadPanelSwap", "Swap {LB} / {RB} targeting",
    "LB targets enemies and RB targets friends. In windows LB / RB still switch tabs. In a fight it changes when the "
    .. "fight is over.",
    L, -178, function() return WowPadDB.swapBumpers == true end,
    function(v) WowPadDB.swapBumpers = v; if WP.RefreshInteract then WP.RefreshInteract() end end, true)
  Check("WowPadPanelKeyboard", "On-screen keyboard",
    "Back + A opens the on-screen keyboard above the chat. Off: Back + A opens the normal chat box.",
    L, -202, function() return WowPadDB.keyboard ~= false end,
    function(v)
      WowPadDB.keyboard = v
      if not v and WP.Keyboard and WP.Keyboard:IsShown() then WP.Keyboard:Hide() end
    end)
  Header("Crosshair", L, -238)
  Check("WowPadPanelCross", "Show the crosshair dot",
    "A dot in the middle of the screen while the right stick turns the camera.",
    L, -256, function() return WowPadDB.crosshair ~= false end, function(v) WowPadDB.crosshair = v end)
  Check("WowPadPanelPeek", "Tooltips under the dot",
    "When the right stick rests, the camera pauses a moment so the game shows the tooltip of what is under the dot (and "
    .. "X can use it). Turning it off is experimental: the camera can jump after closing a window.",
    L, -280, function() return WowPadDB.peek ~= false end, function(v) WowPadDB.peek = v end)
  Check("WowPadPanelWinPointer", "Gold pointer in windows",
    "In a window, a gold diamond on the pointer that the right stick moves. Off: the game's own arrow.",
    L, -304, function() return WowPadDB.windowPointer ~= false end, function(v) WowPadDB.windowPointer = v end)
  Check("WowPadPanelDrawPointer", "Gold pointer in pointer mode ({R3})",
    "Pointer mode (R3): a gold diamond on the pointer. Off: the game's own arrow.",
    L, -328, function() return WowPadDB.drawPointer ~= false end, function(v) WowPadDB.drawPointer = v end, true)

  -- Right column: help and comfort, the status label
  Header("Help", R, -64)
  autoLootLine = Note(P.AutoLootText(), R + 4, -84, NW)
  -- (AutoLoot.lua AL.Set; the same as /wp autoloot on | off). WowPad writes that setting nowhere else.
  Check("WowPadPanelAutoLootOnce", "Auto loot (the game's setting)",
    "Ticked: a body's loot is taken at once. This box and /wp autoloot on | off are the only ways WowPad changes it; "
    .. "the game's own box (Esc > Interface > Controls) works as always.",
    R, -100, function() return WP.AutoLoot and WP.AutoLoot.IsOn and WP.AutoLoot.IsOn() or false end,
    function(v) if WP.AutoLoot and WP.AutoLoot.Set then WP.AutoLoot.Set(v) end end)
  Check("WowPadPanelPlace", "Put new abilities on the controller bar",
    "A newly learned ability (not a passive one) goes to the first free slot of the controller bar, with one line in "
    .. "chat. Nothing is moved or replaced. In a fight it waits until the fight is over.",
    R, -124, function() return WP.AutoFill and WP.AutoFill.AutoPlaceOn and WP.AutoFill.AutoPlaceOn() or false end,
    function(v) if WP.AutoFill and WP.AutoFill.SetAutoPlace then WP.AutoFill.SetAutoPlace(v) end end)
  Note("New abilities go on the next free slot. This character only.", R + 26, -150, NW - 26)
  Button("WowPadPanelCard", "Show the controller card", R + 4, -170, 190, function()
    LeaveOptions()
    if WP.ShowCard then WP.ShowCard(true) end
  end)
  Button("WowPadPanelMap", "Show the Controller Map", R + 4, -196, 190, function()
    LeaveOptions()
    if WP.ShowInfo then WP.ShowInfo() end
  end)
  Header("Status label", R, -232)
  Check("WowPadPanelStatus", "Show the status label",
    "A line at the top of the screen: controller or mouse, the action set, camera or pointer. For finding faults.",
    R, -250, function() return WowPadDB.showStatus == true end,
    function(v) WowPadDB.showStatus = v; if WP.UpdateStatus then WP.UpdateStatus() end end)
  Button("WowPadPanelMove",
    function() return (WP.StatusMoving and WP.StatusMoving()) and "Lock the status label" or "Move the status label" end,
    R + 4, -276, 190, function()
      local on = WP.StatusMove and WP.StatusMove()
      WP.Print(on and "Status label unlocked: drag it, then type /wp move again to lock it."
                   or "Status label locked: it no longer takes the mouse.")
      if on then LeaveOptions() end
      P.Refresh()
    end)
  Note("The label never takes the mouse. To move it: this button (or /wp move), drag it with the mouse, then /wp move "
    .. "again.", R + 4, -304, NW)

  Note("More under Controller in the list on the left: Sticks (stick and camera speeds, healer mode, walk / run; these "
    .. "need Apply) and Bars (bar size and layout, lite bar, extra bars).", L, -384, w - 2 * L)
  BuildInterfaceSection(L, w, -420)
end

-- (the page shows again after the game's Controls page was used in the same visit: its auto loot line is read again here)
P:SetScript("OnShow", function()
  if not built then Build() end
  P.Refresh()
end)
-- (styles: WP.KeyText labels follow the button style by themselves, Glyphs.lua)
table.insert(WP.styleHooks, function() if built and P:IsShown() then P.Refresh() end end)
