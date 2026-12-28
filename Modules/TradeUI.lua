--- TradeUI.lua Handles and displays items to be traded
-- DefaultModule
-- @author Potdisc
-- Create Date : 28/5/2018 16:48:38
--[[ Comms:
   MAIN:
      awarded        P - ML awards an item.
      do_trade       P - ML tells us to perfom a trade.
]]

--- @class RCLootCouncil
local addon = select(2, ...)
--- @class TradeUI : AceModule, AceEvent-3.0, AceTimer-3.0
local TradeUI = addon:NewModule("TradeUI", "AceEvent-3.0", "AceTimer-3.0")
addon.TradeUI = TradeUI -- Shorthand for easier access
--- @type RCLootCouncilLocale
local L = LibStub("AceLocale-3.0"):GetLocale("RCLootCouncil")
local LibDialog = LibStub("LibDialog-1.0")
local _G = _G
local Comms = addon.Require "Services.Comms"
local ItemUtils = addon.Require "Utils.Item"
local PREFIX = addon.PREFIXES.MAIN

local ROW_HEIGHT = 30
local db
local update_targets_timer
local TIME_REMAINING_INTERVAL = 300 -- 5 min
local TIME_REMAINING_WARNING = 1200 -- 20 min
local UPDATE_TIME_INTERVAL = 1 -- 1 sec
local TRADE_ADD_DELAY = 0.100 -- sec

-- lua
local GetTime, InitiateTrade
    = GetTime, InitiateTrade
-- GLOBALS: ClickTradeButton, PickupContainerItem, ClearCursor, GetTradePlayerItemInfo,
-- GLOBALS: IsModifiedClick, HandleModifiedItemClick, GetTradePlayerItemLink, Ambiguate

function TradeUI:OnInitialize()
   self.scrollCols = {
      { name = "", width = ROW_HEIGHT,},   -- Item icon
      { name = "", width = 110,},          -- Item Link
      { name = "", width = ROW_HEIGHT - 8},-- Arrow
      { name = "", width = 130,},          -- Recipient
      { name = "", width = 40,},           -- Trade
      { name = "", width = ROW_HEIGHT/2},            -- Delete
   }
   self:Enable()
end

function TradeUI:OnEnable()
	addon:Log("TradeUI enabled")
	db = addon.Getdb()
	self.isTrading = false  -- Are we currently trading
	self.tradeItems = {}    -- Items we are currently trading
	self.tradeTarget = nil  -- Name of our last trade target
	self.itemsInTradeWindow = {} --- @type SkipInventoryItem[]

	self:RegisterComms()
	self:RegisterEvent("TRADE_SHOW", "OnEvent_TRADE_SHOW")
	self:RegisterEvent("TRADE_CLOSED", "OnEvent_TRADE_CLOSED")
	self:RegisterEvent("TRADE_ACCEPT_UPDATE", "OnEvent_TRADE_ACCEPT_UPDATE")
	self:RegisterEvent("UI_INFO_MESSAGE", "OnEvent_UI_INFO_MESSAGE")
	self:CheckTimeRemaining()
	self:ScheduleRepeatingTimer("CheckTimeRemaining", TIME_REMAINING_INTERVAL)
	-- Calling show will only show the frame if we have items to trade
	self:RegisterMessage("RCItemStorageInitialized", "Show", nil)
end

function TradeUI:OnDisable() -- Shouldn't really happen
   addon:Log("TradeUI disabled")
   self:Hide()
end

function TradeUI:RegisterComms ()
   Comms:BulkSubscribe(PREFIX, {
      awarded = function (data)
         self:OnAwardReceived(unpack(data))
      end,
      do_trade = function (data)
         self:OnDoTrade(unpack(data))
      end
   })
end

-- By default, TradeUI hides when empty
function TradeUI:Show(forceShow)
   addon.Log:d("TradeUI:Show()", forceShow)
   self.frame = self:GetFrame()
   if not update_targets_timer then
      update_targets_timer = self:ScheduleRepeatingTimer(function() self.frame.st:Refresh() end, UPDATE_TIME_INTERVAL)
   end
   self:Update(forceShow)
end

function TradeUI:Hide()
   addon.Log:d("TradeUI:Hide()")
   self:CancelTimer(update_targets_timer)
   update_targets_timer = nil
   if self.frame then
      self.frame:Hide()
   end
end

