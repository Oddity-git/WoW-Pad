-- for a pad player (polish study item 10).
--  * While the game's death popup (StaticPopup which "DEATH": Release Spirit / Use Soulstone / Last Checkpoint / Death Recap,
--    this client's FrameXML/StaticPopup.lua 2834) is shown AND the pad is in use (controller mode), one line just above it:
--    « Hold A, then let go: Release Spirit » (the button the gold box is on: its own text; on Death Recap, which is no hold,
--    the line says how to reach Release Spirit). The A is a picture in the chosen style.
--    Nav.lua's rule is unchanged: those three buttons act on a HOLD of A (since build 2q, at the DLL's hold fire, 0.65 s
--  * After the release (PLAYER_ALIVE as a ghost, this client's UIParent.lua 889; a death seen in this session first), with
--    the pad in use: ONE chat line « Walk to your body (the map shows it). », once per death. A soulstone, a checkpoint or a
--    resurrection (alive, not a ghost) gives no line.
--  * A mouse / keyboard player (desktop mode) sees nothing new: the line never shows, the chat line is never written.
--  * Writes nothing of the popup's (text, size, buttons, scripts): its own frame (no mouse: no click can land on it, and
--    Nav.lua never takes it for a window or a stop), its own chat line. No setting, no binding, no secure attribute; it does
--    not read or write the pointer state (WP.pointer / WP.pointerState).
local WP = WowPad
local D = {}
WP.DeathHelp = D
D.LINE = "Hold {A}, then let go: %s"
D.REACH = "Choose %s with the D-pad, then hold {A}"
D.AFTER = "Walk to your body (the map shows it)."
D.REFRESH_S = 0.2

local function PadInUse() return WP.mode == "controller" end
-- The shown death popup, or nil.
function D.Popup()
  for i = 1, (tonumber(STATICPOPUP_NUMDIALOGS) or 4) do
    local f = _G["StaticPopup" .. i]
    if type(f) == "table" and f.IsShown and f:IsShown() and f.which == "DEATH" then return f end
  end
  return nil
end
local HOLD = { Button1 = true, Button2 = true, Button3 = true }   -- Nav.lua HOLD_POPUPS.DEATH
local function ButtonText(b)
  local t = b and b.GetText and b:GetText()
  return type(t) == "string" and t ~= "" and t or nil
end
-- What the line says for this popup now.
function D.Text(popup)
  local name = popup:GetName() or ""
  local b1 = _G[name .. "Button1"]
  local release = ButtonText(b1) or "Release Spirit"
  local Nav = WP.Nav
  local cur = Nav and Nav.root == popup and Nav.cur or nil
  local cn = cur and cur.GetName and cur:GetName()
  if cn and cn:sub(1, #name) == name then
    local suffix = cn:sub(#name + 1)
    if HOLD[suffix] then return D.LINE:format(ButtonText(cur) or release) end
    return D.REACH:format(release)
  end
  return D.LINE:format(release)
end

local line = CreateFrame("Frame", "WowPadDeathLine", UIParent)
line:SetFrameStrata("DIALOG")
line:SetHeight(26)
line:SetWidth(360)
line:EnableMouse(false)
line:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                   edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                   tile = true, tileSize = 16, edgeSize = 12,
                   insets = { left = 3, right = 3, top = 3, bottom = 3 } })
line:SetBackdropColor(0, 0, 0, 0.85)
line:Hide()
line.text = line:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
line.text:SetPoint("CENTER", line, "CENTER", 0, 0)
D.line = line

-- Show / hide / re-word the line (on the popup's show and hide, a mode change, and every D.REFRESH_S while it shows).
function D.Update()
  local p = PadInUse() and D.Popup() or nil
  if not p then
    if line:IsShown() then line:Hide() end
    D.raw = nil
    return
  end
  local raw = D.Text(p)
  if raw ~= D.raw or D.anchor ~= p then
    D.raw, D.anchor = raw, p
    if WP.KeyText then WP.KeyText(line.text, raw, true) else line.text:SetText((raw:gsub("[{}]", ""))) end
    local w = line.text.GetStringWidth and line.text:GetStringWidth() or 300
    line:SetWidth(math.max(200, (tonumber(w) or 300) + 24))
    line:ClearAllPoints()
    line:SetPoint("BOTTOM", p, "TOP", 0, 4)   -- above it: Nav's hint bar goes below the window
  end
  if not line:IsShown() then line:Show() end
end
local acc = 0
line:SetScript("OnUpdate", function(_, elapsed)
  acc = acc + elapsed
  if acc < D.REFRESH_S then return end
  acc = 0
  D.Update()
end)

local hooked = {}
local function HookPopups()
  for i = 1, (tonumber(STATICPOPUP_NUMDIALOGS) or 4) do
    local f = _G["StaticPopup" .. i]
    if type(f) == "table" and f.HookScript and not hooked[f] then
      hooked[f] = true
      f:HookScript("OnShow", D.Update)
      f:HookScript("OnHide", D.Update)
    end
  end
end
HookPopups()
if WP.modeHooks then table.insert(WP.modeHooks, function() D.Update() end) end
if WP.styleHooks then table.insert(WP.styleHooks, function() D.raw = nil; D.Update() end) end

-- After the release: one line, once per death, for a pad player.
D.dead = false
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    HookPopups()
  elseif event == "PLAYER_DEAD" then
    D.dead = true
  elseif event == "PLAYER_ALIVE" then
    if D.dead and UnitIsGhost and UnitIsGhost("player") and PadInUse() then
      DEFAULT_CHAT_FRAME:AddMessage(D.AFTER)
    end
    D.dead = false
  elseif event == "PLAYER_UNGHOST" then
    D.dead = false
  end
  D.Update()
end)
