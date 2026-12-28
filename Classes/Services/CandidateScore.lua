--- CandidateScore.lua Scores and ranks the candidates of a session.
-- Pure logic: nothing in here touches the WoW API, saved variables or other modules.
-- It only ever suggests a candidate, awarding is always up to the Master Looter.

--- @type RCLootCouncil
local addon = select(2, ...)

---@class Services.CandidateScore
local CandidateScore = addon.Init "Services.CandidateScore"

local pairs, ipairs, type, tostring = pairs, ipairs, type, tostring
local max, min, floor = math.max, math.min, math.floor

local private = {}

---@alias ScoreMetric "itemGain"|"attendance"|"recentLoot"|"parse"|"consumables"|"tenure"

--- Marks a metric that makes no sense for a candidate (i.e. parses for tanks).
--- It's left out of the score entirely, as opposed to missing data (nil).
CandidateScore.NOT_APPLICABLE = "NOT_APPLICABLE"

--- Relative importance of each metric.
---@type table<ScoreMetric, number>
CandidateScore.DEFAULT_WEIGHTS = {
	itemGain = 30,
	attendance = 20,
	recentLoot = 20,
	parse = 15,
	consumables = 10,
	tenure = 5,
}

--- Value used for missing data. Neither rewards nor punishes the candidate.
local NEUTRAL = 0.5
--- A non-BiS upgrade can never be worth more than this.
local MAX_NON_BIS_GAIN = 0.7
--- Item level difference that awards `MAX_NON_BIS_GAIN`.
local MAX_ILVL_DIFF = 12

---@class ScorePart
---@field value number Metric value, 0-1.
---@field points number Points added to the total.
---@field maxPoints number The most points this metric could've added.
---@field missing boolean? True if there's no data and the neutral value was used.

---@class ScoreResult
---@field total number? 0-100. Nil if there's no data to base a score on.
---@field confidence number 0-1. The share of the weights that's backed by data.
---@field parts table<ScoreMetric, ScorePart>

---@class ScoreCandidate
---@field name string
---@field response integer? Response index, 1 is the best. Nil for candidates that doesn't want the item.
---@field isTrial boolean?
---@field metrics table<ScoreMetric, number|string>

---@class RankedCandidate : ScoreCandidate
---@field score ScoreResult

--- Calculates the score for a set of metrics.
---@param metrics table<ScoreMetric, number|string> Values from 0-1, `NOT_APPLICABLE` or nil if unknown.
---@param weights table<ScoreMetric, number>? Defaults to `DEFAULT_WEIGHTS`.
---@return ScoreResult
function CandidateScore:Score(metrics, weights)
	local totalWeight, knownWeight = 0, 0
	local applicable = {}
	for metric, rawWeight in pairs(weights or self.DEFAULT_WEIGHTS) do
		local weight = private:ToNumber(rawWeight)
		if weight and weight > 0 and metrics[metric] ~= self.NOT_APPLICABLE then
			applicable[metric] = weight
			totalWeight = totalWeight + weight
		end
	end

	local parts, total = {}, 0
	for metric, weight in pairs(applicable) do
		local value = private:ToNumber(metrics[metric])
		local missing = value == nil
		if not missing then knownWeight = knownWeight + weight end
		value = missing and NEUTRAL or private:Clamp(value)
		local maxPoints = weight / totalWeight * 100
		parts[metric] = {
			value = value,
			points = value * maxPoints,
			maxPoints = maxPoints,
			missing = missing or nil,
		}
		total = total + parts[metric].points
	end

	return {
		total = knownWeight > 0 and total or nil,
		confidence = totalWeight > 0 and knownWeight / totalWeight or 0,
		parts = parts,
	}
end

--- Ranks candidates from best to worst.
--- Raiders always come before trials, then the best response, and lastly the highest score.
---@param candidates ScoreCandidate[]
---@param weights table<ScoreMetric, number>?
---@return RankedCandidate[] #New list without the candidates that doesn't want the item.
function CandidateScore:Rank(candidates, weights)
	local ranked = {}
	for _, candidate in ipairs(candidates) do
		if candidate.response then
			local entry = {}
			for k, v in pairs(candidate) do entry[k] = v end
			entry.score = self:Score(candidate.metrics or {}, weights)
			ranked[#ranked + 1] = entry
		end
	end
	table.sort(ranked, function(a, b)
		local order = private:Compare(a, b)
		if order ~= 0 then return order < 0 end
		return tostring(a.name) < tostring(b.name)
	end)
	return ranked
end

--- Finds the most suitable candidate(s).
---@param candidates ScoreCandidate[]
---@param weights table<ScoreMetric, number>?
---@return RankedCandidate[] #More than one if they're tied, empty if there's nothing to base a recommendation on.
function CandidateScore:Recommend(candidates, weights)
	local ranked = self:Rank(candidates, weights)
	local best = ranked[1]
	if not best or not best.score.total then return {} end
	local recommended = {}
	for _, candidate in ipairs(ranked) do
		if private:Compare(best, candidate) ~= 0 then break end
		recommended[#recommended + 1] = candidate
	end
	return recommended
end

---------------------------------------------
-- Metrics
---------------------------------------------

--- How much a candidate gains from the item.
---@param data {isBis: boolean?, ilvlDiff: number?, alreadyOwned: boolean?}
---@return number?
function CandidateScore:ItemGain(data)
	if data.alreadyOwned then return 0 end
	if data.isBis then return 1 end
	local diff = private:ToNumber(data.ilvlDiff)
	return diff and private:Clamp(diff / MAX_ILVL_DIFF) * MAX_NON_BIS_GAIN
end

--- Tanks aren't judged on their parses.
---@param percentile number? 0-100
---@param role string?
---@return number|string?
function CandidateScore:Parse(percentile, role)
	if role == "TANK" then return self.NOT_APPLICABLE end
	return self:Percentage(percentile)
end

--- Used for attendance and consumables.
---@param percentage number? 0-100
---@return number?
function CandidateScore:Percentage(percentage)
	local value = private:ToNumber(percentage)
	return value and private:Clamp(value / 100)
end

--- Time in the guild relative to the longest standing member.
---@param firstSeen number? Timestamp of the candidate's first raid.
---@param oldest number Timestamp of the guild's first raid.
---@param now number
---@return number?
function CandidateScore:Tenure(firstSeen, oldest, now)
	firstSeen = private:ToNumber(firstSeen)
	if not firstSeen then return end
	if now <= oldest then return 1 end
	return private:Clamp((now - firstSeen) / (now - oldest))
end

--- Fewer items recently received is better.
---@param numItems number?
---@return number?
function CandidateScore:RecentLoot(numItems)
	numItems = private:ToNumber(numItems)
	return numItems and 1 / (1 + max(numItems, 0))
end

---------------------------------------------
-- Internal functions
---------------------------------------------

--- @return number? #Nil for anything that isn't an actual number, including NaN.
function private:ToNumber(value)
	if type(value) == "number" and value == value then return value end
end

function private:Clamp(value)
	return max(0, min(1, value))
end

--- @param a RankedCandidate
--- @param b RankedCandidate
--- @return number #Negative if `a` is the better candidate, 0 if they're equal.
function private:Compare(a, b)
	if a.isTrial and not b.isTrial then return 1 end
	if b.isTrial and not a.isTrial then return -1 end
	if a.response ~= b.response then return a.response - b.response end
	-- Rounding keeps floating point noise from deciding who gets the item
	local scoreA = a.score.total and floor(a.score.total * 100 + 0.5) or -1
	local scoreB = b.score.total and floor(b.score.total * 100 + 0.5) or -1
	return scoreB - scoreA
end
