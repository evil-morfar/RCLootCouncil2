---	VotingFrame.lua Displays everything related to handling loot for all members.
--	Will only show certain aspects depending on addon.isMasterLooter, addon.isCouncil and addon.mldb.observe.
-- DefaultModule
-- @author	Potdisc
-- Create Date : 12/15/2014 8:54:35 PM
--[[ Comms:
	P: Permanent, T: Temporary
	MAIN:
		vote				T - Councilmember sends vote.
		change_response 	T - ML changes a response.
		ResponseWait	 	T - ML sets multiple responses to "WAIT".
		lootAck 			T - Candidate sends lootAck.
		awarded 			T - ML has awarded an item.
		bagged 				T - ML has bagged an item (award later).
		offline_timer 		T - ML sends offline timer.
		response 			T - Candidate sends a response.
		reset_rolls			T - ML resets rolls.
		re_roll 			T - Candidate sends reroll info. Only used here to reset rolls.
		rrolls 				T - **DEPRECATED** Replaced with 'srolls'. ML sends random rolls info for a single session.
		srolls				T - ML sends random rolls info for one or more sessions.
		roll 				T - Candidate sends roll info (interactive random roll).
		reconnectData 		T - ML sends reconnectData.
		n_t					T - Candidate received "non-tradeable" loot.
		r_t					T - Candidate "rejected_trade" of loot.
		bonus_roll			T - Candidate sends bonus roll info.
		request_votes		T - ML requests votes from council members.
]]

--- @type RCLootCouncil
local addon = select(2, ...)
--- @class RCVotingFrame : AceModule, AceTimer-3.0, AceEvent-3.0, AceBucket-3.0
local RCVotingFrame = addon:NewModule("RCVotingFrame", "AceTimer-3.0", "AceEvent-3.0", "AceBucket-3.0")
local LibDialog = LibStub("LibDialog-1.0")
--- @type RCLootCouncilLocale
local L = LibStub("AceLocale-3.0"):GetLocale("RCLootCouncil")

local Comms = addon.Require "Services.Comms"
local Council = addon.Require "Data.Council"
local Player = addon.Require "Data.Player"
local Pool = addon.Require "Utils.Pool"
local TempTable = addon.Require "Utils.TempTable"
local ErrorHandler = addon.Require "Services.ErrorHandler"
local ItemUtils = addon.Require "Utils.Item"
local CommsRestrictions = addon.Require "Services.CommsRestrictions"

local ROW_HEIGHT = 20;
local NUM_ROWS = 20;
local db
local session = 1                        -- The session we're viewing - see :GetCurrentSession()
local lootTable = {}                     -- Table containing all data, lib-st cells pulls data from this
local sessionButtons = {}
local moreInfo = false                   -- Show more info frame?
local active = false                     -- Are we currently in session?
local menuFrame                          -- Right click menu frame
local filterMenu                         -- Filter drop down menu
local enchanters                         -- Enchanters drop down menu frame
local guildRanks = {}                    -- returned from addon:GetGuildRanks()
local GuildRankSort, ResponseSort        -- Initialize now to avoid errors
local defaultScrollTableData = {}        -- See below
local moreInfoData = {}
local MIN_UPDATE_INTERVAL = 0.2          -- Minimum update interval
local noUpdateTimeRemaining = 0          -- The time until we allow the next update.
local updateFrame = CreateFrame("FRAME") -- to ensure the update operations that does not occur, because it's within min update interval, gets updated eventually
local needUpdate = false                 -- Does voting frame needs an update after MIN_UPDATE_INTERVAL after the last update?
local PREFIX = addon.PREFIXES.MAIN
local subscriptions = {}
local nontradeableButtonPool = Pool:New(function()
	return addon.UI:New("IconBordered", UIParent, "Interface\\ICONS\\INV_Misc_QuestionMark")
end)

function RCVotingFrame:OnInitialize()
	-- Contains all the default data needed for the scroll table
	-- The default values are in sorted order
	defaultScrollTableData = {
		{ name = "",                 DoCellUpdate = RCVotingFrame.SetCellClass,    colName = "class",    sortnext = "name",     width = 20, },                  -- 1 Class
		{ name = _G.NAME,            DoCellUpdate = RCVotingFrame.SetCellName,     colName = "name",     defaultsort = 1,       width = 120, },                 -- 2 Candidate Name
		{ name = _G.RANK,            DoCellUpdate = RCVotingFrame.SetCellRank,     colName = "rank",     sortnext = "response", width = 85,       comparesort = GuildRankSort, }, -- 3 Guild rank
		{ name = L["Response"],      DoCellUpdate = RCVotingFrame.SetCellResponse, colName = "response", sortnext = "roll",     width = 160,      comparesort = ResponseSort, }, -- 5 Response
		-- See Insights.lua for these
		{ name = "Score",            DoCellUpdate = RCVotingFrame.SetCellScore,    colName = "score",    sortnext = "response", width = 55,       align = "CENTER", comparesort = RCVotingFrame.ScoreSort, },
		{ name = "BiS",              DoCellUpdate = RCVotingFrame.SetCellBis,      colName = "bis",      width = 45,            align = "CENTER", comparesort = RCVotingFrame.CreateInfoSort("isBis"), },
		{ name = "Parse",            DoCellUpdate = RCVotingFrame.SetCellParse,    colName = "parse",    width = 45,            align = "CENTER", comparesort = RCVotingFrame.CreateInfoSort("parse"), },
		{ name = "Att.",             DoCellUpdate = RCVotingFrame.SetCellAttendance, colName = "attendance", width = 45,        align = "CENTER", comparesort = RCVotingFrame.CreateInfoSort("attendance"), },
		{ name = "Cons.",            DoCellUpdate = RCVotingFrame.SetCellConsumables, colName = "consumables", width = 45,      align = "CENTER", comparesort = RCVotingFrame.CreateInfoSort("consumables"), },
		{ name = "Items",            DoCellUpdate = RCVotingFrame.SetCellRecentItems, colName = "recentItems", width = 45,      align = "CENTER", comparesort = RCVotingFrame.CreateInfoSort("recentItems"), },
		{ name = _G.ITEM_LEVEL_ABBR, DoCellUpdate = RCVotingFrame.SetCellIlvl,     colName = "ilvl",     sortnext = "diff",     width = 45, },                  -- 6 Total ilvl
		{ name = L["Diff"],          DoCellUpdate = RCVotingFrame.SetCellDiff,     colName = "diff",     width = 40, },                                         -- 7 ilvl difference
		{ name = L["g1"],            DoCellUpdate = RCVotingFrame.SetCellGear,     colName = "gear1",    sortnext = "response", width = 20,       align = "CENTER", }, -- 8 Current gear 1
		{ name = L["g2"],            DoCellUpdate = RCVotingFrame.SetCellGear,     colName = "gear2",    sortnext = "response", width = 20,       align = "CENTER", }, -- 9 Current gear 2
		{ name = L["Votes"],         DoCellUpdate = RCVotingFrame.SetCellVotes,    colName = "votes",    sortnext = "diff",     width = 50,       align = "CENTER", }, -- 10 Number of votes
		{ name = L["Vote"],          DoCellUpdate = RCVotingFrame.SetCellVote,     colName = "vote",     sortnext = "votes",    width = 60,       align = "CENTER", }, -- 11 Vote button
		{ name = L["Notes"],         DoCellUpdate = RCVotingFrame.SetCellNote,     colName = "note",     width = 50,            align = "CENTER", },            -- 12 Note icon
		{ name = _G.ROLL,            DoCellUpdate = RCVotingFrame.SetCellRoll,     colName = "roll",     sortnext = "votes",    width = 50,       align = "CENTER", }, -- 13 Roll
		-- { name = "",				DoCellUpdate = RCVotingFrame.SetCellCorruption, colName = "corruption", sortnext = 10, width = 30, align = "CENTER",},					-- 14 Corruption (Patch 8.3)
	}
	-- The actual table being worked on, new entries should be added to this table "tinsert(RCVotingFrame.scrollCols, data)"
	-- If you want to add or remove columns, you should do so on your OnInitialize. See RCVotingFrame:RemoveColumn() for removal.
	self.scrollCols = self:CloneColumnSpecs(defaultScrollTableData)
	self:NormalizeColumnLayout()
	self.nonTradeablesButtons = {}

	menuFrame = _G.MSA_DropDownMenu_Create("RCLootCouncil_VotingFrame_RightclickMenu", UIParent)
	filterMenu = _G.MSA_DropDownMenu_Create("RCLootCouncil_VotingFrame_FilterMenu", UIParent)
	enchanters = _G.MSA_DropDownMenu_Create("RCLootCouncil_VotingFrame_EnchantersMenu", UIParent)
	_G.MSA_DropDownMenu_Initialize(menuFrame, self.RightClickMenu, "MENU")
	_G.MSA_DropDownMenu_Initialize(filterMenu, self.FilterMenu)
	_G.MSA_DropDownMenu_Initialize(enchanters, self.EnchantersMenu)
end

function RCVotingFrame:OnEnable()
    self:RegisterComms()
	self:RegisterEvent("ENCOUNTER_END", "ResetNonTradeables")
	self:RegisterBucketEvent({ "UNIT_PHASE", "ZONE_CHANGED_NEW_AREA", }, 1, "Update") -- Update "Out of instance" text when any raid members change zone
	self:RegisterMessage("RCLootTableAdditionsReceived", "OnLootTableAdditionsReceived")
	db = addon:Getdb()
	--active = true
	moreInfo = db.modules["RCVotingFrame"].moreInfo
	moreInfoData = addon:GetLootDBStatistics()
	self:RegisterMessage("RCConfigTableChanged", function(_, value)
		if value == "moreInfoRaids" then
			moreInfoData = addon:GetLootDBStatistics()
			if moreInfo then self:UpdateMoreInfo() end
		end
	end)
	self:UpdateItemAwardHistory()
	self.frame = self:GetFrame()
	guildRanks = addon:GetGuildRanks()
	self.delayedLootAcks = {}
	addon.Log("RCVotingFrame", "enabled")
	updateFrame:Show()
	needUpdate = false
	noUpdateTimeRemaining = 0
	self.numNonTradeables = 0
	self.numBonusRolls = 0
end

function RCVotingFrame:OnDisable() -- We never really call this
	self:Hide()
	self.frame:SetParent(nil)
	self.frame = nil
	self:UnregisterAllBuckets()
	self:UnregisterAllMessages()
	self:UnregisterAllEvents()
	wipe(lootTable)
	active = false
	session = 1
	updateFrame:Hide()
	needUpdate = false
	noUpdateTimeRemaining = 0
	self.numNonTradeables = 0
	self.numBonusRolls = 0
	self:ResetNonTradeables()
	for _, sub in ipairs(subscriptions) do
		sub:unsubscribe()
	end
end

function RCVotingFrame:RegisterComms()
	subscriptions = Comms:BulkSubscribe(PREFIX, {
		vote = function(data, sender)
			if Council:Contains(Player:Get(sender)) then
				self:HandleVote(sender, unpack(data))
			else
				addon.Log:W("Non-council member (" .. tostring(sender) .. ") sent a vote!")
			end
		end,
		change_response = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnChangeResponseReceived(unpack(data))
			end
		end,
		ResponseWait = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnChangeToWaitReceived(unpack(data))
			end
		end,
		lootAck = function(data, sender)
			self:OnLootAckReceived(sender, unpack(data))
		end,
		awarded = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnAwardedReceived(unpack(data))
			end
		end,
		bagged = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnBaggedReceived(unpack(data))
			end
		end,
		offline_timer = function(_, sender)
			if addon:IsMasterLooter(sender) then
				self:OnOfflineTimerReceived()
			end
		end,
		response = function(data, sender)
			self:OnResponseReceived(sender, unpack(data))
		end,
		reset_rolls = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnResetRollsReceived(unpack(data))
			else
				addon.Log:W("Non-ML", sender, "sent reset_rolls!")
			end
		end,
		re_roll = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnReRollReceived(unpack(data))
			else
				addon.Log:W("Non-ML", sender, "sent re_roll!")
			end
		end,
		-- Deprecated, replaced with 'rrolls'. Kept for backwards compatibility.
		rolls = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnRollsReceived(unpack(data))
			else
				addon.Log:W("Non-ML", sender, "sent rolls!")
			end
		end,
		rrolls = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnRRollsReceived(unpack(data))
			else
				addon.Log:W("Non-ML", sender, "sent rrolls!")
			end
		end,
		srolls = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnSessionRollsReceived(unpack(data))
			else
				addon.Log:W("Non-ML", sender, "sent srolls!")
			end
		end,
		roll = function(data, sender)
			self:OnRollReceived(unpack(data))
		end,
		reconnectData = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnReconnectReceived(unpack(data))
			end
		end,
		n_t = function(data, sender)
			self:AddNonTradeable(sender, "not_tradeable", unpack(data))
		end,
		r_t = function(data, sender)
			self:AddNonTradeable(sender, "rejected_trade", unpack(data))
		end,
		bonus_roll = function(data, sender)
			local _, item = unpack(data)
			self:AddBonusRoll(sender, item)
		end,
		request_votes = function(data, sender)
			if addon:IsMasterLooter(sender) then
				self:OnRequestVotesReceived(unpack(data))
			end
		end,
	})
end

function RCVotingFrame:Hide()
	addon.Log("Hide VotingFrame")
	needUpdate = false
	self.frame.moreInfo:Hide()
	self.frame:Hide()
end

function RCVotingFrame:Show()
	if self.frame and lootTable[session] then
		if self:HasUnawardedItems() then active = true end
		self.frame:Show()
		self:SwitchSession(session)
	else
		addon:Print(L["No session running"])
	end
end

function RCVotingFrame:IsActive()
	return active
end

