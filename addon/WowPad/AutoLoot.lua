-- AutoLoot.lua: writes the game's autoLootDefault CVar ONLY on explicit player action:
--   * the player ticks the "Auto loot" box on the Controller page (Esc > Interface > AddOns > Controller), or
--   * the player types /wp autoloot on | off.
-- No automatic writes happen at login, on mode switches, or on window open/close.
--  * The box shows the game's own setting (GetCVar): ticked = on. The Controller page's read-only line (Panel.lua) says the same in words.
--  * /wp autoloot on | off writes. /wp autoloot with nothing after it, or anything else, only SAYS the setting: it writes nothing.
--  * Why one write needs one more look (read in this client's interface files, as 2x reduced did): the box lives INSIDE the Interface window, and
--    that window's Okay puts the Controls page's cached value back on a Controls box the player did not click
--    (BlizzardOptionsPanel_OkayControl, SharedXML/Settings/OptionsPanelTemplates.lua 275-294, the branch 286-292); Cancel puts nothing back
--    (InterfaceOptionsPanel_CancelControl, FrameXML/InterfaceOptionsPanels.lua 185-195). So a tick made while the window is open would be undone by
--    its Okay. The player's tick is therefore completed once more: when the window has HIDDEN (its OnHide comes after the pages' Okay / Cancel,
--    FrameXML/Settings/InterfaceOptionsFrame.lua 224-263) the SAME value is written again if the setting no longer reads it. That second write is
--    still the player's one act, never another; it is dropped when the player clicks the game's own Controls box afterwards (a later choice by the
--    player wins; the click is seen by an insecure HookScript on that box, nothing of the game's replaced) and it ends at the first hide.
--    setting must still read the tick's value JUST BEFORE that Okay / Cancel ran (read in the buttons' PreClick, which runs before their
--    OnClick: a mouse click, the Escape key's InterfaceOptionsFrameCancel:Click(), WowPad's Start -> Cancel). Any later SetCVar (a macro, the
--    game, another add-on) made between the tick and that Okay / Cancel always stands; a hide with no Okay / Cancel before it writes nothing.
--  * Known limits (written, not hidden): (a) a Controls box click made BEFORE the tick and cancelled leaves a pending value on that box that the
--    next Okay of a LATER visit writes again (this client's behaviour; it is the player's own earlier click); (b) a client without the setting
--    (stock 3.3.5 has it; one that does not shows no value and writes nothing).

local WP = WowPad
local AL = {}
WP.AutoLoot = AL
local CVAR = "autoLootDefault"

-- "on", "off", or nil when the client has no such setting.
function AL.State()
  local ok, v = pcall(GetCVar, CVAR)
  if not ok then return nil end
  if v == "1" then return "on" elseif v == "0" then return "off" end
  return nil
end
function AL.IsOn() return AL.State() == "on" end

-- THE write of the game's setting (the file's one SetCVar). Called by Set, and by the window's hide below to complete the same tick.
local function Write(v)
  return pcall(SetCVar, CVAR, v)
end

-- the box's click handler of the game's Controls page (read only), for the hook below
local function ControlsBox()
  local ok, box = pcall(function()
    local O = Options
    if type(O) ~= "table" or type(O.GetControlForCVar) ~= "function" then return nil end
    return O.GetControlForCVar(CVAR)
  end)
  if ok and type(box) == "table" then return box end
  return nil
end

local function OptionsOpen()
  local f = InterfaceOptionsFrame
  return type(f) == "table" and f.IsShown and f:IsShown() and true or false
end

AL.want = nil     -- the value the player just chose and the Interface window's Okay might put back (completed at the window's hide)
AL.before = nil
local boxHooked = nil
local function InstallHooks()
  local box = ControlsBox()
  if box and box ~= boxHooked and type(box.HookScript) == "function" then
    -- a click on the game's own box AFTER the player's tick is a later choice by the player: the tick is not completed over it
    if pcall(box.HookScript, box, "OnClick", function() AL.want = nil end) then boxHooked = box end
  end
end

-- The explicit act (the Controller page's box, /wp autoloot on | off). Returns the value written ("1" / "0"), or nil when the setting is unknown.
function AL.Set(on)
  if AL.State() == nil then return nil end
  local v = on and "1" or "0"
  InstallHooks()
  AL.want = OptionsOpen() and v or nil   -- completed at the window's hide only when it was made INSIDE the window (that is where Okay can undo it)
  Write(v)
  return v
end

function AL.Command(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "off" then AL.Set(arg == "on") end   -- a bare /wp autoloot only says where things stand
  local st = AL.State()
  WP.Print("Auto loot is " .. (st or "not available on this client") .. "  (/wp autoloot on | off, or the box on the Controller page; also Esc > Interface > Controls)")
  if WP.ControllerPanel and WP.ControllerPanel.Refresh then WP.ControllerPanel.Refresh() end
end

-- The tick made while the Interface window was open: its Okay may have put the Controls page's cached value back, so the same value is written
-- once more after the window has hidden (see the header). Nothing here ever runs without a player's tick (AL.want) behind it.
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
  InstallHooks()   -- (a hook only: no write)
  if InterfaceOptionsFrame and InterfaceOptionsFrame.HookScript then
    InterfaceOptionsFrame:HookScript("OnShow", function() InstallHooks(); AL.want = nil; AL.before = nil end)   -- a new visit: no tick of an earlier one completes
    InterfaceOptionsFrame:HookScript("OnHide", function()
      local v, before = AL.want, AL.before
      AL.want, AL.before = nil, nil
      if v and before == v and AL.State() ~= nil and (v == "1") ~= AL.IsOn() then Write(v) end
    end)
  end
  -- nothing of the game's replaced). Read only: no write here.
  for _, name in ipairs({ "InterfaceOptionsFrameOkay", "InterfaceOptionsFrameCancel" }) do
    local b = _G[name]
    if type(b) == "table" and type(b.HookScript) == "function" then
      pcall(b.HookScript, b, "PreClick", function()
        local ok, v = pcall(GetCVar, CVAR)
        AL.before = ok and v or nil
      end)
    end
  end
end)