function TradeUI:Update(forceShow)
   if not self.frame then return self:Show(forceShow) end
   wipe(self.frame.rows)
   for k, v in ipairs(addon.ItemStorage:GetAllItemsOfType("to_trade")) do
      self.frame.rows[k] = {
         link = v.link,
         winner = v.args.recipient,
         cols = {
            {DoCellUpdate = self.SetCellItemIcon},
            {value = v.link},
            {value = "-->"},
            {value = v.args.recipient and addon:GetClassIconAndColoredName(v.args.recipient, 16) or "Unknown"},
            {value = _G.TRADE, color = self.GetTradeLabelColor, colorargs = {self, v.args.recipient},},
            {DoCellUpdate = self.SetCellDelete },
         }
      }
   end
   self.frame.st:SetData(self.frame.rows)
   if not forceShow and #self.frame.rows == 0 then self:Hide() else self.frame:Show() end
end

function TradeUI:OnDoTrade (trader, item, winner)
   if addon:UnitIsUnit(trader, "player") then
      -- Item should be registered
      local Item = addon.ItemStorage:GetItem(item, "temp")
      if not Item then
         addon.Log:E("TradeUI", "Couldn't find item for 'DoTrade'", item, winner)
			return addon:Print(format("Couldn't find %s to trade to %s", ItemUtils:GetItemTextWithIcon(tostring(item)),
			addon:GetClassIconAndColoredName(tostring(winner))))
      end
      Item.type = "to_trade"
      Item.args.recipient = winner
      if Item and addon:UnitIsUnit(winner, "player") and not (addon.testMode or addon.nnp) then
         addon.ItemStorage:RemoveItem(Item)
      end
      self:Show()
   end
end

local function getToTradeItemWithNoRecipient(item)
   for _, v in ipairs(addon.ItemStorage:GetAllItemsOfType("to_trade")) do
      if addon:ItemIsItem(v.link, item) and not v.args.recipient then
         return v
      end
   end
end

local function getToTradeItemWithSession(item, session)
   for _, v in ipairs(addon.ItemStorage:GetAllItemsOfType("to_trade")) do
      if addon:ItemIsItem(v.link, item) and v.args.session and v.args.session == session then
         return v
      end
   end
end

---@param item ItemString Item to find.
---@param session number Session.
---@param winner string Name of the winner.
local function getItemFromLootSession(item, session, winner)
   -- If we have a 'temp' item, then use that.
   local Item = addon.ItemStorage:GetItem(item, "temp")
   if Item then
      addon.Log:d("Found item as temp")
      return Item
   end

   -- Changed award?
   Item = getToTradeItemWithSession(item, session)
   if Item then
      addon.Log:d("Reaward - changing winner from ", Item.args.recipient, " to ", winner)
      return Item
   end

   -- Maybe the item is registered as "to_trade"
   Item = getToTradeItemWithNoRecipient(item)
   if Item then
      addon.Log:d("Found as 'to_trade'")
      return Item
   end

   -- If we still haven't found it, then create a new
   return addon.ItemStorage:New(item, "to_trade", {recipient = winner, session = session}):Store()
end

-- These functions will be used multiple times, so make them static
local funcTradeTargetIsRecipient = function(v) return addon:UnitIsUnit(TradeUI.tradeTarget, v.args.recipient) end  -- Our trade target is the winner
local funcItemHasMoreTimeLeft    = function(v) return GetTime() < (v.time_added + v.time_remaining) end            -- There's still time remaining
local funcStorageTypeIsToTrade   = function(v) return v.type == "to_trade" end                                     -- The stored item type is "to_trade"


function TradeUI:OnAwardReceived (session, winner, trader)
   if addon:UnitIsUnit(trader, "player") then
      -- We should give our item to 'winner'
      local Item
      -- Session might have ended, meaning the lootTable is cleared
      local lootSession = addon:GetLootTable()[session]
      addon.Log:d("OnAwardReceived", lootSession, session, winner, trader)
      if lootSession then
         Item = getItemFromLootSession(lootSession.link, session, winner)
         Item.type = "to_trade"
         Item.args.recipient = winner
         Item.args.session = session
      else
         -- If the session has ended and we receive another award, it's got to be a reaward. Fetch the item based on the session:
         local Items = self:GetStoredItemBySession(session)
         if Items and #Items > 0 then
            if #Items > 1 then -- We have more than one?
               addon.Log:W("TradeUI","Found multiple items for session", session)
            end
            Item = Items[1]
            Item.args.recipient = winner
            addon.Log:d("Changed winner for", session, Item.link, "to", winner)
         else
            -- We found no items with the session - probably an error (or we have already traded the item)
            addon.Log:E("TradeUI", "Found no stored items for session:", session)
            -- REVIEW Fail silently
         end
      end

      -- Don't add ourself unless we're testing
      -- but do add/update the item first, in case it's a reaward to ourself
      if Item and addon:UnitIsUnit(winner, "player") and not (addon.testMode or addon.nnp) then
         addon.ItemStorage:RemoveItem(Item)
      end
      self:Show()
   end