function RCVotingFrame:HasUnawardedItems()
	for _, v in pairs(lootTable) do
		if not v.awarded then return true end
	end
	return false
end

function RCVotingFrame:ReceiveLootTable(lt)
	self:ResetNonTradeables()
    self.numNonTradeables = 0
	self.numBonusRolls = 0
	for _, v in ipairs(addon.nonTradeables) do -- We might have received some before getting the lootTable
		if v.reason == "bonus_roll" then
			self:AddBonusRoll(v.owner, v.link)
		else
			self:AddNonTradeable(v.owner, v.reason, v.link)
		end
	end
	active = true
	lootTable = CopyTable(lt)
	self:Setup(lootTable)
	self:UpdateItemAwardHistory()

	if #self.delayedLootAcks > 0 then
		addon.Log:D("Processing delayed lootAcks. Count:", #self.delayedLootAcks)
		for _, data in ipairs(self.delayedLootAcks) do
			self:OnLootAckReceived(unpack(data))
		end
		wipe(self.delayedLootAcks)
	end

	if not addon.enabled then return end -- We just want things ready
	if db.autoOpen or (lootTable[1] and lootTable[1].nofameDemo) then
		self:Show()
	else
		addon:Print(L["A new session has begun, type '/rc open' to open the voting frame."])
	end
end

function RCVotingFrame:EndSession(hide)
	if active then             -- Only end session once
		addon.Log:D("RCVotingFrame:EndSession", hide)
		active = false         -- The session has ended, so deactivate
		self:Update(true)
		if hide then self:Hide() end -- Hide if need be
	end
	wipe(self.delayedLootAcks)
end

-- Getter/Setter for candidate data
-- Handles errors
function RCVotingFrame:SetCandidateData(session, candidate, data, val)
	local function Set(session, candidate, data, val) -- luacheck: ignore
		lootTable[session].candidates[candidate][data] = val
	end
	local ok, arg = pcall(Set, session, candidate, data, val)
	if not ok then addon.Log:W("Error in 'SetCandidateData':", arg, session, candidate, data, val) end
end

function RCVotingFrame:GetCandidateData(session, candidate, data)
	local function Get(session, candidate, data) -- luacheck: ignore
		return lootTable[session].candidates[candidate][data]
	end
	local ok, arg = pcall(Get, session, candidate, data)
	if not ok then
		addon.Log:W("Error in 'GetCandidateData':", arg, session, candidate, data)
	else
		return arg
	end
end

-- TODO: DEPRECATED - use RCLootCouncil:GetLootTable()
-- REVIEW: This is not in sync with the replacement.
function RCVotingFrame:GetLootTable()
	return lootTable
end

--- Returns the session the user is currently viewing
-- If you want to get the session when it changes, these AceEvent messages are available:
-- "RCSessionChangedPre"	- Delivered before :SwitchSession() is executed, i.e before :GetCurrentSession() is updated.
-- "RCSessionChangedPost"	- Dilvered after :SwitchSession() is executed.
-- @usage RCLootCouncil:RegisterMessage("RCSessionChangedPost", --your_function--) (see AceEvent-3.0 for more.)
function RCVotingFrame:GetCurrentSession()
	return session
end

--- Find the next unawarded session.
--- @return number|nil #Index of the next session with an un-awarded item, or nil if everything is awarded.
function RCVotingFrame:FetchUnawardedSession()
	for i = session + 1, #lootTable do
		if not lootTable[i].awarded then return i end
	end
	-- Reaching here means the latter part of the lootTable is awarded. Start over
	for i = 1, session do
		if not lootTable[i].awarded then return i end
	end
	return nil
end

function RCVotingFrame:SetupCandidate(t, name, response)
	local player = Player:Get(name)
	name = player and player.name or name
	t.candidates[name] = {
		class = player.class or "Unknown",
		rank = player.rank or "Unknown",
		role = player.role or "NONE",
		response = response,
		ilvl = "",
		diff = "",
		gear1 = nil,
		gear2 = nil,
		votes = 0,
		note = nil,
		roll = nil,
		voters = {},
		haveVoted = false, -- Have we voted for this particular candidate in this session?
	}
end

function RCVotingFrame:SetupSession(session, t)
	t.added = true   -- This entry has been initiated
	t.haveVoted = false -- Have we voted for ANY candidate in this session?
	t.candidates = {}
	t.hasRolls = false -- Has random rolls been added to this session?
	for name in addon:GroupIterator() do
		self:SetupCandidate(t, name, "ANNOUNCED")
	end
	addon.Require "Services.VotingDemo":Populate(session, t)

	-- Init session toggle
	sessionButtons[session] = self:UpdateSessionButton(session, t.texture, t.link, t.awarded)
	sessionButtons[session]:Show()
end

function RCVotingFrame:Setup(table)
	--lootTable[session] = {bagged, lootSlot, awarded, name, link, quality, ilvl, type, subType, equipLoc, texture, boe}
	for session, t in ipairs(table) do -- and build the rest (candidates)
		if not t.added then
			self:SetupSession(session, t)
		end
	end
	-- Hide unused session buttons
	for i = #lootTable + 1, #sessionButtons do
		sessionButtons[i]:Hide()
	end
	session = 1
	self.frame.st:SetData(self:BuildSTRows())
	self:SwitchSession(session)
	if addon.isMasterLooter and db.autoAddRolls and not (lootTable[1] and lootTable[1].nofameDemo) then
		self:DoAllRandomRolls()
	end
end

function RCVotingFrame:HandleVote(voter, session, name, vote)
	if not (lootTable[session] and lootTable[session].candidates[name]) then return end
	voter = addon:UnitName(voter)
	-- Do the vote
	lootTable[session].candidates[name].votes = lootTable[session].candidates[name].votes + vote
	-- And update voters names
	if vote == 1 then
		tinsert(lootTable[session].candidates[name].voters, voter)
	else
		tDeleteItem(lootTable[session].candidates[name].voters, voter)
	end
	self.frame.st:Refresh()
	self:UpdatePeopleToVote()
end

--- Get a number of rolls ranged from 1 to 100 that's guaranteed to be unique.
--- @param numberToGenerate integer # The number of rolls to generate (max 100).
--- @return string # Comma seperated list of rolls.
function RCVotingFrame:GenerateNoRepeatRollTable(numberToGenerate)
	assert(numberToGenerate <= 100, "Can't generate more than 100 rolls at a time.")
	local rolls = TempTable:Acquire()
	for i = 1, 100 do
		rolls[i] = i
	end

	local t = TempTable:Acquire()
	for i = 1, numberToGenerate do
		if #rolls > 0 then
			-- Pick a random roll from the list and remove it
			local roll = tremove(rolls, math.random(#rolls))
			t[i] = roll
		end
	end
	TempTable:Release(rolls)
	return TempTable:ConcatAndRelease(t, ",")
end

local function insertRandomRollsSession(temp, k, rolls)
	tinsert(temp, k)
	tinsert(temp, ",")
	tinsert(temp, rolls)
	tinsert(temp, "|")
end

function RCVotingFrame:DoRandomRolls(session)
	---@type TempTable<string>
	local result = TempTable:Acquire()
	local rolls = self:GenerateNoRepeatRollTable(addon:GetNumGroupMembers())
	for k, v in ipairs(lootTable) do
		if addon:ItemIsItem(lootTable[session].link, v.link) then
			if #result == 0 then
				insertRandomRollsSession(result, k, rolls)
			else -- Handle duplicates
				tinsert(result, k .. "dupl" .. result[1] .. "|")
			end
		end
	end
	addon:Send("group", "srolls", TempTable:ConcatAndRelease(result))
end

function RCVotingFrame:DoAllRandomRolls()
	local sessionsDone = {}
	local temp = TempTable:Acquire()
	for ses, t in ipairs(lootTable) do
		if not sessionsDone[ses] and not t.hasRolls then -- Don't use auto rolls on session that requesting rolls from raid members.
			local rolls = self:GenerateNoRepeatRollTable(addon:GetNumGroupMembers())
			for k, v in ipairs(lootTable) do
				if addon:ItemIsItem(t.link, v.link) then
					sessionsDone[k] = true
					if ses == k then
						insertRandomRollsSession(temp, k, rolls)
					else
						tinsert(temp, k .. "dupl" .. ses .. "|")
					end
				end
			end
		end
	end
	addon:Send("group", "srolls", TempTable:ConcatAndRelease(temp))
end

-----------------------------------------------------------------
-- Comm Handlers
-----------------------------------------------------------------
function RCVotingFrame:OnChangeResponseReceived(ses, name, response)
	self:SetCandidateData(ses, name, "response", response)
	if session == ses then -- Only update if we're viewing the session
		self:Update()
	end
end

---@param data table<guid,string> List of players and sessions to set their response to "WAIT".
function RCVotingFrame:OnChangeToWaitReceived(data)
	local name
	for guid, v in pairs(data) do
		name = Player:Get(guid):GetName()
		for ses in v:gmatch("%d+") do
			self:SetCandidateData(tonumber(ses), name, "response", "WAIT")
			if session == ses then -- Only update if we're viewing the session
				self:Update()
			end
		end
	end
end

function RCVotingFrame:OnLootAckReceived(name, specID, ilvl, sessionData)
	local sesLen = next(sessionData.gear1)
	if sesLen and not (lootTable[sesLen] and lootTable[sesLen].candidates[name]) then
		-- LootAck received before lootTable
		tinsert(self.delayedLootAcks, { name, specID, ilvl, sessionData, })
		addon.Log:W("Received LootAck before lootTable, delaying processing. Name:", name, sesLen)
		return
	end
	for k, d in pairs(sessionData) do
		for ses, v in pairs(d) do
			if k == "gear1" or k == "gear2" then
				self:SetCandidateData(ses, name, k, ItemUtils:UncleanItemString(v))
			else
				self:SetCandidateData(ses, name, k, v)
			end
		end
	end
	for i = 1, #lootTable do
		self:SetCandidateData(i, name, "specID", specID)
		self:SetCandidateData(i, name, "ilvl", ilvl)
		if not sessionData.response[i] then
			-- We might already have an response, so don't override unless it's announced
			if self:GetCandidateData(i, name, "response") == "ANNOUNCED" then
				self:SetCandidateData(i, name, "response", "WAIT")
			end
			-- This response == true means autopass
		elseif sessionData.response[i] == true then
			self:SetCandidateData(i, name, "response", "AUTOPASS")
		end
		if session == i then -- Only update if we're viewing the session
			self:Update()
		end
	end
end

function RCVotingFrame:OnAwardedReceived(s, winner)
	self:ScheduleTimer(function()
		moreInfoData = addon:GetLootDBStatistics() -- Just update it on every award
		self:UpdateItemAwardHistory()
	end, 1)                                  -- Make sure we've received the history data before updating
	if not lootTable[s] then return end      -- We might not have lootTable - e.g. if we just reloaded
	local oldWinner = lootTable[s].awarded
	for k, v in ipairs(lootTable) do
		if addon:ItemIsItem(v.link, lootTable[s].link) then
			if oldWinner and not addon:UnitIsUnit(oldWinner, winner) then -- reawarded
				self:SetCandidateData(k, oldWinner, "response", self:GetCandidateData(k, oldWinner, "real_response"))
			end
			local oldResponse = self:GetCandidateData(k, winner, "response")
			if oldResponse == "AWARDED" then
				-- We never want to record "Awarded" as the real response.
				-- If we haven't already set "real_response" then somethings broken :(
				if not self:GetCandidateData(k, winner, "real_response") then
					ErrorHandler:LogError("Response is 'AWARDED' without a recorded 'real_response'")
					addon.Log:D(k, v.link)
				end
			else
				self:SetCandidateData(k, winner, "real_response", oldResponse)
			end
			self:SetCandidateData(k, winner, "response", "AWARDED")
		end
	end
	lootTable[s].awarded = winner
	local nextSession = self:FetchUnawardedSession()
	if addon.isMasterLooter and nextSession then -- ML should move to the next item on award
		self:SwitchSession(nextSession)
	else
		self:SwitchSession(session) -- Use switch session to update awardstring
	end
end

function RCVotingFrame:OnBaggedReceived(s)
	self:ScheduleTimer(function()
		moreInfoData = addon:GetLootDBStatistics() -- Just update it on every award
		self:UpdateItemAwardHistory()
	end, 1)                                  -- Make sure we've received the history data before updating
	if not lootTable[s] then return end      -- We might not have lootTable - e.g. if we just reloaded
	lootTable[s].baggedInSession = true
	lootTable[s].awarded = true
	local nextSession = self:FetchUnawardedSession()
	if addon.isMasterLooter and nextSession then -- ML should move to the next item on award
		self:SwitchSession(nextSession)
	else
		self:SwitchSession(session) -- Use switch session to update awardstring
	end
end

function RCVotingFrame:OnOfflineTimerReceived()
	for i = 1, #lootTable do
		for name in pairs(lootTable[i].candidates) do
			if self:GetCandidateData(i, name, "response") == "ANNOUNCED" then
				addon.Log:D("No response from:", i, name)
				self:SetCandidateData(i, name, "response", "NOTHING")
			end
		end
		if session == i then -- Only update if we're viewing the session
			self:Update()
		end
	end
end

function RCVotingFrame:OnResponseReceived(name, ses, data)
	for k, v in pairs(data) do
		self:SetCandidateData(ses, name, k, v)
	end
	if session == ses then -- Only update if we're viewing the session
		self:Update()
	end
end

---@param data integer[] Array of session to reset all rolls on.
function RCVotingFrame:OnResetRollsReceived(data)
	for _, ses in ipairs(data) do
		lootTable[ses].hasRolls = false
		for name in pairs(lootTable[ses].candidates) do
			self:SetCandidateData(ses, name, "roll", nil)
		end
		if session == ses then -- Only update if we're viewing the session
			self:Update()
		end
	end
end

---@param candidates string[] List of transmittable player GUIDs of candidates that should reroll.
---@param lt LootTable
function RCVotingFrame:OnReRollReceived(candidates, lt)
	for ses, data in pairs(lt) do
		if data.isRoll then
			for _, guid in ipairs(candidates) do
				local name = Player:Get(guid).name
				self:SetCandidateData(data.session, name, "roll", nil)
			end
		end
		if session == ses then -- Only update if we're viewing the session
			self:Update()
		end
	end
end

--- @deprecated
function RCVotingFrame:OnRollsReceived(ses, table)
	for name, roll in pairs(table) do
		self:SetCandidateData(ses, name, "roll", roll)
	end
	if session == ses then -- Only update if we're viewing the session
		self:Update()
	end
end

local function reversedSort(a, b) return a > b end

---@param ses integer The Session the rolls belongs to.
---@param rolls string Comma seperated list of rolls.
function RCVotingFrame:OnRRollsReceived(ses, rolls)
	if not lootTable[ses] then
		return addon.Log:E("Trying to add rolls to non-existent session:", ses)
	end
	-- Create and sort candidates
	local candidates = TempTable:Acquire()
	for name in pairs(lootTable[ses].candidates) do
		tinsert(candidates, name)
	end

	-- The rolls received corrosponds to our candidates in alphabetical order.
	-- By reverse sorting, we can pop the last element and assign it as we go.
	table.sort(candidates, reversedSort)
	for roll in rolls:gmatch("%d+") do
		local candidate = tremove(candidates)
		self:SetCandidateData(ses, candidate, "roll", tonumber(roll))
	end
	TempTable:Release(candidates)
	lootTable[ses].hasRolls = true
	if session == ses then -- Only update if we're viewing the session
		self:Update()
	end
end

---@param rolls string Rolls in the following format: `"session,roll...|session..."` OR `"session,roll...|session.."dupl"..duplicateOf"`
--- e.g.: `"1,29,3|3,59,57|"` for session 1 & 3 with two rolls.
--- or: `"1,29,3|2dupl1|3,59,57|4dupl3|"` where session 1 & 3 are specified, and session 2 & 4 are duplicates of session 1 & 3 respectively.
function RCVotingFrame:OnSessionRollsReceived(rolls)
	-- Create and sort candidates
	local candidates = TempTable:Acquire()
	for name in pairs(lootTable[session].candidates) do
		tinsert(candidates, name)
	end
	table.sort(candidates) -- No reverse sort here, as we need them multiple times.
	for sessionRolls in rolls:gmatch("(.-)|") do
		if sessionRolls:find("dupl") then
			local session, duplicateOf = sessionRolls:match("(%d+)dupl(%d+)")
			session = tonumber(session)
			duplicateOf = tonumber(duplicateOf)
			for _, name in ipairs(candidates) do
				self:SetCandidateData(session, name, "roll", self:GetCandidateData(duplicateOf, name, "roll"))
			end
		else
			local _, sEnd, session = string.find(sessionRolls, "(%d+),")
			session = tonumber(session)
			sessionRolls = string.sub(sessionRolls, sEnd + 1)
			if lootTable[session] then
				local count = 1
				for roll in sessionRolls:gmatch("%d+") do
					self:SetCandidateData(session, candidates[count], "roll", tonumber(roll))
					count = count + 1
				end
				lootTable[session].hasRolls = true
			else
				addon.Log:E("Trying to add rolls to non-existent session:", session)
			end
		end
	end
	TempTable:Release(candidates)
	self:Update()
end

function RCVotingFrame:OnRollReceived(name, roll, sessions)
	for _, ses in ipairs(sessions) do
		self:SetCandidateData(ses, name, "roll", roll)
		if session == ses then -- Only update if we're viewing the session
			self:Update()
		end
	end
end

function RCVotingFrame:OnReconnectReceived(rlootTable)
	lootTable = rlootTable
	for _, data in ipairs(rlootTable) do
		for _, cand in pairs(data.candidates) do
			for _, voter in ipairs(cand.voters) do
				if addon:UnitIsUnit(voter, "player") then -- WE've voted
					data.haveVoted = true
					cand.haveVoted = true
				end
			end
		end
	end
	self:Update()
	self:UpdatePeopleToVote()
end

function RCVotingFrame:OnLootTableAdditionsReceived(_, lt)
	local oldLenght = #lootTable
	for k, v in pairs(lt) do
		lootTable[k] = v
	end
	-- Add the sessions in order to avoid messing with SessionButtons
	for i = oldLenght + 1, #lootTable do
		self:SetupSession(i, lootTable[i])
		if addon.isMasterLooter and db.autoAddRolls then
			self:DoRandomRolls(i)
		end
	end
	self:CheckAndHandleCandidateChanges(oldLenght)
	self:SwitchSession(session)
end

function RCVotingFrame:OnRequestVotesReceived(ses)
	if not lootTable[ses] then return end       -- We might not have lootTable - e.g. if we just reloaded
	if not addon.isCouncil then return end      -- Only council should be able to request votes
	if self:HasVotedInSession(ses) then return end -- Don't request votes if we've already voted
	addon:Print(string.format(L["ML_REQUEST_VOTES"], addon:GetClassIconAndColoredName(addon.masterLooter), ses,
		ItemUtils:GetItemTextWithIcon(lootTable[ses].link)))
end

---@param ses integer
function RCVotingFrame:HasVotedInSession(ses)
	if not lootTable[ses] then return false end -- We might not have lootTable - e.g. if we just reloaded
	return lootTable[ses].haveVoted or false
end

--- Ensures all sessions has the exact same candidates.
---@param oldLastSession integer Last session before adding new sessions
function RCVotingFrame:CheckAndHandleCandidateChanges(oldLastSession)
	if oldLastSession == #lootTable then return end
	-- Build a list of all candidates registered
	-- We only need to check the old last session and the first new session
	local candidates = TempTable:Acquire()
	for i = oldLastSession, oldLastSession + 1 do
		for name in pairs(lootTable[i].candidates) do
			candidates[name] = true
		end
	end
	-- Find changed candidates
	local hasMissing = false
	local addedCandidates = TempTable:Acquire()
	for name in pairs(candidates) do
		for i = oldLastSession, oldLastSession + 1 do
			if not lootTable[i].candidates[name] then
				hasMissing = true
				addedCandidates[name] = true
			end
		end
	end
	-- Setup any added candidates
	if hasMissing then
		local candidatesInData = TempTable:Acquire()
		for _, data in ipairs(self.frame.st.data) do
			candidatesInData[data.name] = true
		end
		for name in pairs(addedCandidates) do
			for i in ipairs(lootTable) do
				if not lootTable[i].candidates[name] then
					self:SetupCandidate(lootTable[i], name, "NOTELIGIBLE")
				end
			end
			-- Any new candidates also needs to be added to row data
			if not candidatesInData[name] then
				tinsert(self.frame.st.data, { name = name, cols = self:BuildSTCols(), })
			end
		end
		addon.Log:D("Candidates changed:", #addedCandidates)
		TempTable:Release(candidatesInData)
		self.frame.st:SortData()
	else
		addon.Log:D("No changes to candidates")
	end
	TempTable:Release(candidates)
	TempTable:Release(addedCandidates)
end

local itemAwardHistoryCache = {}
local function cacheItemAwardHistory(item)
	local itemID = ItemUtils:GetItemIDFromLink(item)
	if not itemID then return end

	local his = addon:GetHistoryDB()
	local ret = TempTable:Acquire()
	for name in addon:GroupIterator() do
		if his[name] then -- might not have a history
			for _, loot in ipairs(his[name]) do
				if itemID == ItemUtils:GetItemIDFromLink(loot.lootWon) then
					addon.Log:D("Found single winner of ", loot.lootWon, name)
					if not ret[name] then ret[name] = {} end
					tinsert(ret[name], loot)
				end
			end
		end
	end

	if not itemAwardHistoryCache[item] then
		itemAwardHistoryCache[item] = {}
	end
	for wname, data in pairs(ret) do
		itemAwardHistoryCache[item][wname] = data
	end

	TempTable:Release(ret)
end

--- items are expected to be a table of from [i] = itemLink
local function cacheMultipleItemAwardHistory(items)
	if not items or #items == 0 then return end

	local itemIDs = TempTable:Acquire()
    local ret = TempTable:Acquire()
	local itemId = nil
	for _, item in ipairs(items) do
        ret[item] = {}
		itemId = ItemUtils:GetItemIDFromLink(item)
		if itemId then
			itemIDs[itemId] = item
		end
	end

	local his = addon:GetHistoryDB()
	for name in addon:GroupIterator() do
		if his[name] then -- might not have a history
			for _, loot in ipairs(his[name]) do
				local id = ItemUtils:GetItemIDFromLink(loot.lootWon)
				if id and itemIDs[id] then
					-- addon.Log:D("Found winner of ", loot.lootWon, name)
					if not ret[itemIDs[id]][name] then ret[itemIDs[id]][name] = {} end
					tinsert(ret[itemIDs[id]][name], loot)
				end
			end
		end
	end

	for item, data in pairs(ret) do
		itemAwardHistoryCache[item] = data
	end

	TempTable:Release(ret)
	TempTable:Release(itemIDs)
end

--- Fetches recipients of the input item
--- @param item ItemLink|ItemID
--- @return table<name,table<i,HistoryEntry>>
function RCVotingFrame:GetItemAwardHistory(item)
	if not item then return end
	if not itemAwardHistoryCache[item] then -- Not cached, do so
		cacheItemAwardHistory(item)
	end
	return itemAwardHistoryCache[item]
end

--- Fetches item award info for all items in session.
--- Items can be fetched with `GetItemAwardHistory`.
function RCVotingFrame:UpdateItemAwardHistory()
	local items = TempTable:Acquire()
	for i, data in pairs(lootTable) do
		items[i] = data.link
	end
	cacheMultipleItemAwardHistory(items)
	TempTable:Release(items)
end

------------------------------------------------------------------
--	Visuals
-- @section Visuals
------------------------------------------------------------------
--@param forceUpdate If false/nil, updates will be delayed to only happen once every MIN_UPDATE_INTERVAL
function RCVotingFrame:Update(forceUpdate)
	needUpdate = false
	if not forceUpdate and noUpdateTimeRemaining > 0 then
		needUpdate = true; return
	end
	if not self.frame then return end                                                              -- No updates when it doesn't exist
	if not lootTable[session] then return addon.Log:D("VotingFrame:Update() without lootTable!!") end -- No updates if lootTable doesn't exist.
	noUpdateTimeRemaining = MIN_UPDATE_INTERVAL
	self:UpdateInsights()
	self.frame.st:SortData()
	self.frame.st:SortData() -- It appears that there is a bug in lib-st that only one SortData() does not use the "sortnext" to correct sort the rows.
	-- update awardString
	if lootTable[session] and lootTable[session].baggedInSession then
		self.frame.awardString:SetText(L["The item will be awarded later"])
		self.frame.awardString:Show()
		self.frame.awardStringPlayer:Hide()
		self.frame.awardStringPlayer.classIcon:Hide()
	elseif lootTable[session] and lootTable[session].awarded then
		self.frame.awardString:SetText(L["Item was awarded to"])
		self.frame.awardString:Show()
		local name = lootTable[session].awarded
		self.frame.awardStringPlayer:SetText(addon.Ambiguate(name))
		local c = addon:GetClassColor(lootTable[session].candidates[name].class)
		self.frame.awardStringPlayer:SetTextColor(c.r, c.g, c.b, c.a)
		self.frame.awardStringPlayer:Show()
		-- Hack-reuse the SetCellClassIcon function
		addon.SetCellClassIcon(nil, self.frame.awardStringPlayer.classIcon, nil, nil, nil, nil, nil, nil, nil,
			lootTable[session].candidates[name].class)
		self.frame.awardStringPlayer.classIcon:Show()
	else
		self.frame.awardString:Hide()
		self.frame.awardStringPlayer:Hide()
		self.frame.awardStringPlayer.classIcon:Hide()
	end
	-- This only applies to the ML
	if addon.isMasterLooter then
		-- Update close button text
		if active then
			self.frame.abortBtn:SetText(L["Abort"])
		else
			self.frame.abortBtn:SetText(_G.CLOSE)
		end
		self.frame.disenchant:SetShown(not lootTable[session].nofameDemo)
	else -- Non-MLs:
		self.frame.abortBtn:SetText(_G.CLOSE)
		self.frame.disenchant:Hide()
	end
	if #self.frame.st.filtered < #self.frame.st.data then            -- Some row is filtered in this session
		self.frame.filter.Text:SetTextColor(0.86, 0.5, 0.22)         -- #db8238
	else
		self.frame.filter.Text:SetTextColor(_G.NORMAL_FONT_COLOR:GetRGB()) --#ffd100
	end
	if db.modules["RCVotingFrame"].alwaysShowTooltip then
		self.frame.itemTooltip:SetOwner(self.frame.content, "ANCHOR_NONE")
		self.frame.itemTooltip:SetHyperlink(lootTable[session].link)
		self.frame.itemTooltip:Show()
		self.frame.itemTooltip:SetPoint("TOP", self.frame, "TOP", 0, 0)
		self.frame.itemTooltip:SetPoint("RIGHT", sessionButtons[#lootTable], "LEFT", 0, 0)
	else
		self.frame.itemTooltip:Hide()
	end
end

updateFrame:SetScript("OnUpdate", function(self, elapsed)
	if noUpdateTimeRemaining > elapsed then
		noUpdateTimeRemaining = noUpdateTimeRemaining - elapsed
	else
		noUpdateTimeRemaining = 0
	end
	if needUpdate and noUpdateTimeRemaining <= 0 then
		RCVotingFrame:Update()
	end
end)

function RCVotingFrame:SwitchSession(s)
	addon.Log:D("SwitchSession", s)
	addon:SendMessage("RCSessionChangedPre", s)
	-- Start with setting up some statics
	session = s
	local t = lootTable[s] -- Shortcut
	self.frame.itemIcon:SetNormalTexture(t.texture)
	self.frame.itemText:SetText(t.link)
	self.frame.iState:SetText(self:GetItemStatus(t.link))
	local bonusText = addon:GetItemBonusText(t.link, "/")
	if bonusText ~= "" then bonusText = "+ " .. bonusText end
	self.frame.itemLvl:SetText(_G.ITEM_LEVEL_ABBR .. ": " .. (t.ilvl or ""))
	-- Set a proper item type text
	self.frame.itemType:SetText(addon:GetItemTypeText(t.link, t.subType, t.equipLoc, t.typeID, t.subTypeID, t.classes,
		t.token, t.relic))
	self.frame.bonuses:SetText(bonusText)

	-- Owner
	if t.owner and t.candidates[t.owner] then
		-- Hack-reuse the SetCellClassIcon function
		addon.SetCellClassIcon(nil, self.frame.ownerString.icon, nil, nil, nil, nil, nil, nil, nil,
			t.candidates[t.owner].class)
		self.frame.ownerString.icon:Show()
		self.frame.ownerString.owner:SetText(addon.Ambiguate(t.owner))
		local c = addon:GetClassColor(t.candidates[t.owner].class)
		self.frame.ownerString.owner:SetTextColor(c.r, c.g, c.b, c.a)
		self.frame.ownerString.owner:Show()
	elseif t.owner then -- We have a owner, probably a boss name
		self.frame.ownerString.icon:Hide()
		self.frame.ownerString.owner:SetText(t.owner)
		self.frame.ownerString.owner:SetTextColor(1, 1, 1, 1)
		self.frame.ownerString.owner:Show()
	else -- Assume there's no owner, shouldn't happen
		self.frame.ownerString.icon:Hide()
		self.frame.ownerString.owner:Hide()
	end

	self:UpdateSessionButtons()

	-- Since we switched sessions, we want to sort by score
	local j = 1
	for i in ipairs(self.frame.st.cols) do
		self.frame.st.cols[i].sort = nil
		if self.frame.st.cols[i].colName == "score" then j = i end
	end
	self.frame.st.cols[j].sort = 1
	FauxScrollFrame_OnVerticalScroll(self.frame.st.scrollframe, 0, self.frame.st.rowHeight,
		function() self.frame.st:Refresh() end)                                                                                  -- Reset scrolling to 0
	self:Update(true)
	self:UpdatePeopleToVote()
	self:UpdateMoreInfo()
	addon:SendMessage("RCSessionChangedPost", s)
end

function RCVotingFrame:BuildSTCols()
	local data = {}
	for num, col in ipairs(self.scrollCols) do
		data[num] = { value = "", colName = col.colName, }
	end
	return data
end

function RCVotingFrame:BuildSTRows()
	local rows = {}
	local i = 1
	for name in addon:GroupIterator() do
		local data = self:BuildSTCols()
		rows[i] = {
			name = name,
			cols = data,
		}
		i = i + 1
	end
	if lootTable[1] and lootTable[1].nofameDemo then
		for name, candidate in pairs(lootTable[1].candidates) do
			if candidate.simulated then
				tinsert(rows, { name = name, cols = self:BuildSTCols(), })
			end
		end
	end
	return rows
end

local invertedEnumMiscellaneousSubclass = tInvert(Enum.ItemMiscellaneousSubclass)

function RCVotingFrame:UpdateMoreInfo(row, data)
	local name
	if data and row then
		name = data[row].name
	else -- Try to extract the name from the selected row
		-- 3.15.4: Had an error with this
		local selection = self.frame.st:GetSelection()
		if selection and self.frame.st:GetRow(selection) then
			local srow = self.frame.st:GetRow(selection)
			name = srow and srow.name or nil
		end
	end

	if not moreInfo or not name then -- Hide the frame
		return self.frame.moreInfo:Hide()
	end

	local tip = self.frame.moreInfo -- shortening
	tip:SetOwner(self.frame.content, "ANCHOR_TOPRIGHT")

	tip:AddLine(self:GetInsightCandidateName(name, 16))
	self:AddInsights(tip, name)
	if moreInfoData and moreInfoData[name] then
		local r, g, b
		tip:AddLine(L["Latest item(s) won"])
		for _, v in ipairs(moreInfoData[name]) do -- extract latest awarded items
			local _, itemType, _, location, _, classID, subClassID = C_Item.GetItemInfoInstant(v[1])
			local locationText = getglobal(location) or (classID == Enum.ItemClass.Miscellaneous and
					Enum.ItemMiscellaneousSubclass.Junk == subClassID and L["Armor Token"]) or
				classID == Enum.ItemClass.Miscellaneous and invertedEnumMiscellaneousSubclass[subClassID]
				or itemType
			if v[3] then r, g, b = unpack(v[3], 1, 3) end
			tip:AddDoubleLine(locationText .. " " .. ItemUtils:GetDisplayLink(v[1]), v[2], 1, 1, 1, r or 1, g or 1, b or 1)
		end
		tip:AddLine(" ") -- spacer
		tip:AddLine(_G.TOTAL)
		table.sort(moreInfoData[name].totals.responses,
			function(a, b) return type(a[2]) == "number" and type(b[2]) == "number" and a[2] > b[2] or false end)
		for _, v in pairs(moreInfoData[name].totals.responses) do
			if v[3] then r, g, b = unpack(v[3], 1, 3) end
			tip:AddDoubleLine(v[1], v[2], r or 1, g or 1, b or 1, r or 1, g or 1, b or 1)
		end
		if moreInfoData[name].totals.tokens[addon.currentInstanceName] then
			tip:AddLine(" ")
			tip:AddDoubleLine(L["Tier tokens received from here:"],
				moreInfoData[name].totals.tokens[addon.currentInstanceName], 1, 1, 1, 1, 1, 1)
		end
		tip:AddDoubleLine(L["Number of raids received loot from:"], moreInfoData[name].totals.raids.num, 1, 1, 1, 1, 1, 1)
		tip:AddDoubleLine(L["Total items received:"], moreInfoData[name].totals.total, 0, 1, 1, 0, 1, 1)

		-- Winners of the item
		local awardHistory = self:GetItemAwardHistory(lootTable[session].link)
		-- The names needs sorting
		local sortedAwardHistory = TempTable:Acquire()
		local i = 1
		for cName in pairs(awardHistory) do
			sortedAwardHistory[i] = cName
			i = i + 1
		end
		table.sort(sortedAwardHistory)

		tip:AddLine(" ")
		tip:AddDoubleLine(format(L["lootHistory_moreInfo_winnersOfItem"], lootTable[session].link))
		if #sortedAwardHistory == 0 then
			tip:AddLine(_G.NONE)
		end
		for _, wname in ipairs(sortedAwardHistory) do
			for _, entry in ipairs(awardHistory[wname]) do
				local ilvl = select(4, C_Item.GetItemInfo(entry.lootWon))
				local player = Player:Get(wname)
				tip:AddDoubleLine(addon:GetClassIconAndColoredName(player), addon:GetHistoryDisplayResponse(entry.response) .. " |cffffffffilvl: " .. ilvl,
					1, 1, 1, unpack(entry.color, 1, 3))
			end
		end
		TempTable:Release(sortedAwardHistory)
	else
		tip:AddLine(L["No entries in the Loot History"])
	end
	tip:Show()
	tip:SetAnchorType("ANCHOR_RIGHT", 0, -tip:GetHeight())
end

function RCVotingFrame:GetFrame()
	if self.frame then return self.frame end
	addon.Log:D("Creating RCVotingFrame")
	-- Container and title
	---@class DefaultRCLootCouncilFrame : RCFrame
	local f = addon.UI:NewNamed("RCFrame", UIParent, "DefaultRCLootCouncilFrame", addon.DISPLAY_NAME, 250,
		510)
	-- Scrolling table
	function f.UpdateSt()
		if f.st then -- It might already be created, so just update the cols
			f.st:Hide()
			f.st = nil
		end
		local st = addon.UI:New("LibST", f.content, self.scrollCols, NUM_ROWS, ROW_HEIGHT,
			{ ["r"] = 1.0, ["g"] = 0.9, ["b"] = 0.0, ["a"] = 0.5, })
		st.frame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 10)
		st:RegisterEvents({
			["OnClick"] = function(rowFrame, cellFrame, data, cols, row, realrow, column, table, button, ...)
				local candidate = row and lootTable[session].candidates[data[realrow].name]
				if candidate and candidate.simulated then
					if button == "LeftButton" then self:UpdateMoreInfo(realrow, data) end
					return true
				end
				if button == "RightButton" and row then
					menuFrame.name = data[realrow].name
					MSA_ToggleDropDownMenu(1, nil, menuFrame, cellFrame, 0, 0);
				elseif button == "LeftButton" and row then -- Update more info
					self:UpdateMoreInfo(realrow, data)
					if IsAltKeyDown() then
						if CommsRestrictions:IsRestricted() then
							return addon:Print(L.chat_restrictions_enabled)
						end
						local name = data[realrow].name
						LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_AWARD",
							self:GetAwardPopupData(session, name, lootTable[session].candidates[name]))
					end
				end
				-- Return false to have the default OnClick handler take care of left clicks
				return false
			end,
		})
		-- We also want to show moreInfo on mouseover
		st:RegisterEvents({
			["OnEnter"] = function(rowFrame, cellFrame, data, cols, row, realrow, column, table, button, ...)
				if row then self:UpdateMoreInfo(realrow, data) end
				-- Return false to have the default OnEnter handler take care mouseover
				return false
			end,
		})
		-- We also like to return to the actual selected player when we remove the mouse
		st:RegisterEvents({
			["OnLeave"] = function(rowFrame, cellFrame, data, cols, row, realrow, column, table, button, ...)
				self:UpdateMoreInfo()
				return false
			end,
		})
		st:SetFilter(RCVotingFrame.filterFunc)
		st:EnableSelection(true)
		f.st = st
		f:SetWidth(f.st.frame:GetWidth() + 20)
	end

	f.UpdateSt()

	--[[------------------------------
		Session item icon and strings
	    ------------------------------]]
	local item = addon.UI:New("IconBordered", f.content, "Interface/ICONS/INV_Misc_QuestionMark")
	item:SetMultipleScripts({
		OnEnter = function()
			if not lootTable then return; end
			addon:CreateHypertip(lootTable[session].link)
			GameTooltip:AddLine("")
			GameTooltip:AddLine(L["always_show_tooltip_howto"], nil, nil, nil, true)
			GameTooltip:Show()
		end,
		OnLeave = function() addon:HideTooltip() end,
		OnClick = function()
			if not lootTable then return; end
			if (IsModifiedClick()) then
				HandleModifiedItemClick(lootTable[session].link);
			end
			if item.lastClick and GetTime() - item.lastClick <= 0.5 then
				db.modules["RCVotingFrame"].alwaysShowTooltip = not db.modules["RCVotingFrame"].alwaysShowTooltip
				self:Update()
			else
				item.lastClick = GetTime()
			end
		end,
	})
	item:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -15)
	item:SetSize(50, 50)
	f.itemIcon = item

	f.itemTooltip = addon:CreateGameTooltip("votingframe", f.content)

	local iTxt = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	iTxt:SetPoint("TOPLEFT", item, "TOPRIGHT", 8, 0)
	iTxt:SetText(L["Something went wrong :'("]) -- Set text for reasons
	f.itemText = iTxt

	local ilvl = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	ilvl:SetPoint("TOPLEFT", iTxt, "BOTTOMLEFT", 0, -5)
	ilvl:SetTextColor(1, 1, 1) -- White
	ilvl:SetText("")
	f.itemLvl = ilvl

	local iState = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	iState:SetPoint("LEFT", ilvl, "RIGHT", 5, 0)
	iState:SetTextColor(0, 1, 0, 1) -- Green
	iState:SetText("")
	iState:SetJustifyH("LEFT")
	f.iState = iState

	local iType = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	iType:SetPoint("TOPLEFT", ilvl, "BOTTOMLEFT", 0, -5)
	iType:SetTextColor(0.5, 1, 1) -- Turqouise
	iType:SetText("")
	f.itemType = iType

	f.bonuses = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.bonuses:SetPoint("LEFT", f.itemType, "RIGHT", 1, 0)
	f.bonuses:SetTextColor(0.2, 1, 0.2) -- Green
	f.bonuses:SetJustifyV("BOTTOM")
	--#end----------------------------

	-- Abort button
	local b1 = addon:CreateButton(_G.CLOSE, f.content)
	b1:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -40)
	b1:SetScript("OnClick", function()
		-- This needs to be dynamic if the ML has changed since this was first created
		if addon.isMasterLooter and active then
			LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_ABORT")
		else
			self:Hide()
		end
	end)
	f.abortBtn = b1

	-- More info button
	local b2 = CreateFrame("Button", nil, f.content, "UIPanelButtonTemplate")
	b2:SetSize(25, 25)
	b2:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)
	if moreInfo then
		b2:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up");
		b2:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down");
	else
		b2:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
		b2:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
	end
	b2:SetScript("OnClick", function(button)
		moreInfo = not moreInfo
		db.modules["RCVotingFrame"].moreInfo = moreInfo
		if moreInfo then -- show the more info frame
			button:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up");
			button:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down");
		else -- hide it
			button:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
			button:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
		end
		self:UpdateMoreInfo()
	end)
	b2:SetScript("OnEnter", function() addon:CreateTooltip(L["Click to expand/collapse more info"]) end)
	b2:SetScript("OnLeave", function() addon:HideTooltip() end)
	f.moreInfoBtn = b2

	f.moreInfo = CreateFrame("GameTooltip", "RCVotingFrameMoreInfo", f.content, "GameTooltipTemplate")
	f.moreInfo:SetIgnoreParentScale(true)
	f.moreInfo:SetClampedToScreen(addon:Getdb().moreInfoClampToScreen)
	f.content:SetScript("OnSizeChanged", function()
		f.moreInfo:SetScale(Clamp(f:GetScale() * 0.6, .4, .9))
	end)

	-- Filter
	local b3 = addon:CreateButton(_G.FILTER, f.content)
	b3:SetPoint("RIGHT", b1, "LEFT", -10, 0)
	b3:SetScript("OnClick", function(self) MSA_ToggleDropDownMenu(1, nil, filterMenu, self, 0, 0) end)
	b3:SetScript("OnEnter", function() addon:CreateTooltip(L["Deselect responses to filter them"]) end)
	b3:SetScript("OnLeave", function() addon:HideTooltip() end)
	f.filter = b3

	-- Disenchant button
	local b4 = addon:CreateButton(_G.ROLL_DISENCHANT, f.content)
	b4:SetPoint("RIGHT", b3, "LEFT", -10, 0)
	b4:SetScript("OnClick", function(self) MSA_ToggleDropDownMenu(1, nil, enchanters, self, 0, 0) end)
	--b4:SetNormalTexture("Interface\\Icons\\INV_Enchant_Disenchant")
--	b4:Hide() -- hidden by default
	f.disenchant = b4

	self:CreateInsightWidgets(f)

	-- Number of votes
	local rf = CreateFrame("Frame", nil, f.content)
	rf:SetWidth(100)
	rf:SetHeight(20)
	if b2 then rf:SetPoint("RIGHT", b2, "LEFT", -10, 0) else rf:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -20) end
	rf:SetScript("OnLeave", function()
		addon:HideTooltip()
	end)
	local rft = rf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	rft:SetPoint("CENTER", rf, "CENTER")
	rft:SetText(" ")
	rft:SetTextColor(0, 1, 0, 1) -- Green
	rf.text = rft
	rf:SetWidth(rft:GetStringWidth())
	f.rollResult = rf

	-- Owner
	f.ownerString = {}
	f.ownerString.icon = addon.UI:New("Icon", f.content)
	f.ownerString.icon:SetPoint("LEFT", f.iState, "RIGHT", 5, 0)
	f.ownerString.icon:SetSize(15, 15)
	f.ownerString.icon:Hide()

	f.ownerString.owner = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.ownerString.owner:SetPoint("LEFT", f.ownerString.icon, "RIGHT")
	f.ownerString.owner:Hide()

	-- Award string
	local awdstr = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	awdstr:SetPoint("CENTER", f.content, "TOP", 0, -35)
	awdstr:SetText(L["Item was awarded to"])
	awdstr:SetTextColor(1, 1, 0, 1) -- Yellow
	awdstr:Hide()
	f.awardString = awdstr
	awdstr = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	awdstr:SetPoint("TOP", f.awardString, "BOTTOM", 8.5, -3)
	awdstr:SetText("PlayerName")
	awdstr:SetTextColor(1, 1, 1, 1) -- White
	awdstr:Hide()
	f.awardStringPlayer = awdstr
	local awdtx = f.content:CreateTexture()
	awdtx:SetTexture("Interface/ICONS/INV_Sigil_Thorim.png")
	function awdtx:SetNormalTexture(tex) self:SetTexture(tex) end

	function awdtx:GetNormalTexture() return self end

	awdtx:SetPoint("RIGHT", awdstr, "LEFT", -2, 0)
	awdtx:SetSize(15, 15)
	awdtx:Hide()
	f.awardStringPlayer.classIcon = awdtx

	-- Session toggle
	local stgl = CreateFrame("Frame", nil, f.content)
	stgl:SetWidth(40)
	stgl:SetHeight(f:GetHeight())
	stgl:SetPoint("TOPRIGHT", f, "TOPLEFT", -2, 0)
	f.sessionToggleFrame = stgl
	sessionButtons = {}

	-- Set a proper width
	f:SetWidth(f.st.frame:GetWidth() + 20)
	self.frame = f
	return f;
