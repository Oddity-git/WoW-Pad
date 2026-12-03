-- Position and zoom for the controller interface. Positions use a fraction of
-- the screen so a saved layout follows the player across resolutions.
local WP = WowPad
local L = {}
WP.PadLayout = L
local defaults = { cross = 1.4, legend = 1.25 }
local panel, handles, values = nil, {}, {}

function L.Position(key)
  local db = WowPadDB
  if type(db.padLayout) ~= "table" then db.padLayout = {} end
  if type(db.padLayout[key]) ~= "table" then db.padLayout[key] = {} end
  return db.padLayout[key]
end

local function finite(n)
  return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

function L.HasCenter(key)
  local p = L.Position(key)
  return finite(p.cx) and finite(p.cy)
end

function L.SavedScale(key)
  local scale = tonumber(L.Position(key).scale)
  if finite(scale) then return math.max(0.6, math.min(2, scale)) end
end

function L.Scale(key)
  return L.SavedScale(key) or defaults[key]
end

function L.Save(key, frame)
  local x, y = frame:GetCenter()
  if not x or not y then return end
  local p, scale = L.Position(key), frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
  if key == "legend" and not L.HasCenter(key) then
    -- Moving a guide out of its automatically fitted column should keep its
    -- visible size and wrapping, including after a reload.
    p.scale, p.cols = frame:GetScale(), WP.UI.legendFit.cols
  end
  p.cx, p.cy = x * scale / UIParent:GetWidth(), y * scale / UIParent:GetHeight()
end

function L.Restore(key, frame)
  local p = L.Position(key)
  if not L.HasCenter(key) then return false end
  local k = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local width, height = UIParent:GetWidth() / k, UIParent:GetHeight() / k
  local hw, hh = math.min(frame:GetWidth(), width) / 2, math.min(frame:GetHeight(), height) / 2
  frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", math.max(hw, math.min(width - hw, p.cx * width)),
    math.max(hh, math.min(height - hh, p.cy * height)))
  return true
end

local function frameFor(key)
  return key == "cross" and WP.Bar.frame or WP.UI.legend
end

function L.Finish(key)
  local f = frameFor(key)
  if f and WP.SnapDragging() == f then
    WP.SnapDragStop()
    L.Save(key, f)
  end
end

local function displayedScale(key)
  local f = frameFor(key)
  return f and f:GetScale() or L.Scale(key)
end

local function refreshValues()
  for key, text in pairs(values) do text:SetText(math.floor(displayedScale(key) * 100 + 0.5) .. "%") end
end

function L.SetScale(key, value)
  if InCombatLockdown() then return end
  L.Finish(key)
  L.Position(key).scale = math.max(0.6, math.min(2, value))
  if key == "cross" then WP.Bar.PlaceCross() else WP.UI.PlaceLegend() end
  if WP.UpdateBarSizeSlider then WP.UpdateBarSizeSlider() end
  refreshValues()
  return true
end

local function button(name, parent, text, width, click)
  local b = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 24)
  b:SetText(text)
  b:SetScript("OnClick", click)
  return b
end

local function row(key, id, label, y)
  local text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("LEFT", panel, "TOPLEFT", 16, y)
  text:SetText(label)
  for i, delta in ipairs({-1, 1}) do
    local step = delta
    local b = button("WowPad" .. id .. (step == 1 and "Larger" or "Smaller"), panel,
      step == 1 and "+" or "-", 30, function() L.SetScale(key, displayedScale(key) + step * 0.1) end)
    b:SetPoint("CENTER", panel, "TOPLEFT", i == 1 and 152 or 224, y)
  end
  values[key] = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  values[key]:SetPoint("CENTER", panel, "TOPLEFT", 188, y)
  local f = frameFor(key)
  local handle = CreateFrame("Button", "WowPad" .. id .. "Mover", UIParent, "UIPanelButtonTemplate")
  handle:SetFrameStrata("DIALOG")
  handle:SetSize(key == "cross" and 64 or 96, 22)
  handle:SetPoint("CENTER", f, "CENTER")
  handle:SetText("Move")
  handle:RegisterForDrag("LeftButton")
  handle:SetScript("OnDragStart", function() if WP.Bar.editing and not InCombatLockdown() then WP.SnapDragStart(f) end end)
  handle:SetScript("OnDragStop", function() L.Finish(key) end)
  handle:EnableMouseWheel(true)
  handle:SetScript("OnMouseWheel", function(_, delta) L.SetScale(key, displayedScale(key) + delta * 0.1) end)
  handles[key] = handle
end

local function createEditor()
  panel = CreateFrame("Frame", "WowPadLayoutEditor", UIParent)
  panel:SetFrameStrata("DIALOG")
  panel:SetSize(256, 145)
  panel:SetPoint("TOP", UIParent, "TOP", 0, -72)
  panel:EnableMouse(true)
  panel:SetMovable(true)
  panel:SetClampedToScreen(true)
  panel:RegisterForDrag("LeftButton")
  panel:SetScript("OnDragStart", function(self) if not InCombatLockdown() then self:StartMoving() end end)
  panel:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  panel:SetScript("OnHide", function(self) self:StopMovingOrSizing() end)
  panel:SetBackdrop({bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                     edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14})
  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -10)
  title:SetText("Controller layout")
  local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetPoint("TOP", 0, -32)
  hint:SetText("Drag a Move handle to reposition it.")
  row("cross", "Cross", "Action buttons", -61)
  row("legend", "Legend", "Button guide", -88)
  local done = button("WowPadLayoutDone", panel, "Done", 72, function() WP.Bar.SetEditing(false) end)
  done:SetPoint("BOTTOM", 0, 9)
end

function L.Show(show)
  if show and not panel then createEditor() end
  if not panel then return end
  for key, handle in pairs(handles) do
    if show then handle:Show() else L.Finish(key); handle:Hide() end
  end
  if show then refreshValues(); panel:Show() else panel:Hide() end
end