end

function TradeUI:CheckTimeRemaining()
	if addon.inCombat then return end
   local Items = addon.ItemStorage:GetAllItemsLessTimeRemaining(TIME_REMAINING_WARNING)
   -- Filter for items with "to_trade" and "award_later"
   Items = tFilter(Items, function(item)
      return item.type == "to_trade" or item.type == "award_later"
    end, true)
   if #Items > 0 then
      addon:Print(format(L["time_remaining_warning"], TIME_REMAINING_WARNING/60))
      for i, Item in pairs(Items) do
			addon:Print(i, ItemUtils:GetItemTextWithIcon(Item))
      end
      for _, Item in pairs(Items) do
         if Item.time_remaining <= 0 and Item:SafeToRemove() then
            addon.Log:d("TradeUI - removed", Item, "due to <= 0 time remaining")
            addon.ItemStorage:RemoveItem(Item)
         end
      end
   end
end

--------------------------------------------------------------
-- Trade Window
--------------------------------------------------------------

function TradeUI:OnEvent_TRADE_SHOW (event, ...)
   wipe(self.tradeItems)
   
   -- Try to grab the trader from Blizzard UI
   local target = _G.TradeFrameRecipientNameText:GetText()
    if addon.Utils:IsSecretValue(target) or (not target or target == "") then
	addon.Log:D("<TradeUI>", "TradeFrameTradeButton:GetText() returned a secret value or empty string, trying UnitName('NPC')")
	target = "NPC" -- Otherwise fallback to `UnitName("NPC")`
	end

	-- If target is from another realm, the name in the trade frame will be "Name(*)"
	if target:find("(*)") then
		-- Remove the "(*)" so `UnitName` can attach realm.
		target = string.sub(target, 1, -4)
	end
	if db.blockTradesInVoting and addon:GetActiveModule("votingframe"):IsActive() then
		CloseTrade()
		addon:Print(string.format(L["opt_blockTradesInVoting_message"], addon:GetClassIconAndColoredName(target)))
		return
	end

	self.tradeTarget = addon:UnitName(target)
	if addon.Utils:IsSecretValue(self.tradeTarget) or self.tradeTarget == nil then
		if self.lastAttemptedTradeTarget then
			self.tradeTarget = self.lastAttemptedTradeTarget
			addon:Print("TradeUI: Could not get trade target from TradeFrame, using last attempted trade target:", addon:GetClassIconAndColoredName(self.tradeTarget))
		else
			self.tradeTarget = nil
			addon:Print("TradeUI: Failed to fetch trade target due to Blizzard restrictions - please try again.")
			return
		end
	end
	self.isTrading = true

   local count = self:GetNumAwardedInBagsToTradeWindow()

   if count > 0 then
      if db.autoTrade then
         self:AddAwardedInBagsToTradeWindow()
      else
         LibDialog:Spawn("RCLOOTCOUNCIL_TRADE_ADD_ITEM", {count=count})
      end
   end
end

function TradeUI:OnEvent_TRADE_CLOSED (event, ...)
   self.isTrading = false
   self.lastAttemptedTradeTarget = nil
   wipe(self.itemsInTradeWindow)
end

function TradeUI:OnEvent_TRADE_ACCEPT_UPDATE (event, ...) -- Record the item traded
   if select(1, ...) == 1 or select(2, ...) == 1 then
      wipe(self.tradeItems)
      for i = 1, _G.MAX_TRADE_ITEMS-1 do -- The last trade slot is "Will not be traded"
         local link = GetTradePlayerItemLink(i)
         if link then
            tinsert(self.tradeItems, link)
         end
      end
   end
end