end

function RCVotingFrame:UpdatePeopleToVote()
	local hasVoted = {}
	local shouldVote = {}
	for _, player in pairs(Council:Get()) do
		tinsert(shouldVote, player.name)
	end

	-- Find out who have voted
	for name in pairs(lootTable[session].candidates) do
		for _, voter in pairs(lootTable[session].candidates[name].voters) do
			if not tContains(hasVoted, voter) then
				tinsert(hasVoted, voter)
				tDeleteItem(shouldVote, voter)
			end
		end
	end
	local numCouncil = Council:GetNum()
	if numCouncil == 0 then
		self.frame.rollResult.text:SetText(L["Couldn't find any councilmembers in the group"])
		self.frame.rollResult.text:SetTextColor(1, 0, 0, 1) -- Red
	elseif #shouldVote == 0 then
		self.frame.rollResult.text:SetText(L["Everyone have voted"])
		self.frame.rollResult.text:SetTextColor(0, 1, 0, 1) -- Green
	elseif #shouldVote > 0 then
		self.frame.rollResult.text:SetText(format(L["x out of x have voted"], #hasVoted, numCouncil))
		self.frame.rollResult.text:SetTextColor(1, 1, 0, 1) -- Yellow
	else
		addon.Log:D("#voters > #councilInGroup ?")
	end
	-- Sort the lists
	table.sort(hasVoted)
	table.sort(shouldVote)
	self.frame.rollResult:SetScript("OnEnter", function()
		GameTooltip:SetOwner(UIParent, "ANCHOR_CURSOR")
		GameTooltip:AddLine(L["The following council members have voted"])
		for _, name in ipairs(hasVoted) do
			GameTooltip:AddLine(addon:GetClassIconAndColoredName(name))
		end
		if #shouldVote > 0 then
			GameTooltip:AddLine(L["Missing votes from:"])
			for _, name in ipairs(shouldVote) do
				GameTooltip:AddLine(addon:GetClassIconAndColoredName(name))
			end
		end
		GameTooltip:Show()
	end)
	self.frame.rollResult:SetWidth(self.frame.rollResult.text:GetStringWidth())
end

function RCVotingFrame:UpdateSessionButtons()
	for i, t in ipairs(lootTable) do
		sessionButtons[i] = self:UpdateSessionButton(i, t.texture, t.link, t.awarded)
	end
end

function RCVotingFrame:UpdateSessionButton(i, texture, link, awarded)
	local btn = sessionButtons[i]
	if not btn then -- create the button
		if not self.frame then self.frame = self:GetFrame() end
		btn = addon.UI:NewNamed("IconBordered", self.frame.sessionToggleFrame, "RCSessionButton" .. i, texture)
		if i == 1 then
			btn:SetPoint("TOPRIGHT", self.frame.sessionToggleFrame)
		elseif mod(i, 10) == 1 then
			btn:SetPoint("TOPRIGHT", sessionButtons[i - 10], "TOPLEFT", -2, 0)
		else
			btn:SetPoint("TOP", sessionButtons[i - 1], "BOTTOM", 0, -2)
		end
		btn:SetScript("Onclick", function() RCVotingFrame:SwitchSession(i); end)
		btn.check = btn:CreateTexture("RCSessionButton" .. i .. "CheckMark", "OVERLAY")
		btn.check:SetTexture("interface/raidframe/readycheck-ready")
		btn.check:SetDesaturated(true)
		btn.check:SetAllPoints()
		btn.check:Hide()
	end
	-- then update it
	btn:SetNormalTexture(texture or "Interface\\InventoryItems\\WoWUnknownItem01")
	btn:GetNormalTexture():SetDrawLayer("BACKGROUND")
	btn.check:Hide()
	local lines = { format(L["Click to switch to 'item'"], link), }
	if i == session then
		btn:SetBorderColor("yellow")
		btn.check:SetVertexColor(1, 1, 0, 1)
		if awarded then
			btn.check:Show()
		end
	elseif awarded then
		btn:SetBorderColor("green")
		btn.check:SetVertexColor(0, 1, 0, 1)
		btn.check:Show()
		tinsert(lines, L["This item has been awarded"])
	else
		btn:SetBorderColor("white") -- white
	end
	btn:SetScript("OnEnter", function() addon:CreateTooltip(unpack(lines)) end)
	return btn
end

---@param parent Frame
---@param link ItemLink|ItemString
---@param owner string
---@param reason string
local function CreateNontradeableButton(parent, link, owner, reason)
	local texture = select(5, C_Item.GetItemInfoInstant(link))
	local b = nontradeableButtonPool:Acquire()
	b:SetParent(parent)
	b:ClearAllPoints()
	b:Init(texture or "Interface\\ICONS\\INV_Misc_QuestionMark")
	b:Desaturate()
	b:SetScript("OnEnter", function()
		addon:CreateHypertip(link)
		GameTooltip:AddLine(" ")
		GameTooltip:AddDoubleLine(L["Looted by:"], addon:GetUnitClassColoredName(addon.Ambiguate(owner)))
		GameTooltip:AddDoubleLine(L["Non-tradeable reason:"], L["non_tradeable_reason_" .. tostring(reason)], nil, nil,
			nil, 1, 1, 1)
		GameTooltip:Show()
	end)
	b:SetAlpha(0.7)
	b:Show()
	return b
end

local TRADEABLES_OFFSET_X = 5
local TRADEABLES_OFFSET_Y = -2
local BONUS_ROLL_OFFSET = 1000
function RCVotingFrame:AddBonusRoll(owner, link)
	if not link or link == "" then return end
    self.numBonusRolls = self.numBonusRolls + 1
	local b = CreateNontradeableButton(self.frame.content, link, owner, "bonus_roll")
	local maxCols = math.ceil(self.frame:GetWidth() / 2 / (b:GetWidth() + TRADEABLES_OFFSET_X))
	if self.numBonusRolls == 1 then
		b:SetPoint("TOPRIGHT", self.frame.content, "BOTTOMRIGHT", 0, TRADEABLES_OFFSET_Y)
	elseif self.numBonusRolls % maxCols == 1 then
		b:SetPoint("TOPRIGHT", self.nonTradeablesButtons[BONUS_ROLL_OFFSET + self.numBonusRolls - maxCols], "BOTTOMRIGHT", 0, TRADEABLES_OFFSET_Y)
	else
		b:SetPoint("RIGHT", self.nonTradeablesButtons[BONUS_ROLL_OFFSET + self.numBonusRolls - 1], "LEFT", -TRADEABLES_OFFSET_X)
	end
    b:SetBorderColor("yellow")
	self.nonTradeablesButtons[BONUS_ROLL_OFFSET + self.numBonusRolls] = b
end

function RCVotingFrame:AddNonTradeable(owner, reason, link)
    if not link or link == "" then return end
	self.numNonTradeables = self.numNonTradeables + 1
	local b = CreateNontradeableButton(self.frame.content, link, owner, reason)
    local maxCols = math.ceil(self.frame:GetWidth() / 2 / (b:GetWidth() + TRADEABLES_OFFSET_X))
	addon.Log:D("maxCols", maxCols)
	if self.numNonTradeables == 1 then
        b:SetPoint("TOPLEFT", self.frame.content, "BOTTOMLEFT", 0, TRADEABLES_OFFSET_Y)
	elseif self.numNonTradeables % maxCols == 1 then
		b:SetPoint("TOPLEFT", self.nonTradeablesButtons[self.numNonTradeables - maxCols], "BOTTOMLEFT",
			0, TRADEABLES_OFFSET_Y)
	else
		b:SetPoint("LEFT", self.nonTradeablesButtons[self.numNonTradeables - 1], "RIGHT", TRADEABLES_OFFSET_X)
	end
	if reason == "rejected_trade" then
		b:SetBorderColor("purple")
	else
		b:SetBorderColor("grey")
	end
	self.nonTradeablesButtons[self.numNonTradeables] = b
end

function RCVotingFrame:ResetNonTradeables()
	for _, button in pairs(self.nonTradeablesButtons) do
		button:Hide()
		button:SetScript("OnEnter", nil)
		nontradeableButtonPool:Release(button)
	end
	self.numBonusRolls = 0
	self.numNonTradeables = 0
	wipe(self.nonTradeablesButtons)
end

----------------------------------------------------------
--	Lib-st data functions (not particular pretty, I know)
-- @section Lib-st data funcs.
----------------------------------------------------------
function RCVotingFrame:GetDiffColor(num)
	if num == "" then num = 0 end -- Can't compare empty string
	local green, red, grey = { 0, 1, 0, 1, }, { 1, 0, 0, 1, }, { 0.75, 0.75, 0.75, 1, }
	if num > 0 then return green end
	if num < 0 then return red end
	return grey
end

local doOnceChecker = false

function RCVotingFrame.SetCellClass(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	if not (lootTable[session] and lootTable[session].candidates[name] and lootTable[session].candidates[name].class) then
		addon.Log:E("Missing data for 'SetCellClass'", session, name)
		ErrorHandler:ThrowSilentError(format("SetCellClass: Session: %d Name: %s Class: %s", session, name,
			tostring(lootTable[session].candidates[name] and lootTable[session].candidates[name].class)))
		if not doOnceChecker then
			doOnceChecker = true
			addon.Log:E("lootTable[1].candidates:")
			for candName in pairs(lootTable[1].candidates) do
				addon.Log:E(candName)
			end
		end
		-- 28/8-25: It appears people can be added to a session with the wrong realm name,
		-- but be in `data[realrow].name` with the correct realm name.
		-- If the name is there, we should have all the info to create them, so just add them.
		-- This should also fix any issues arrising in other handlers.
		Player:Get(name)
		if name and name ~= "" then
			RCVotingFrame:SetupCandidate(lootTable[session], name, "ANNOUNCED")
			addon.Log:D("Added missing player", name, "lootTable")
		else
			return
		end
	end
	local specID = lootTable[session].candidates[name].specID
	local _, specName, _, specIcon = GetSpecializationInfoByID(specID or 0)
	if specIcon and db.showSpecIcon then
		frame:SetNormalTexture(specIcon);
		frame:GetNormalTexture():SetTexCoord(0, 1, 0, 1);
	else
		addon.SetCellClassIcon(rowFrame, frame, data, cols, row, realrow, column, fShow, table,
			lootTable[session].candidates[name].class)
	end
	data[realrow].cols[column].value = lootTable[session].candidates[name].class or ""

	frame:SetScript("OnLeave", addon.UI.HideTooltip)
	frame:SetScript("OnEnter", function()
		local class = lootTable[session].candidates[name].class
		local classText = addon:WrapTextInClassColor(class, addon.classTagNameToDisplayName[class])
		if specName then
			addon:CreateTooltip(addon:AddClassIconToText(class, classText, 16),
				addon:AddSpecIconToText(specID, specName, 14))
		else
			addon:CreateTooltip(addon:AddClassIconToText(class, classText, 16))
		end
	end)
end

function RCVotingFrame.SetCellName(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	if addon:UnitIsUnit(name, lootTable[session].owner) then
		frame.text:SetText("|TInterface\\LOOTFRAME\\LootToast:0:0:0:0:1024:256:610:640:224:256|t" ..
		addon.Ambiguate(name))
	else
		frame.text:SetText(addon.Ambiguate(name))
	end
	data[realrow].cols[column].value = name or ""
	if not lootTable[session].candidates[name] then return end
	local c = addon:GetClassColor(lootTable[session].candidates[name].class)
	frame.text:SetTextColor(c.r, c.g, c.b, c.a)
end

function RCVotingFrame.SetCellRank(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	frame.text:SetText(lootTable[session].candidates[name].rank)
	frame.text:SetTextColor(addon:GetResponseColor(lootTable[session].typeCode or lootTable[session].equipLoc,
		lootTable[session].candidates[name].response))
	data[realrow].cols[column].value = lootTable[session].candidates[name].rank or ""
end

function RCVotingFrame.SetCellRole(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	local role = addon.Utils:TranslateRole(lootTable[session].candidates[name].role)
	frame.text:SetText(role)
	frame.text:SetTextColor(addon:GetResponseColor(lootTable[session].typeCode or lootTable[session].equipLoc,
		lootTable[session].candidates[name].response))
	data[realrow].cols[column].value = role or ""
end

function RCVotingFrame.SetCellResponse(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	local response = addon:GetResponse(lootTable[session].typeCode or lootTable[session].equipLoc,
		lootTable[session].candidates[name].response)
	local text = response.text
	if (IsInInstance() and select(4, UnitPosition("player")) ~= select(4, UnitPosition(Ambiguate(name, "short"))))
		-- Mark as out of instance if the current player is in an instance and the raider is in other instancemap
		or ((not IsInInstance()) and UnitPosition(Ambiguate(name, "short")) ~= nil) then
		-- If the current player is not in an instance, mark as out of instance if 1st return of UnitPosition is not nil
		-- This function returns nil if the raider is in any instance.
		text = text .. " (" .. L["Out of instance"] .. ")"
	end
	frame:SetScript("OnEnter", function()
		local realResponseID = RCVotingFrame:GetCandidateData(session, name, "real_response")
		if RCVotingFrame:GetCandidateData(session, name, "response") == "AWARDED" and realResponseID then
			addon:CreateTooltip(addon:GetColoredResponseText(lootTable[session].typeCode or lootTable[session].equipLoc,
				realResponseID))
		end
		-- Using the user events seems more reliable and performant
		table:FireUserEvent(frame, "OnEnter", addon.noop, rowFrame, frame, data, cols, row, realrow, column, table)
		RCVotingFrame:UpdateMoreInfo(realrow, data)
	end)
	frame:SetScript("OnLeave", function()
		addon.UI.HideTooltip()
		table:FireUserEvent(frame, "OnLeave", addon.noop, rowFrame, frame, data, cols, row, realrow, column, table)
		RCVotingFrame:UpdateMoreInfo()
	end)
	frame.text:SetText(text)
	frame.text:SetTextColor(unpack(response.color))
end

function RCVotingFrame.SetCellIlvl(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	frame.text:SetText(db.iLvlDecimal and addon.round(lootTable[session].candidates[name].ilvl, 2) or
	addon.round(lootTable[session].candidates[name].ilvl))
	data[realrow].cols[column].value = lootTable[session].candidates[name].ilvl or ""
end

function RCVotingFrame.SetCellDiff(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	frame.text:SetText(lootTable[session].candidates[name].diff)
	frame.text:SetTextColor(unpack(RCVotingFrame:GetDiffColor(lootTable[session].candidates[name].diff)))
	data[realrow].cols[column].value = lootTable[session].candidates[name].diff or ""
end

function RCVotingFrame.SetCellGear(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local gear = data[realrow].cols[column].colName -- gear1 or gear2
	local name = data[realrow].name
	gear = lootTable[session].candidates[name][gear] -- Get the actual gear
	if gear then
		local texture = select(5, C_Item.GetItemInfoInstant(gear))
		if texture then
			frame:SetNormalTexture(texture)
		end
		frame:SetScript("OnEnter", function() addon:CreateHypertip(gear) end)
		frame:SetScript("OnLeave", function() addon:HideTooltip() end)
		frame:SetScript("OnClick", function()
			if IsModifiedClick() then
				HandleModifiedItemClick(select(2, C_Item.GetItemInfo(gear)));
			end
		end)
		frame:Show()
	else
		frame:Hide()
	end
end

function RCVotingFrame.SetCellVotes(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	frame:SetScript("OnEnter", function()
		if not addon.mldb.anonymousVoting or (db.showForML and addon.isMasterLooter) then
			if not addon.mldb.hideVotes or (addon.mldb.hideVotes and (lootTable[session].haveVoted or (addon.mldb.observe and not addon.isCouncil))) then
				addon:CreateTooltip(L["Voters"], unpack((function()
					local ret = {}
					for i, name in ipairs(lootTable[session].candidates[name].voters) do
						ret[i] = addon:GetUnitClassColoredName(name)
					end
					return ret
				end)()
				))
			end
		end
	end)
	frame:SetScript("OnLeave", function() addon:HideTooltip() end)
	local val = lootTable[session].candidates[name].votes
	data[realrow].cols[column].value = val -- Set the value for sorting reasons
	frame.text:SetText(val)

	if addon.mldb.hideVotes then
		if not lootTable[session].haveVoted and addon.isCouncil then
			frame.text:SetText(0)
			data[realrow].cols[column].value = 0 -- Don't background sort when we can't see the votes
		end
	end
end

function RCVotingFrame.SetCellVote(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	if not active or lootTable[session].awarded or lootTable[session].candidates[name].simulated then
		if frame.voteBtn then
			frame.voteBtn:Hide()
		end
		return
	end
	if addon.isCouncil or addon.isMasterLooter then -- Only let the right people vote
		if not frame.voteBtn then                -- create it
			frame.voteBtn = addon:CreateButton(L["Vote"], frame)
			frame.voteBtn:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
			frame.voteBtn:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
		end
		frame.voteBtn:SetScript("OnClick", function(btn)
			addon.Log:D("Vote button pressed")
			if CommsRestrictions:IsRestricted() then
				return addon:Print(L.chat_restrictions_enabled)
			end
			if IsAltKeyDown() then
				RCVotingFrame:RequestVotes(session)
				return
			end
			if lootTable[session].candidates[name].haveVoted then -- unvote
				addon:Send("group", "vote", session, name, -1)
				lootTable[session].candidates[name].haveVoted = false

				-- Check if that was our only vote
				local haveVoted = false
				for _, v in pairs(lootTable[session].candidates) do
					if v.haveVoted then haveVoted = true end
				end
				lootTable[session].haveVoted = haveVoted
			else -- vote
				-- Test if they may vote for themselves
				if not addon.mldb.selfVote and addon:UnitIsUnit("player", name) then
					return addon:Print(L["The Master Looter doesn't allow votes for yourself."])
				end
				-- Test if they're allowed to cast multiple votes
				if not addon.mldb.multiVote then
					if lootTable[session].haveVoted then
						return addon:Print(L["The Master Looter doesn't allow multiple votes."])
					end
				end
				-- Do the vote
				addon:Send("group", "vote", session, name, 1)
				lootTable[session].candidates[name].haveVoted = true
				lootTable[session].haveVoted = true
			end
		end)
		frame.voteBtn:Show()
		if lootTable[session].candidates[name].haveVoted then
			frame.voteBtn:SetText(L["Unvote"])
		else
			frame.voteBtn:SetText(L["Vote"])
		end
	end
end

function RCVotingFrame.SetCellNote(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	local note = lootTable[session].candidates[name].note
	local f = frame.noteBtn or CreateFrame("Button", nil, frame)
	f:SetSize(ROW_HEIGHT, ROW_HEIGHT)
	f:SetPoint("CENTER", frame, "CENTER")
	f:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	if note then
		f:SetNormalTexture("Interface/BUTTONS/UI-GuildButton-PublicNote-Up.png")
		f:SetScript("OnEnter", function() addon:CreateTooltip(_G.LABEL_NOTE, note) end) -- _G.LABEL_NOTE == "Note" in English
		f:SetScript("OnLeave", function() addon:HideTooltip() end)
		data[realrow].cols[column].value = 1                                      -- Set value for sorting compability
	else
		f:SetScript("OnEnter", nil)
		f:SetNormalTexture("Interface/BUTTONS/UI-GuildButton-PublicNote-Disabled.png")
		data[realrow].cols[column].value = 0
	end
	frame.noteBtn = f
end

function RCVotingFrame.SetCellRoll(rowFrame, frame, data, cols, row, realrow, column, fShow, table, ...)
	local name = data[realrow].name
	frame.text:SetText(lootTable[session].candidates[name].roll or "")
	data[realrow].cols[column].value = lootTable[session].candidates[name].roll or ""
end

function RCVotingFrame.filterFunc(table, row)
	db = addon:Getdb()
	if not db.modules["RCVotingFrame"].filters then return true end -- db hasn't been initialized, so just show it
	if not row then return true end
	local name = row.name
	if not (lootTable[session] and lootTable[session].candidates[name]) then
		ErrorHandler:ThrowSilentError(string.format("Couldn't get rank at session %d for candidate %s", session,
			tostring(name)))
		return true
	end
	local rank = lootTable[session].candidates[name] and lootTable[session].candidates[name].rank

	if db.modules["RCVotingFrame"].filters.alwaysShowOwner then
		if addon:UnitIsUnit(name, lootTable[session].owner) then
			return true
		end
	end

	local candidate = lootTable[session].candidates[name]
	if not candidate.simulated then
		if rank and guildRanks[rank] then
			if not db.modules["RCVotingFrame"].filters.ranks[guildRanks[rank]] then
				return false
			end
		elseif not db.modules["RCVotingFrame"].filters.ranks.notInYourGuild then
			return false
		end
	end

	local response = candidate.response
	if not candidate.simulated and not db.modules["RCVotingFrame"].filters.showPlayersCantUseTheItem then
		local v = lootTable[session]
		if addon.AutoPass:AutoPassCheck(v.link, v.equipLoc, v.typeID, v.subTypeID, v.classes, lootTable[session].candidates[row.name].class) then
			return false
		end
	end

	if response == "AUTOPASS" or response == "PASS" or type(response) == "number" then
		return db.modules["RCVotingFrame"].filters[response]
	else -- Filter out the status texts
		return db.modules["RCVotingFrame"].filters["STATUS"]
	end
end

function ResponseSort(table, rowa, rowb, sortbycol)
	local column = table.cols[sortbycol]
	local a, b = table:GetRow(rowa), table:GetRow(rowb);
	if not (a and b) then return false end
	if not (lootTable[session].candidates[a.name] and lootTable[session].candidates[a.name].response) or not (lootTable[session].candidates[b.name] and lootTable[session].candidates[b.name].response) then
		return true
	end
	a, b =
		addon:GetResponse(lootTable[session].typeCode or lootTable[session].equipLoc,
			lootTable[session].candidates[a.name].response).sort,
		addon:GetResponse(lootTable[session].typeCode or lootTable[session].equipLoc,
			lootTable[session].candidates[b.name].response).sort
	if not a or not b then
		return a or b or 0
	end
	if a == b then
		if column.sortnext then
			local nextcol = table.cols[column.sortnext];
			if nextcol and not (nextcol.sort) then
				if nextcol.comparesort then
					return nextcol.comparesort(table, rowa, rowb, column.sortnext);
				else
					return table:CompareSort(rowa, rowb, column.sortnext);
				end
			end
		end
		return false
	else
		local direction = column.sort or column.defaultsort or 1
		if direction == 1 then
			return a < b;
		else
			return a > b;
		end
	end
end

function GuildRankSort(table, rowa, rowb, sortbycol)
	local column = table.cols[sortbycol]
	local a, b = table:GetRow(rowa), table:GetRow(rowb);
	-- Extract the rank index from the name, fallback to 100 if not found
	a = a and guildRanks[lootTable[session].candidates[a.name].rank] or 100
	b = b and guildRanks[lootTable[session].candidates[b.name].rank] or 100
	if a == b then
		if column.sortnext then
			local nextcol = table.cols[column.sortnext];
			if nextcol and not (nextcol.sort) then
				if nextcol.comparesort then
					return nextcol.comparesort(table, rowa, rowb, column.sortnext);
				else
					return table:CompareSort(rowa, rowb, column.sortnext);
				end
			end
		end
		return false
	else
		local direction = column.sort or column.defaultsort or 1
		if direction == 1 then
			return a < b;
		else
			return a > b;
		end
	end
end

--- Function for getting the data passed to RCLOOTCOUNCIL_CONFIRM_AWARD
-- Note reason must be nil for ML:Award() to use responseID (Finicky, I know...)
function RCVotingFrame:GetAwardPopupData(session, name, data, reason)
	return {
		session     = session,
		winner      = name,
		responseID  = data.real_response or data.response,
		reason      = reason,
		votes       = data.votes,
		gear1       = data.gear1,
		gear2       = data.gear2,
		isTierRoll  = data.isTier,
		isRelicRoll = data.isRelic,
		link        = lootTable[session].link,
		isToken     = lootTable[session].token,
		note        = data.note,
		equipLoc    = lootTable[session].equipLoc,
		texture     = lootTable[session].texture,
		typeCode    = lootTable[session].typeCode,
		boss        = lootTable[session].boss,
	}
end

function RCVotingFrame:GetRerollData(session, isRoll, noAutopass)
	local v = lootTable[session]
	return {
		session    = session,
		string     = ItemUtils:GetTransmittableItemString(v.link),
		noAutopass = noAutopass,
		typeCode   = lootTable[session].typeCode,
		isRoll     = isRoll,
		owner      = v.owner,
	}
end

-- Do an Reannouncement.
--@param namePred: true or string or func. Determine what candidate should be reannounced. true to reannounce to all candidates. string for specific candidate.
--@param sesPred: true or number or func. Determine what session should be reannounced. true to reannounce to all candidates. \
--		 number k to reannounce to session k and other sessions with the same item as session k.
--@param isRoll: true or false or false. Determine whether we are requesting rolls. true will request rolls and clear the current rolls.
--@param noAutopass: true or false or nil. Determine whether we force no autopass.
--@param announceInChat: true or false or nil. Determine if the reannounce sessions should be announced in chat.
function RCVotingFrame:ReannounceOrRequestRoll(namePred, sesPred, isRoll, noAutopass, announceInChat)
	addon.Log:D("ReannounceOrRequestRoll", namePred, sesPred, isRoll, noAutopass, announceInChat,
		MSA_DROPDOWNMENU_MENU_VALUE)
	local rerollTable = TempTable:Acquire()
	local changeResponseData = TempTable:Acquire()
	local rollsData = TempTable:Acquire()
	local councilInGroup = Council:GetCouncilInGroup()
	TempTable:Release(councilInGroup)

	for k, v in ipairs(lootTable) do
		if sesPred == true or (type(sesPred) == "number" and addon:ItemIsItem(lootTable[k].link, lootTable[sesPred].link)) or (type(sesPred) == "function" and sesPred(k)) then
			tinsert(rerollTable, RCVotingFrame:GetRerollData(k, isRoll, noAutopass))

			for name, _ in pairs(v.candidates) do
				if namePred == true or (type(namePred) == "string" and name == namePred) or (type(namePred) == "function" and namePred(name)) then
					if not isRoll then
						if not changeResponseData[name] then
							changeResponseData[name] = {}
						end
						tinsert(changeResponseData[name], k)
					end
				end
			end
			if isRoll then
				tinsert(rollsData, k)
			end
		end
	end

	if not isRoll then
		local changeResponseDataForTransmit = TempTable:Acquire()
		for name, v in pairs(changeResponseData) do
			changeResponseDataForTransmit[Player:Get(name):GetForTransmit()] = table.concat(v, ",")
		end
		addon:Send("group", "ResponseWait", changeResponseDataForTransmit)
		TempTable:Release(changeResponseDataForTransmit)
	end
	TempTable:Release(changeResponseData)

	if #rerollTable > 0 then
		if announceInChat then
			addon:GetActiveModule("masterlooter"):AnnounceItems(rerollTable)
		end

		if namePred == true then
			if isRoll then
				addon:Send("group", "reset_rolls", rollsData)
			end
			addon:Send("group", "reroll", rerollTable)
		else
			local candidates = TempTable:Acquire()
			for name in pairs(lootTable[session].candidates) do
				if (type(namePred) == "string" and name == namePred) or (type(namePred) == "function" and namePred(name)) then
					tinsert(candidates, Player:Get(name):GetForTransmit())
				end
			end
			if #candidates > 0 then
				addon:Send("group", "re_roll", candidates, rerollTable)
			else
				addon.Log:W("Lenght of candidates for reroll was 0!")
			end
			TempTable:Release(candidates)
		end
	end

	TempTable:Release(rerollTable)
	TempTable:Release(rollsData)
end

--- Request votes from the council.
---@param ses integer? Defaults to current session.
function RCVotingFrame:RequestVotes(ses)
	addon:Send("group", "request_votes", ses or session)
	addon:Print(L.VF_REQUEST_VOTES_SENT)
end

----------------------------------------------------
--	Dropdowns.
-- @section Dropdowns.
----------------------------------------------------
do
	function RCVotingFrame.rennaounceOrRequestRollCreateCategoryButton(category)
		return
		{ -- 3 Reannounce (and request rolls) to candidate
			onValue = function() return _G.MSA_DROPDOWNMENU_MENU_VALUE == "REANNOUNCE" or
				_G.MSA_DROPDOWNMENU_MENU_VALUE == "REQUESTROLL" end,
			value = function() return _G.MSA_DROPDOWNMENU_MENU_VALUE .. "_" .. category end,
			text = function(candidateName) return RCVotingFrame.reannounceOrRequestRollText(candidateName, category) end,
			notCheckable = true,
			hasArrow = true,
		}
	end

	-- The text of level2 and header of level 3 button of rennaounce (and request roll)
	--@param category: Used for level2 text to determine what text to shown.
	-- Level 3 text used the value of MSA_DROPDOWNMENU_MENU_VALUE to determine what to show
	function RCVotingFrame.reannounceOrRequestRollText(candidateName, category)
		if type(MSA_DROPDOWNMENU_MENU_VALUE) ~= "string" then return end

		local text = ""
		if category == "CANDIDATE" or MSA_DROPDOWNMENU_MENU_VALUE:find("_CANDIDATE$") then
			text = addon:GetClassIconAndColoredName(candidateName)
		elseif category == "GROUP" or MSA_DROPDOWNMENU_MENU_VALUE:find("_GROUP$") then
			text = _G.FRIENDS_FRIENDS_CHOICE_EVERYONE
		elseif category == "ROLL" or MSA_DROPDOWNMENU_MENU_VALUE:find("_ROLL$") then
			text = _G.ROLL .. ": " .. (lootTable[session].candidates[candidateName].roll or "")
		elseif category == "RESPONSE" or MSA_DROPDOWNMENU_MENU_VALUE:find("_RESPONSE$") then
			text = L["Response"] ..
			": " ..
			addon:GetColoredResponseText(lootTable[session].typeCode or lootTable[session].equipLoc,
				lootTable[session].candidates[candidateName].response)
		else
			addon.Log:D("Unexpected category or dropdown menu value: " ..
			tostring(category) .. " ," .. tostring(MSA_DROPDOWNMENU_MENU_VALUE))
		end

		return text
	end

	-- Do reannounce (and request rolls)
	-- whether request rolls, and who to reannounce is determined by the value of MSA_DROPDOWNMENU_MENU_VALUE
	--@param isThisItem true to reannounce on this item, false to reannounce on all items.
	function RCVotingFrame.reannounceOrRequestRollButton(candidateName, isThisItem)
		if type(MSA_DROPDOWNMENU_MENU_VALUE) ~= "string" then return end
		local namePred, sesPred
		if isThisItem then
			sesPred = function(k) return k == session or
				(not lootTable[k].awarded and addon:ItemIsItem(lootTable[k].link, lootTable[session].link)) end
		else
			sesPred = function(k) return not lootTable[k].awarded end
		end

		local isRoll = _G.MSA_DROPDOWNMENU_MENU_VALUE:find("^REQUESTROLL") and true or false

		local announceInChat = false
		if MSA_DROPDOWNMENU_MENU_VALUE:find("_CANDIDATE$") then
			namePred = candidateName
		elseif MSA_DROPDOWNMENU_MENU_VALUE:find("_GROUP$") then
			announceInChat = true -- Announce in chat when announce to group
			namePred = true
		elseif MSA_DROPDOWNMENU_MENU_VALUE:find("_ROLL$") then
			namePred = function(name) return lootTable[session].candidates[name].roll ==
				lootTable[session].candidates[candidateName].roll end
		elseif MSA_DROPDOWNMENU_MENU_VALUE:find("_RESPONSE$") then
			namePred = function(name) return lootTable[session].candidates[name].response ==
				lootTable[session].candidates[candidateName].response end
		else
			addon.Log:D("Unexpected dropdown menu value: " .. tostring(MSA_DROPDOWNMENU_MENU_VALUE))
		end

		local noAutopass = isThisItem and MSA_DROPDOWNMENU_MENU_VALUE:find("_CANDIDATE$") and true or false

		if isThisItem then
			RCVotingFrame:ReannounceOrRequestRoll(namePred, sesPred, isRoll, noAutopass, announceInChat)
			RCVotingFrame.reannounceOrRequestRollPrint(RCVotingFrame.reannounceOrRequestRollText(candidateName),
				isThisItem, isRoll)
		else -- Need to confirm to reannounce for all items.
			local target = RCVotingFrame.reannounceOrRequestRollText(candidateName)
			LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_REANNOUNCE_ALL_ITEMS", {
				text = target,
				isRoll = isRoll,
				func = function()
					RCVotingFrame:ReannounceOrRequestRoll(namePred, sesPred, isRoll, noAutopass, announceInChat)
					RCVotingFrame.reannounceOrRequestRollPrint(target, isThisItem, isRoll)
				end,
			})
		end
	end

	-- Print sth when the button or confirmation dialog is clicked.
	function RCVotingFrame.reannounceOrRequestRollPrint(target, isThisItem, isRoll)
		local itemText = isThisItem and ItemUtils:GetItemTextWithIcon(lootTable[session].link) or
			L["All unawarded items"]
		if isRoll then
			addon:Print(format(L["Requested rolls for 'item' from 'target'"], itemText, target))
		else
			addon:Print(format(L["Reannounced 'item' to 'target'"], itemText, target))
		end
	end

	--- The entries placed in the rightclick menu.
	-- Each level in the menu has it's own indexed entries, and each entry requires a text field as minimum,
	-- but can otherwise have the same values as normal DropDownMenus.
	-- To inject a new button, just call tinsert(RCVotingFrame.rightClickEntries[level], position, {--values})
	-- It shouldn't be nessecary to do more than once, just do it before the first session starts.
	--[[ Notes:
		Any value can be a function, which will be evaluated on creation. Functions gets candidateName and data (the data belonging to the candidate) as parameters.
		The func field also gets candidateName and data as params, but gets delivered as a function to the dropdown.
		There's three special fields to enable this kind of structure:
			onValue :String 				- This entry will only be shown if MSA_DROPDOWNMENU_MENU_VALUE matches onValue. This enables nesting.
			hidden  :boolean/function 	- The entry is only shown if this is false.
			special :String 				- Handles a couple of special cases that wasn't too suitable for the orignal creating (#lazy)
												- Cases: AWARD_FOR, CHANGE_RESPONSE, TIER_TOKENS
	]]
	RCVotingFrame.rightClickEntries = {
		{ -- Level 1
			{ -- 1 Title, player name
				text = function(name) return addon:GetClassIconAndColoredName(name, 14) end,
				isTitle = true,
				notCheckable = true,
				disabled = true,
			}, { -- 2 Spacer
			text = "",
			notCheckable = true,
			disabled = true,
		}, { -- 3 Award
			text = L["Award"],
			notCheckable = true,
			func = function(name, data)
				LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_AWARD", RCVotingFrame:GetAwardPopupData(session, name, data))
			end,
		}, { -- 4 Award for
			text = L["Award for ..."],
			value = "AWARD_FOR",
			notCheckable = true,
			hasArrow = true,
		}, { -- 5 Spacer
			text = "",
			notCheckable = true,
			disabled = true,
		}, { -- 6 Award later
			text = L["Award later"],
			notCheckable = true,
			disabled = function()
				return not lootTable[session] or lootTable[session].baggedInSession or lootTable[session].awarded
			end,
			func = function()
				LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_AWARD_LATER", { session = session, link = lootTable[session].link, })
			end,
		}, { -- 7 Change response
			text = L["Change Response"],
			value = "CHANGE_RESPONSE",
			hasArrow = true,
			notCheckable = true,
		}, { -- 8 Reannounce
			text = L["Reannounce ..."],
			value = "REANNOUNCE",
			hasArrow = true,
			notCheckable = true,
		}, { -- 9 Add rolls
			text = L["Add rolls"],
			notCheckable = true,
			func = function() RCVotingFrame:DoRandomRolls(session) end,
		}, { -- 10 Reannounce and request rolls
			text = _G.REQUEST_ROLL .. "...",
			value = "REQUESTROLL",
			hasArrow = true,
			notCheckable = true,
		}, { -- 11 Request Votes
			text = L.VF_REQUEST_VOTES,
			notCheckable = true,
			func = function()
				RCVotingFrame:RequestVotes(session)
			end,
		}
		, { -- 12 Remove from consideration
			text = L["Remove from consideration"],
			notCheckable = true,
			func = function(name)
				addon:Send("group", "change_response", session, name, "REMOVED")
			end,
		},
		},
		{ -- Level 2
			{ -- 1 AWARD_FOR
				special = "AWARD_FOR",
			}, { -- 2 CHANGE_RESPONSE
			special = "CHANGE_RESPONSE",
		}, -- 3,4,5,6,7,8,9 Reannounce (and request rolls) categories
			RCVotingFrame.rennaounceOrRequestRollCreateCategoryButton("CANDIDATE"),
			RCVotingFrame.rennaounceOrRequestRollCreateCategoryButton("GROUP"),
			RCVotingFrame.rennaounceOrRequestRollCreateCategoryButton("ROLL"),
			RCVotingFrame.rennaounceOrRequestRollCreateCategoryButton("RESPONSE"),
		},
		{ -- Level 3
			{ -- 1 Header text of reannounce (and request rolls)
				onValue = function()
					return type(_G.MSA_DROPDOWNMENU_MENU_VALUE) == "string" and
						(MSA_DROPDOWNMENU_MENU_VALUE:find("^REQUESTROLL") or MSA_DROPDOWNMENU_MENU_VALUE:find("^REANNOUNCE"))
				end,
				text = function(candidateName) return RCVotingFrame.reannounceOrRequestRollText(candidateName) end,
				notCheckable = true,
				isTitle = true,
				func = function(candidateName)
					return RCVotingFrame.reannounceOrRequestRollButton(candidateName, true)
				end,
			},
			{ -- 2 This item
				onValue = function()
					return type(_G.MSA_DROPDOWNMENU_MENU_VALUE) == "string" and
						(MSA_DROPDOWNMENU_MENU_VALUE:find("^REQUESTROLL") or MSA_DROPDOWNMENU_MENU_VALUE:find("^REANNOUNCE"))
				end,
				text = function()
					if type(_G.MSA_DROPDOWNMENU_MENU_VALUE) == "string" and MSA_DROPDOWNMENU_MENU_VALUE:find("^REQUESTROLL") then
						return L["This item"] .. " (" .. REQUEST_ROLL .. ")"
					else
						return L["This item"]
					end
				end,
				notCheckable = true,
				func = function(candidateName)
					return RCVotingFrame.reannounceOrRequestRollButton(candidateName, true)
				end,
			}, { -- 3 All unawarded items, only shown for "candidate" and "group" reannounce
			onValue = function()
				return type(_G.MSA_DROPDOWNMENU_MENU_VALUE) == "string" and
					(MSA_DROPDOWNMENU_MENU_VALUE:find("^REQUESTROLL") or MSA_DROPDOWNMENU_MENU_VALUE:find("^REANNOUNCE")) and
					(MSA_DROPDOWNMENU_MENU_VALUE:find("_CANDIDATE$") or MSA_DROPDOWNMENU_MENU_VALUE:find("_GROUP$"))
			end,
			text = function()
				if type(_G.MSA_DROPDOWNMENU_MENU_VALUE) == "string" and MSA_DROPDOWNMENU_MENU_VALUE:find("^REQUESTROLL") then
					return L["All unawarded items"] .. " (" .. REQUEST_ROLL .. ")"
				else
					return L["All unawarded items"]
				end
			end,
			notCheckable = true,
			func = function(candidateName)
				return RCVotingFrame.reannounceOrRequestRollButton(candidateName, false)
			end,
		},
		},
		-- More levels can be added with tinsert(RCVotingFrame.rightClickEntries, {-- new level})
	}
	-- NOTE Take care of info[] values when inserting new buttons
	local info = MSA_DropDownMenu_CreateInfo() -- Efficiency :)
	function RCVotingFrame.RightClickMenu(menu, level)
		if not addon.isMasterLooter then return end

		local candidateName = menu.name
		local data = lootTable[session].candidates[candidateName] -- Shorthand

		local value = _G.MSA_DROPDOWNMENU_MENU_VALUE
		for _, entry in ipairs(RCVotingFrame.rightClickEntries[level]) do
			info = MSA_DropDownMenu_CreateInfo()
			if not entry.special then
				if not entry.onValue or entry.onValue == value or (type(entry.onValue) == "function" and entry.onValue(candidateName, data)) then
					if (entry.hidden and type(entry.hidden) == "function" and not entry.hidden(candidateName, data)) or not entry.hidden then
						for name, val in pairs(entry) do
							if name == "func" then
								info[name] = function() -- This needs to be set as a func, but fed with our params
									if CommsRestrictions:IsRestricted() then
										return addon:Print(L.chat_restrictions_enabled)
									end
									return val(candidateName, data)
								end
							elseif type(val) == "function" then
								info[name] = val(candidateName, data) -- This needs to be evaluated
							else
								info[name] = val
							end
						end
						MSA_DropDownMenu_AddButton(info, level)
					end
				end
			elseif value == "AWARD_FOR" and entry.special == value then
				for k, v in ipairs(db.awardReasons) do
					if k > db.numAwardReasons then break end
					info.text = v.text
					info.notCheckable = true
					info.func = function()
						if CommsRestrictions:IsRestricted() then
							return addon:Print(L.chat_restrictions_enabled)
						end
						LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_AWARD",
							RCVotingFrame:GetAwardPopupData(session, candidateName, data, v))
					end
					MSA_DropDownMenu_AddButton(info, level)
				end
			elseif value == "CHANGE_RESPONSE" and entry.special == value then
				local v;
				for i = 1, addon:GetNumButtons(lootTable[session].typeCode or lootTable[session].equipLoc) do
					v = addon:GetResponse(lootTable[session].typeCode or lootTable[session].equipLoc, i)
					info.text = v.text
					info.colorCode = "|cff" .. addon.Utils:RGBToHex(unpack(v.color))
					info.notCheckable = true
					info.func = function()
						if CommsRestrictions:IsRestricted() then
							return addon:Print(L.chat_restrictions_enabled)
						end
						addon:Send("group", "change_response", session, candidateName, i)
					end
					MSA_DropDownMenu_AddButton(info, level)
				end
				-- Add pass button as well
				info.text = db.responses.default.PASS.text
				info.colorCode = "|cff" .. addon.Utils:RGBToHex(unpack(db.responses.default.PASS.color))
				info.notCheckable = true
				info.func = function()
					if CommsRestrictions:IsRestricted() then
						return addon:Print(L.chat_restrictions_enabled)
					end
					addon:Send("group", "change_response", session, candidateName, "PASS")
				end
				MSA_DropDownMenu_AddButton(info, level)
				info = MSA_DropDownMenu_CreateInfo()
				if addon.debug then -- Add all possible responses when debugging
					for k, val in pairs(db.responses.default) do
						if type(k) ~= "number" and k ~= "tier" and k ~= "relic" and k ~= "PASS" then
							info.text = val.text
							info.colorCode = "|cff" .. addon.Utils:RGBToHex(unpack(val.color))
							info.notCheckable = true
							info.func = function()
								if CommsRestrictions:IsRestricted() then
									return addon:Print(L.chat_restrictions_enabled)
								end
								addon:Send("group", "change_response", session, candidateName, k)
							end
							MSA_DropDownMenu_AddButton(info, level)
						end
					end
				end
				info = MSA_DropDownMenu_CreateInfo()
			end
		end
	end

	function RCVotingFrame.FilterMenu(menu, level)
		if level == 1 then                         -- Redundant
			if not db.modules["RCVotingFrame"].filters then -- Create the db entry
				addon.Log:D("Created VotingFrame filters")
				db.modules["RCVotingFrame"].filters = {}
			end

			-- Build the data table:
			local data = { ["STATUS"] = true, ["PASS"] = true, ["AUTOPASS"] = true }

			for i = 1, addon:GetNumButtons() do
				data[i] = i
			end

			local info = MSA_DropDownMenu_CreateInfo()
			info.text = _G.GENERAL
			info.isTitle = true
			info.notCheckable = true
			info.disabled = true
			MSA_DropDownMenu_AddButton(info, level)

			info = MSA_DropDownMenu_CreateInfo()
			info.text = L["Always show owner"]
			info.func = function()
				addon.Log:D("Update Filter")
				db.modules["RCVotingFrame"].filters.alwaysShowOwner = not db.modules["RCVotingFrame"].filters
				.alwaysShowOwner
				RCVotingFrame:Update(true)
			end
			info.checked = db.modules["RCVotingFrame"].filters.alwaysShowOwner
			MSA_DropDownMenu_AddButton(info, level)

			info = MSA_DropDownMenu_CreateInfo()
			info.text = L["Candidates that can't use the item"]
			info.func = function()
				addon.Log:D("Update Filter")
				db.modules["RCVotingFrame"].filters.showPlayersCantUseTheItem = not db.modules["RCVotingFrame"].filters
				.showPlayersCantUseTheItem
				RCVotingFrame:Update(true)
			end
			info.checked = db.modules["RCVotingFrame"].filters.showPlayersCantUseTheItem
			MSA_DropDownMenu_AddButton(info, level)

			info = MSA_DropDownMenu_CreateInfo()
			info.text = L["Responses"]
			info.isTitle = true
			info.notCheckable = true
			info.disabled = true
			MSA_DropDownMenu_AddButton(info, level)

			info = MSA_DropDownMenu_CreateInfo()
			for k in ipairs(data) do -- Make sure normal responses are on top
				info.text = addon:GetResponse("", k).text
				info.colorCode = "|cff" .. addon.Utils:RGBToHex(addon:GetResponseColor(nil, k))
				info.func = function()
					addon.Log:D("Update Filter")
					db.modules["RCVotingFrame"].filters[k] = not db.modules["RCVotingFrame"].filters[k]
					RCVotingFrame:Update(true)
				end
				info.checked = db.modules["RCVotingFrame"].filters[k]
				MSA_DropDownMenu_AddButton(info, level)
			end
			for k in pairs(data) do -- A bit redundency, but it makes sure these "specials" comes last
				if type(k) == "string" and k ~= "tier" and k ~= "relic" then
					if k == "STATUS" then
						info.text = L["Status texts"]
						info.colorCode = "|cffde34e2" -- purpleish
					else
						info.text = addon:GetResponse("", k).text
						info.colorCode = "|cff" .. addon.Utils:RGBToHex(addon:GetResponseColor(nil, k))
					end
					info.func = function()
						addon.Log:D("Update Filter")
						db.modules["RCVotingFrame"].filters[k] = not db.modules["RCVotingFrame"].filters[k]
						RCVotingFrame:Update(true)
					end
					info.checked = db.modules["RCVotingFrame"].filters[k]
					MSA_DropDownMenu_AddButton(info, level)
				end
			end

			info = MSA_DropDownMenu_CreateInfo()
			info.text = _G.RANK
			info.isTitle = true
			info.notCheckable = true
			info.disabled = true
			MSA_DropDownMenu_AddButton(info, level)

			info = MSA_DropDownMenu_CreateInfo()
			info.text = _G.RANK .. "..."
			info.notCheckable = true
			info.hasArrow = true
			info.value = "FILTER_RANK"
			MSA_DropDownMenu_AddButton(info, level)
		elseif level == 2 then
			if MSA_DROPDOWNMENU_MENU_VALUE == "FILTER_RANK" then
				info = MSA_DropDownMenu_CreateInfo()
				if IsInGuild() then
					for k = 1, GuildControlGetNumRanks() do
						info.text = GuildControlGetRankName(k)
						info.func = function()
							addon.Log:D("Update rank Filter", k)
							db.modules["RCVotingFrame"].filters.ranks[k] = not db.modules["RCVotingFrame"].filters.ranks
							[k]
							RCVotingFrame:Update(true)
						end
						info.checked = db.modules["RCVotingFrame"].filters.ranks[k]
						MSA_DropDownMenu_AddButton(info, level)
					end
				end

				info.text = L["Not in your guild"]
				info.func = function()
					addon.Log:D("Update rank Filter", "Not in your guild")
					db.modules["RCVotingFrame"].filters.ranks.notInYourGuild = not db.modules["RCVotingFrame"].filters
					.ranks.notInYourGuild
					RCVotingFrame:Update(true)
				end
				info.checked = db.modules["RCVotingFrame"].filters.ranks.notInYourGuild
				MSA_DropDownMenu_AddButton(info, level)
			end
		end
	end

	function RCVotingFrame.EnchantersMenu(menu, level)
		if level == 1 then
			local added = false
			info = MSA_DropDownMenu_CreateInfo()
			if not db.disenchant then
				return addon:Print(L["You haven't selected an award reason to use for disenchanting!"])
			end
			for name in addon:GroupIterator() do
				local player = Player:Get(name)
				if player.enchanter then
					local c = addon:GetClassColor(player.class)
					info.text = "|cff" ..
					addon.Utils:RGBToHex(c.r, c.g, c.b) .. addon.Ambiguate(name) .. "|r " ..
					tostring(player.enchantingLvl)
					info.notCheckable = true
					info.func = function()
						for k, v1 in ipairs(db.awardReasons) do
							if k > db.numAwardReasons then break end
							if v1.disenchant then
								local data = lootTable[session].candidates[name] -- Shorthand
								LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_AWARD",
									RCVotingFrame:GetAwardPopupData(session, name, data, v1))
								return
							end
						end
					end
					added = true
					MSA_DropDownMenu_AddButton(info, level)
				end
			end
			if not added then -- No enchanters available
				info.text = L["No (dis)enchanters found"]
				info.notCheckable = true
				info.isTitle = true
				MSA_DropDownMenu_AddButton(info, level)
			end
		end
	end
end

function RCVotingFrame:GetItemStatus(item)
	-- addon.Log:D("GetitemStatus", item)
	if not item then return "" end
	-- Retail has C_TooltipInfo
	if C_TooltipInfo and C_TooltipInfo.GetHyperlink then
		local tip = C_TooltipInfo.GetHyperlink(item)
		return tip and tip.lines and tip.lines[2] and tip.lines[2].type == Enum.TooltipDataLineType.None and tip.lines[2].leftText or ""
	end

	GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	GameTooltip:SetHyperlink(item)
	local text = ""
	if GameTooltip:NumLines() > 1 then           -- check that there is something here
		local line = getglobal("GameTooltipTextLeft2") -- Should always be line 2
		local t = line:GetText()
		-- The following color string should be there if we have a green status text
		if t then
			if strfind(t, "cFF 0FF 0") then
				text = t
			end
		end
	end
	GameTooltip:Hide()
	return text
end
