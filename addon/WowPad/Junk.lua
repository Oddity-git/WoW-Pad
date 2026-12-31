-- Until 3c this file sold every grey item with a held Y (hold, let go, press again) and drew a line on the vendor window. 3d removed all
-- of that (the sale, its line, its hint, its Y meaning at the vendor): the pad sells greys through the client's own « Auto sell junk »
-- box with the A hold (Nav.lua HOLD_NODES), and this file is only what that box's hold needs: the list of what the client would sell,
-- so that Nav.Payload can tell, at the end of the hold, whether the bags changed during it (any change: nothing is paid).
--  * Nothing here sells, uses, picks up, sets or writes anything. No frame, no event, no timer.
--  * Grey = bags 0-4, quality 0 by GetItemInfo, a vendor price, not locked, not a quest item (item class « Quest » or the bag's
--    quest flag), and known to the game (GetItemInfo answers). The client's own seller (MerchantFrame_AutoSellJunkItems) is a little
--    wider (it skips only the class « Quest » and a zero price; it does not check a lock or the bag's quest flag): this list is
--    stricter, so a change in an item the CLIENT would sell but this list skips (locked, quest-flagged, not yet described) is not seen
--    by the payload and does not stop a hold. Changes in every other grey item do.

local WP = WowPad
local J = {}
WP.Junk = J

local function Fn(name) local f = _G[name]; return type(f) == "function" and f or nil end

-- The grey item in one bag slot: { bag, slot, link, count, price } (price = the whole stack), or nil, why not.
function J.Grey(bag, slot)
  local link = GetContainerItemLink(bag, slot)
  if not link then return nil, "empty" end
  local _, count, locked, quality = GetContainerItemInfo(bag, slot)
  if locked then return nil, "locked" end
  if type(quality) == "number" and quality > 0 then return nil, "not grey" end
  local _, _, iq, _, _, class, _, _, _, _, price = GetItemInfo(link)
  if iq == nil then return nil, "not known yet" end
  if iq ~= 0 then return nil, "not grey" end
  if class == "Quest" or class == (QUEST_ITEM_TYPE or "Quest") then return nil, "a quest item" end
  local qi = Fn("GetContainerItemQuestInfo")
  if qi then
    local isQuest, questId = qi(bag, slot)
    if isQuest or questId then return nil, "a quest item" end
  end
  price = tonumber(price) or 0
  if price <= 0 then return nil, "no price" end
  count = tonumber(count) or 1
  return { bag = bag, slot = slot, link = link, count = count, price = price * count }
end

-- Every grey item now: list, total (always a fresh read of the bags).
function J.List()
  local list, total = {}, 0
  if Fn("GetContainerNumSlots") and Fn("GetContainerItemLink") and Fn("GetContainerItemInfo") and Fn("GetItemInfo") then
    for bag = 0, NUM_BAG_SLOTS or 4 do
      for slot = 1, GetContainerNumSlots(bag) or 0 do
        local e = J.Grey(bag, slot)
        if e then list[#list + 1] = e; total = total + e.price end
      end
    end
  end
  return list, total
end
function J.Signature(list)
  local s = {}
  for i, e in ipairs(list or {}) do s[i] = e.bag .. ":" .. e.slot .. ":" .. e.link .. ":" .. e.count end
  return table.concat(s, "|")
end