function TradeUI:OnEvent_UI_INFO_MESSAGE (event, ...)
   if select(1, ...) == _G.LE_GAME_ERR_TRADE_COMPLETE then -- Trade complete. Remove items from db.baggedItems if traded to winners
      addon.Log:d("TradeUI: Traded item(s) to", self.tradeTarget)
      for _, link in ipairs(self.tradeItems) do
         -- At this point we know we've traded a certain item to a certain player.
         -- We now need to find that item in our storage. There might be several such items,
         -- so we should select the one belonging to our trade target (if possible!),
         -- otherwise just the first we find.
         local Items = addon.ItemStorage:GetAllItemsMultiPred(funcStorageTypeIsToTrade,
            function(v) return addon:ItemIsItem(v.link, link) end)
         local Item
         if #Items > 0 then
            -- Try get the first item belonging to our trade target
            Item = select(2, FindInTableIf(Items, funcTradeTargetIsRecipient))
            if not Item then
               Item = Items[1]
            end
         end
         if Item then
            if addon:UnitIsUnit(self.tradeTarget, Item.args.recipient) then
               addon:Send("group", "trade_complete", link, self.tradeTarget, addon.playerName)
            elseif Item.args.recipient and not addon:UnitIsUnit(self.tradeTarget, Item.args.recipient) then
               -- Player trades the item to someone else than the winner
               addon:Send("group", "trade_WrongWinner", link, self.tradeTarget, addon.playerName, Item.args.recipient)

               -- REVIEW: Temporary debugging
               addon.Log:D("WrongWinner", self.tradeTarget, Item.args.recipient)
               addon.Log:D("Target:", UnitName("target"))
               addon.Log:D("NPC:", UnitName("NPC"))
            end
            addon.ItemStorage:RemoveItem(Item)
         end
      end
      self:Update()
   end
end

function TradeUI:GetNumAwardedInBagsToTradeWindow()
   return #addon.ItemStorage:GetAllItemsMultiPred(
      funcTradeTargetIsRecipient,
      funcItemHasMoreTimeLeft
   )
end

function TradeUI:GetStoredItemBySession (session)
   return tFilter(addon.ItemStorage:GetAllItemsOfType("to_trade"), function(v)
      return v.args.session and v.args.session == session
   end, true)
end

local function addItemToTradeWindow (tradeBtn, Item)
	if not TradeUI.isTrading then
		addon.Log:W("addItemToTradeWindow: No longer trading", TradeUI.tradeTarget, Item.link)
		return
	end
	local c,s = addon.ItemStorage:GetItemContainerSlot(Item, TradeUI.itemsInTradeWindow)

	if not c or not s then -- Item is gone?!
		addon:Print(L["trade_item_to_trade_not_found"])
		return addon.Log:E("TradeUI", "Item missing when attempting to trade", Item.link, TradeUI.tradeTarget)
	end

	local containerInfo = addon.C_Container.GetContainerItemInfo(c, s)

	if containerInfo and addon:ItemIsItem(containerInfo.hyperlink, Item.link) then -- Extra check, probably also redundant
		if containerInfo.isLocked then
			addon:Print("Item is locked")
			addon.Log:E("<TradeUI>", "Item locked when attempting to trade", Item.link, TradeUI.tradeTarget)
		end
		addon.Log:d("Trading", Item.link, c,s)
		ClearCursor()
		addon.C_Container.PickupContainerItem(c, s)
		ClickTradeButton(tradeBtn)
		tinsert(TradeUI.itemsInTradeWindow, {container = c, slot = s})
	else -- Shouldn't happen
		return addon.Log:E("TradeUI", "Item link mismatch", containerInfo and containerInfo.hyperlink, Item.link)
	end
end

