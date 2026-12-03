-- Keyboard.lua - a simple on-screen keyboard above the chat window, also used
-- for text fields (auction house search, mail, ...).
--
-- WoW's chat box takes every key while it has focus, so the pad can't drive
-- it. Instead you type into this keyboard and WowPad hands the finished line
-- to the chat box to send (slash commands like /w name or /p work too).
--
-- Opening: Back + A (the DLL sends Enter, the game focuses the chat box, and
-- in controller mode we swap that for this keyboard). Out of combat only, like
-- the other menus. Navigated by Nav.lua like any window:
--   D-pad: move   A: type   X: type as capital   Y: space   B: delete (empty: close)
--
-- Text fields: A on a field in a window opens the keyboard under it (WP.OpenKeyboardFor).
-- What you type goes into the field as you type; Back + A (or A on Send) = Enter in
-- that field (the auction house searches), B on an empty line closes. Number
-- fields only take digits.

local WP = WowPad

local ROWS = {
  { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" },
  { "q", "w", "e", "r", "t", "y", "u", "i", "o", "p" },
  { "a", "s", "d", "f", "g", "h", "j", "k", "l", "'" },
  { "z", "x", "c", "v", "b", "n", "m", ",", ".", "/" },
}
local SHIFTED = {
  ["1"] = "!", ["2"] = "@", ["3"] = "#", ["4"] = "$", ["5"] = "%", ["6"] = "^", ["7"] = "&",
  ["8"] = "*", ["9"] = "(", ["0"] = ")", ["'"] = '"', [","] = ";", ["."] = ":", ["/"] = "?",
}
local CHANNELS = {
  { type = "SAY",     label = "Say" },
  { type = "PARTY",   label = "Party" },
  { type = "GUILD",   label = "Guild" },
  { type = "RAID",    label = "Raid" },
  { type = "WHISPER", label = "Reply" },
}
local KEY, GAP, PAD = 30, 3, 10
local MAXLEN = 255

local K      -- the keyboard frame: built on first use only (Build below)
local line   -- its text line
local M = {} -- its functions, copied onto the frame when it's built
local text, shift, chan = "", false, 1
local field, fieldOrig, fieldDone, chatText   -- text-field mode (nil = chat)

local function Channel()
  local c = CHANNELS[chan]
  local target
  if c.type == "WHISPER" then
    target = ChatEdit_GetLastTellTarget and ChatEdit_GetLastTellTarget()
    if target == "" then target = nil end
  end
  return c, target
end

local keys = {}
local function Redraw()
  if field then
    local shown = #text > 48 and ("..." .. text:sub(-45)) or text
    line:SetText("|cffffd100>|r " .. shown .. "|cffffd100_|r")
  else
  local c, target = Channel()
  local info = ChatTypeInfo and ChatTypeInfo[c.type]
  local col = info and ("|cff%02x%02x%02x"):format(info.r * 255, info.g * 255, info.b * 255) or "|cffffffff"
  local label = c.type == "WHISPER" and ("To " .. (target or "?")) or c.label
  -- Show the end of long lines.
  local shown = #text > 48 and ("..." .. text:sub(-45)) or text
  line:SetText(col .. "[" .. label .. "]|r " .. shown .. "|cffffd100_|r")
  end
  for _, b in ipairs(keys) do
    if b.char then
      local ch = b.char
      if shift then ch = SHIFTED[ch] or ch:upper() end
      b:SetText(ch)
    end
  end
  if K.shiftKey then K.shiftKey:SetText(shift and "|cffffd100SHIFT|r" or "Shift") end
end

-- Longest line: the field's own limit in field mode.
local function MaxLen()
  local m = field and field.GetMaxLetters and field:GetMaxLetters() or 0
  return (m and m > 0) and math.min(m, MAXLEN) or MAXLEN
end
-- Field mode: the field shows what you type straight away.
local function Changed()
  if field then field:SetText(text) end
  Redraw()
end

local function Type(ch, capital)
  if #text >= MaxLen() then return end
  if capital or shift then ch = SHIFTED[ch] or ch:upper() end
  if field and field.IsNumeric and field:IsNumeric() and not ch:find("^%d$") then return end
  text = text .. ch
  shift = false
  Changed()
end

function M.Space()
  if field and field.IsNumeric and field:IsNumeric() then return end
  if #text < MaxLen() then text = text .. " "; Changed() end
end
function M.Delete()
  if text == "" then fieldDone = true; K:Hide() return end
  text = text:sub(1, -2)
  Changed()
end
function M.IsField() return field ~= nil end
-- LB / RB: next / previous channel (Reply only when someone has whispered you).
function M.Page(step)
  if field then return end
  for _ = 1, #CHANNELS do
    chan = (chan - 1 + step) % #CHANNELS + 1
    local c, target = Channel()
    if c.type ~= "WHISPER" or target then break end
  end
  Redraw()
end

-- Hand the line to the chat box and send it: it handles channels, whisper
-- targets and slash commands exactly as if you had typed it.
function M.Send()
  if field then                          -- text field: Enter in that field
    local f = field
    f:SetText(text)
    fieldDone = true
    K:Hide()
    local onEnter = f:GetScript("OnEnterPressed")
    if onEnter then onEnter(f) end
    return
  end
  local msg = text:gsub("^%s+", ""):gsub("%s+$", "")
  if msg == "" then K:Hide() return end
  local c, target = Channel()
  local eb = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or _G.ChatFrame1EditBox or _G.ChatFrameEditBox
  if eb and ChatEdit_SendText then
    eb:SetAttribute("chatType", c.type)
    if target then eb:SetAttribute("tellTarget", target) end
    eb:SetText(msg)
    ChatEdit_SendText(eb, 0)
    eb:SetText("")
  elseif msg:sub(1, 1) ~= "/" then
    SendChatMessage(msg, c.type, nil, target)
  end
  text, shift = "", false
  K:Hide()
end

---------------------------------------------------------------------------
-- Build (first use only; never when the keyboard option is off)
---------------------------------------------------------------------------
local function Build()
  if K then return end
  K = CreateFrame("Frame", "WowPadKeyboard", UIParent)
  K:SetFrameStrata("DIALOG")
  K:EnableMouse(true)
  K:SetClampedToScreen(true)
  K:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  K:SetSize(PAD * 2 + 10 * KEY + 9 * GAP, PAD * 2 + 26 + 5 * (KEY + GAP))
  K:Hide()
  table.insert(WP.overlays, K)
  tinsert(UISpecialFrames, "WowPadKeyboard")   -- Esc (Back + B) closes it
  -- Leaving field mode: closed without Start (Esc) puts the field back as it
  -- was; the chat line you had started comes back.
  K:SetScript("OnHide", function()
    if not field then return end
    if not fieldDone then field:SetText(fieldOrig or "") end
    field, fieldOrig = nil, nil
    text, shift = chatText or "", false
    chatText = nil
  end)

  -- Version label above the top-right corner.
  local ver = K:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  ver:SetPoint("BOTTOMRIGHT", K, "TOPRIGHT", -4, 2)
  ver:SetText("WowPad " .. ((GetAddOnMetadata and GetAddOnMetadata("WowPad", "Version")) or ""))

  -- Text line: [Channel] what you typed|
  line = K:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
  line:SetPoint("TOPLEFT", PAD, -PAD - 4)
  line:SetPoint("TOPRIGHT", -PAD, -PAD - 4)
  line:SetJustifyH("LEFT")

  ---------------------------------------------------------------------------
  -- Keys
  ---------------------------------------------------------------------------
  local function MakeKey(name, label, w, onClick)
    local b = CreateFrame("Button", name, K, "UIPanelButtonTemplate")
    b:SetSize(w, KEY)
    b:SetText(label)
    b:RegisterForClicks("AnyUp")
    b:SetScript("OnClick", onClick)
    keys[#keys + 1] = b
    return b
  end

  local top = -PAD - 26
  for r, row in ipairs(ROWS) do
    for c, ch in ipairs(row) do
      local b = MakeKey("WowPadKeyboardKey" .. r .. "_" .. c, ch, KEY, function(_, button)
        Type(ch, button == "RightButton")          -- X (right-click) = capital
      end)
      b.char = ch
      b:SetPoint("TOPLEFT", PAD + (c - 1) * (KEY + GAP), top - (r - 1) * (KEY + GAP))
    end
  end
  local function unit(n) return n * KEY + (n - 1) * GAP end
  local y = top - 4 * (KEY + GAP)
  K.shiftKey = MakeKey("WowPadKeyboardShift", "Shift", unit(2), function() shift = not shift; Redraw() end)
  K.shiftKey:SetPoint("TOPLEFT", PAD, y)
  local space = MakeKey("WowPadKeyboardSpace", "Space", unit(4), function() M.Space() end)
  space:SetPoint("TOPLEFT", PAD + 2 * (KEY + GAP), y)
  local del = MakeKey("WowPadKeyboardDelete", "Delete", unit(2), function() M.Delete() end)
  del:SetPoint("TOPLEFT", PAD + 6 * (KEY + GAP), y)
  -- click (capital letters): it must never send the draft. The other keys keep both buttons (X on Shift / Space / Delete is harmless).
  local send = MakeKey("WowPadKeyboardSend", "Send", unit(2), function(_, button) if button == nil or button == "LeftButton" then M.Send() end end)
  send:SetPoint("TOPLEFT", PAD + 8 * (KEY + GAP), y)
  K.deleteKey, K.firstKey = del, _G["WowPadKeyboardKey2_1"]   -- used by Nav.lua

  -- Copy M's functions onto the frame (Nav.lua and Radial.lua call them).
  for k, v in pairs(M) do K[k] = v end
  WP.Keyboard = K
end

function M.Open(initial)
  if InCombatLockdown() then WP.Print("The keyboard isn't available in combat.") return end
  Build()
  if initial and initial ~= "" then text = initial end
  K:ClearAllPoints()
  local cf = DEFAULT_CHAT_FRAME or ChatFrame1
  if cf then K:SetPoint("BOTTOMLEFT", cf, "TOPLEFT", -6, 30) else K:SetPoint("BOTTOM", 0, 200) end
  Redraw()
  K:Show()
end

-- Text field (A on a field in a window): type into it, Back + A (or the Send key) = Enter there.
function M.OpenFor(eb)
  if InCombatLockdown() then return end
  Build()
  if K:IsShown() then fieldDone = true; K:Hide() end   -- leave whatever was open
  chatText = text
  field, fieldOrig, fieldDone = eb, eb:GetText() or "", false
  text, shift = fieldOrig, false
  if eb.ClearFocus then eb:ClearFocus() end
  K:ClearAllPoints()
  K:SetPoint("TOPLEFT", eb, "BOTTOMLEFT", -8, -6)
  Redraw()
  K:Show()
end

-- The keyboard stays open when you use the mouse or a touchpad (Steam Deck):
-- its keys are ordinary buttons you can click (right-click = capital).

---------------------------------------------------------------------------
-- Back + A: the DLL presses Enter, which focuses the chat box. In controller
-- mode, take over: close the box and open (or, if open, send) the keyboard.
---------------------------------------------------------------------------
local function Hook(box)
  if not box or box.wowpadKeyboard then return end
  box.wowpadKeyboard = true
  box:HookScript("OnEditFocusGained", function(self)
    if WowPadDB and WowPadDB.keyboard == false then return end   -- option off: normal chat box
    -- Real Enter in desktop mode with the keyboard open: continue in the
    -- normal chat box with what you typed so far.
    if WP.mode ~= "controller" then
      if K and K:IsShown() then
        if text ~= "" then self:SetText(text) end
        text, shift = "", false
        K:Hide()
      end
      return
    end
    -- Back + A is one paged Enter that the add-on's own binding takes: WP.PadEnter, below; it never focuses a chat box), so the keyboard
    -- and mouse get control back and the box stays open for typing. No time mark any more: 3m's 0.75 s mark let a physical Enter that came
    -- just after the pad's signal close the person's own chat box. The one exception is the box the add-on itself opens for the
    -- « keyboard off » player (WP.PadEnter's fallback, flagged for the length of that one call).
    if WP.padOpeningChat then return end
    if WP.ForceDesktop then WP.ForceDesktop(true) end
  end)
  -- but NEVER OnKeyDown / OnKeyUp: 2n-2r's hook here (the DLL's F6 typed into the box closed it and gave the pad back) never
  -- ran, so it is gone, with the F6 counting it relied on. The add-on learns about typing from OnChar instead (WP.WatchTyping).
  WP.WatchTyping(box)
end

-- key of its own at the game window (src/hooks.h), so every OnChar an edit box raises is a person's key. In controller mode
-- the keyboard is given back at once (WP.ForceDesktop; the DLL tells "desktop" too, after the pause in typing, but its F7 + F6
-- goes into that same focused box, where no binding hears it). Watched: the chat boxes (hooked at login) and any other box
-- that takes the keyboard (GetCurrentKeyBoardFocus, polled every 0.2 s: a mail subject, a search box). WP.editFocus = the
-- box that has the keyboard now (nil = none), WP.typedAt = GetTime() of the last character a person typed.
function WP.WatchTyping(box)
  if not box or box.wowpadTyping or not box.HookScript then return end
  box.wowpadTyping = true
  box:HookScript("OnChar", function(self, text)
    if type(text) == "string" and (text:byte(1) or 0) < 32 then return end
    WP.typedAt = GetTime()
    -- in ANY mode (2z4 / 2z5 cleared it through ForceDesktop, in controller mode only: after the add-on's own switch to desktop a
    -- typed line left it as it was)
    if WP.SetPointer then WP.SetPointer("off", "a typed character") end
    if WP.mode == "controller" and WP.ForceDesktop then WP.ForceDesktop() end
  end)
  -- one takes or gives back the keyboard (UI.MayHideUnderMouse: no bar at alpha 0 under the mouse meanwhile)
  local function Look() if WP.UI and WP.UI.Update then WP.UI.Update() end end
  box:HookScript("OnEditFocusGained", function(self) WP.editFocus = self; Look() end)
  box:HookScript("OnEditFocusLost", function(self) if WP.editFocus == self then WP.editFocus = nil end; Look() end)
end
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
  Hook(_G.ChatFrameEditBox)
  for i = 1, NUM_CHAT_WINDOWS or 10 do Hook(_G["ChatFrame" .. i .. "EditBox"]) end
end)
do
  local poll = CreateFrame("Frame", "WowPadTypingWatch")
  local t = 0
  poll:SetScript("OnUpdate", function(_, elapsed)
    t = t + elapsed
    if t < 0.2 then return end
    t = 0
    local f = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
    if f and not f.wowpadTyping and f.IsObjectType and f:IsObjectType("EditBox") then
      WP.WatchTyping(f)
      WP.editFocus = f
      if WP.UI and WP.UI.Update then WP.UI.Update() end
    elseif not f then
      WP.editFocus = nil
    end
  end)
end

-- header binds to WowPadPadEnter while the add-on listens: the overlay opens, or sends what it holds, HERE. That Enter is consumed by the
-- binding (it opens no chat box); a physical Enter is never the trigger and nothing is marked in time. Controller mode and the keyboard
-- option on, out of combat (in a fight nothing opens: review S4). With the keyboard option OFF the player wants the normal chat box:
-- opened here with the game's own call (no synthetic key).
function WP.PadEnter()
  if WP.mode ~= "controller" then return end
  if WowPadDB and WowPadDB.keyboard == false then   -- (before the combat check: 3m opened the normal chat box in a fight for this player too)
    if ChatFrame_OpenChat then
      WP.padOpeningChat = true
      pcall(ChatFrame_OpenChat, "")
      WP.padOpeningChat = nil
    end
    return
  end
  if InCombatLockdown() then return end
  Build()
  if K:IsShown() then M.Send() else M.Open("") end
end

-- For other parts of WowPad (and tests): open the keyboard if it's enabled.
function WP.OpenKeyboardFor(eb)
  if WowPadDB and WowPadDB.keyboard == false then return false end
  M.OpenFor(eb)
  return true
end

function WP.OpenKeyboard(initial)
  if WowPadDB and WowPadDB.keyboard == false then return end
  M.Open(initial)
end
