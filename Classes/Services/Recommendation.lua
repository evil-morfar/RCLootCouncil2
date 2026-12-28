--- Recommendation.lua Gathers what we know about the candidates, and finds the most suitable one for an item.
-- See CandidateScore.lua for how the score is calculated.

--- @type RCLootCouncil
local addon = select(2, ...)
local CandidateScore = addon.Require "Services.CandidateScore"
local GuildData = addon.Require "Data.GuildData"
local ItemUtils = addon.Require "Utils.Item"

---@class Services.Recommendation : Module
local Recommendation = addon.Init "Services.Recommendation"

local TRIAL_RANK = "Trial"
local SECONDS_PER_DAY = 24 * 60 * 60
local RANKS_CACHE_TIME = 60

--- Specs named differently in our best in slot lists than in Warcraft Logs
local BIS_LISTS = {
	DRUID = { Feral = { "Feral DPS", }, Guardian = { "Feral Tank", }, },
	HUNTER = { BeastMastery = { "Beast Mastery", }, Survival = { "Survival", "Survival Melee", }, },
	PALADIN = { Retribution = { "Retribution", "Shockadin", }, },
}

---@class GuildScoreOptions
addon.defaults.profile.guildScore = {
	raiderRank = "Raider", -- Lowest rank that counts as a raider
	recentDays = 14,    -- How long a received item counts as recent
	weights = CopyTable(CandidateScore.DEFAULT_WEIGHTS),
}

local private = {
	ranks = nil, ---@type table<string, integer>?
	ranksExpire = 0,
}

---@class CandidateInfo
---@field isBis boolean
---@field alreadyOwned boolean
---@field ilvlDiff number?
---@field recentItems integer
---@field isTrial boolean
---@field role string?
---@field attendance number?
---@field parse number?
---@field consumables number?
---@field firstSeen integer?

---@class RecommendationResult
---@field info table<string, CandidateInfo> Everyone in the session.
---@field entries table<string, RankedCandidate> Only those interested in the item, as everything below.
---@field ranked RankedCandidate[] Best candidate first.
---@field positions table<string, integer>
---@field recommended table<string, true> More than one if they're tied.

--- Evaluates the candidates of a session.
---@param session table? Entry from the voting frame's loot table.
---@return RecommendationResult? #Nil if the player isn't allowed to know.
function Recommendation:Get(session)
	if not (addon.isCouncil or addon.isMasterLooter) then return end
	if not (session and session.candidates) then return end
	local options = addon.db.profile.guildScore
	local result = { info = {}, entries = {}, positions = {}, recommended = {}, }

	local candidates = {}
	for name, candidate in pairs(session.candidates) do
		local demo = candidate.simulated and session.nofameDemo
		local info = private:GetInfo(name, candidate, session.link, options, demo)
		result.info[name] = info
		tinsert(candidates, {
			name = name,
			response = private:GetResponse(candidate),
			isTrial = info.isTrial,
			metrics = private:GetMetrics(info, demo),
		})
	end

	result.ranked = CandidateScore:Rank(candidates, options.weights)
	for i, entry in ipairs(result.ranked) do
		result.entries[entry.name] = entry
		result.positions[entry.name] = i
	end
	for _, entry in ipairs(CandidateScore:Recommend(candidates, options.weights)) do
		result.recommended[entry.name] = true
	end
	return result
end

--- @param class ClassFile
--- @param spec string? As named by Warcraft Logs. Every spec of the class is checked if unknown.
--- @param itemName string? In English.
--- @return boolean
function Recommendation:IsBis(class, spec, itemName)
	for _, list in ipairs(self:GetBisLists(class, spec)) do
		if list[itemName or ""] then return true end
	end
	return false
end

--- @return table<string, true>[]
function Recommendation:GetBisLists(class, spec)
	local lists, specs = {}, addon.BisData[class] or {}
	if spec then
		for _, name in ipairs(BIS_LISTS[class] and BIS_LISTS[class][spec] or { spec, }) do
			tinsert(lists, specs[name])
		end
	else
		for _, list in pairs(specs) do tinsert(lists, list) end
	end
	return lists
end

function Recommendation:ClearCache() private.ranks = nil end

---------------------------------------------
-- Internal functions
---------------------------------------------

---@return integer? #Nil for those who don't want the item.
function private:GetResponse(candidate)
	local response = candidate.response
	if response == "AWARDED" then response = candidate.real_response end
	return type(response) == "number" and response or nil
end

---@return CandidateInfo
function private:GetInfo(name, candidate, link, options, demo)
	local data, isTrial, recentItems, itemName
	if demo then
		data = candidate.simulated
		isTrial, recentItems, itemName = data.isTrial, data.recentItems, demo.itemName
	else
		data = GuildData:Get(name) or {}
		isTrial = self:IsTrial(candidate.rank, options.raiderRank)
		recentItems = self:GetNumRecentItems(name, options.recentDays)
		itemName = ItemUtils:GetItemNameFromLink(link)
	end
	return {
		isBis = Recommendation:IsBis(candidate.class, data.spec, itemName),
		alreadyOwned = self:HasEquipped(candidate, link),
		ilvlDiff = tonumber(candidate.diff),
		recentItems = recentItems,
		isTrial = isTrial,
		simulated = demo ~= nil,
		role = data.role or candidate.role,
		attendance = data.attendance,
		parse = data.parse,
		consumables = data.consumables,
		firstSeen = data.firstSeen,
	}
end

---@param info CandidateInfo
---@return table<ScoreMetric, number|string>
function private:GetMetrics(info, demo)
	local oldest = demo and demo.oldest or GuildData:GetOldest()
	local generated = demo and demo.generated or GuildData:GetGenerated()
	return {
		itemGain = CandidateScore:ItemGain(info),
		attendance = CandidateScore:Percentage(info.attendance),
		recentLoot = CandidateScore:RecentLoot(info.recentItems),
		parse = CandidateScore:Parse(info.parse, info.role),
		consumables = CandidateScore:Percentage(info.consumables),
		tenure = info.firstSeen and
			CandidateScore:Tenure(info.firstSeen, oldest, generated),
	}
end

function private:HasEquipped(candidate, link)
	local id = ItemUtils:GetItemIDFromLink(link)
	return id ~= nil and
		(id == ItemUtils:GetItemIDFromLink(candidate.gear1) or id == ItemUtils:GetItemIDFromLink(candidate.gear2))
end

--- Number of items won, except those given for reasons like disenchanting.
function private:GetNumRecentItems(name, days)
	local oldest, count = GetServerTime() - days * SECONDS_PER_DAY, 0
	for _, entry in ipairs(addon:GetHistoryDB()[name] or {}) do
		local time = tonumber((strsplit("-", entry.id or "", 2)))
		if time and time >= oldest and not entry.isAwardReason then count = count + 1 end
	end
	return count
end

--- Everyone below the raider rank counts as a trial, including those outside of the guild.
function private:IsTrial(rank, raiderRank)
	if not self.ranks or GetTime() > self.ranksExpire then
		self.ranks, self.ranksExpire = addon:GetGuildRanks(), GetTime() + RANKS_CACHE_TIME
	end
	if not self.ranks[raiderRank] then return rank == TRIAL_RANK end
	return (self.ranks[rank] or math.huge) > self.ranks[raiderRank]
end