function TradeUI:AddAwardedInBagsToTradeWindow()
   local items = addon.ItemStorage:GetAllItemsMultiPred(
      funcTradeTargetIsRecipient, funcItemHasMoreTimeLeft, funcStorageTypeIsToTrade
   )
   addon.Log:d("Number of items to trade:", #items, self.tradeTarget)
   for k, Item in ipairs(items) do
      if k > _G.MAX_TRADE_ITEMS - 1 then -- All available slots used (The last trade slot is "Will not be traded" slot).
			break
		end
      if self.isTrading then
         addon.Log:d("<TradeUI> Scheduling trade add timer for #", k)
		 addon:LogItemGUID(Item)
         -- Delay the adding of items, as we can't add them all at once
         self:ScheduleTimer(addItemToTradeWindow, TRADE_ADD_DELAY * k, k, Item)
      end
   end
   -- TradeFrameTradeButton:Click() REVIEW When calling this, it seems trade is accepted and then immediately unaccepted. Called it through a timer yield ADDON_ACTION_BLOCKED error.
   -- It might just be protected (HW) after all, but it's odd it doesn't always produce an error.
end

--------------------------------------------------------
-- UI stuff
--------------------------------------------------------
function TradeUI.SetCellItemIcon(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
   local link = data[realrow].link
   local texture = select(5, C_Item.GetItemInfoInstant(link)) or "Interface/ICONS/INV_Sigil_Thorim.png"
	frame:SetNormalTexture(texture)
	frame:SetScript("OnEnter", function() addon:CreateHypertip(link) end)
	frame:SetScript("OnLeave", function() addon:HideTooltip() end)
	frame:SetScript("OnClick", function()
		if IsModifiedClick() then
		   HandleModifiedItemClick(link);
      end
	end)
end

function TradeUI:GetFrame()
   if self.frame then return self.frame end

   local f = addon.UI:NewNamed("RCFrame", UIParent, "RCDefaultTradeUIFrame", "RCLootCouncil Trade UI", nil, 220)
   addon.UI:RegisterForEscapeClose(f, function() if self:IsEnabled() then self:Hide() end end)
   f.st = addon.UI:New("LibST", f.content, self.scrollCols, 5, ROW_HEIGHT, nil)
   f.st.head:SetHeight(0) -- we don't need it, but it will cover the title frame
   f.st.frame:SetPoint("TOPLEFT",f,"TOPLEFT",10,-20)
   f.st:RegisterEvents({
      ["OnClick"] = function(rowFrame, cellFrame, data, cols, row, realrow, column, table, button, ...)
         if addon.inCombat or CheckInteractDistance(Ambiguate(data[realrow].winner, "short"), 2) then -- 2 for trade distance
            self.lastAttemptedTradeTarget = data[realrow].winner
			addon.Log:d("<TradeUI>", "Initiating trade with", data[realrow].winner)
            InitiateTrade(Ambiguate(data[realrow].winner, "short"))
         else
            addon.Log:d("<TradeUI>", "Target not in trade distance")
         end

         -- Return false to have the default OnClick handler take care of left clicks
         return false
      end,
   })
   f:SetWidth(f.st.frame:GetWidth()+20)
	f.rows = {}

   f.closeBtn = addon:CreateButton(_G.CLOSE, f.content)
   f.closeBtn:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -10, 10)
   f.closeBtn:SetScript("OnClick", function()
      self:Hide()
   end)

   return f
end

local colors = {
	red = { r = 1, g = 0, b = 0, a = 1, },
	yellow = { r = 1, g = 1, b = 0, a = 1, },
	green = { r = 0, g = 1, b = 0, a = 1 },
}

function TradeUI:GetTradeLabelColor(target)
	if addon.inCombat then
		return colors.yellow
	end
   return CheckInteractDistance(Ambiguate(target, "short"), 2) and colors.green or colors.red
end

function TradeUI.SetCellDelete(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	if not frame.created then
      frame:SetHeight(ROW_HEIGHT / 2)
		frame:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
		frame:SetHighlightTexture("Interface/Buttons/UI-GROUPLOOT-PASS-HIGHLIGHT")
		frame:SetPushedTexture("Interface/Buttons/UI-GROUPLOOT-PASS-DOWN")
		frame:SetScript("OnEnter", function()
			addon:CreateTooltip(L["Double click to delete this entry."])
		end)
		frame:SetScript("OnLeave", function() addon:HideTooltip() end)
		frame.created = true
	end
	frame:SetScript("OnClick", function()
		local link = data[realrow].link
		if frame.lastClick and GetTime() - frame.lastClick <= 0.5 then
			frame.lastClick = nil
			-- Do deleting
			addon.Log:D("Deleting:", link)
			tremove(data, realrow)

         local Item = addon.ItemStorage:GetItem(link, "to_trade")
         addon.ItemStorage:RemoveItem(Item)
		 if #addon.ItemStorage:GetAllItemsOfType("to_trade") == 0 then
			TradeUI:Hide()
		 end
		else
			frame.lastClick = GetTime()
		end
	end)
end