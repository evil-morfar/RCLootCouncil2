--- GuildData.lua Raid data about the guild's members, imported from Warcraft Logs.
-- The data is created by tools/wcl_sync, as addons can't access the internet.
-- Only the council should ever receive it.

--- @type RCLootCouncil
local addon = select(2, ...)
local Comms = addon.Require "Services.Comms"
local CommsRestrictions = addon.Require "Services.CommsRestrictions"
local Council = addon.Require "Data.Council"
local Player = addon.Require "Data.Player"
local TempTable = addon.Require "Utils.TempTable"
local Log = addon.Require "Utils.Log":New "Data.GuildData"

---@class Data.GuildData : Module
local GuildData = addon.Init "Data.GuildData"

local COMMAND = "guild_data"
local IDENTIFIER, FORMAT_VERSION = "NOFAME", "1"
local NUM_FIELDS = 8

local private = {
	--- What each council member has been sent: guid -> timestamp of the data.
	---@type table<string, integer>
	shared = {},
}

---@class GuildDataPlayer
---@field class ClassFile
---@field spec string? As named by Warcraft Logs.
---@field role "TANK"|"HEALER"|"DAMAGER"?
---@field firstSeen integer Time of the first raid with the guild.
---@field attendance number? 0-100
---@field parse number? 0-100
---@field consumables number? 0-100

function GuildData:OnInitialize()
	Comms:Subscribe(addon.PREFIXES.MAIN, COMMAND, function(data, sender) self:OnReceived(data[1], sender) end)
end

--- Replaces the current data.
---@param text string Text created by tools/wcl_sync.
---@return integer? count Number of imported players, or nil if nothing was changed.
---@return string? reason Why the text couldn't be imported.
function GuildData:Import(text)
	-- Some Windows clipboard tools include a UTF-8 byte order mark.
	text = type(text) == "string" and text:gsub("^%s*\239\187\191", "") or ""
	local data, reason = private:Parse(text)
	if not data then return nil, reason end
	local current = self:GetGenerated()
	if current and current > data.generated then
		return nil, "You already have newer data."
	end
	data.text = text
	addon.db.global.guildData = data
	return data.count
end

---@param name string? With or without realm.
---@return GuildDataPlayer?
function GuildData:Get(name)
	local data = addon.db.global.guildData
	return data and name and data.players[(strsplit("-", name, 2))] or nil
end

--- @return integer? #When the data was created.
function GuildData:GetGenerated()
	return addon.db.global.guildData and addon.db.global.guildData.generated
end

--- @return integer? #Time of the guild's first raid.
function GuildData:GetOldest()
	return addon.db.global.guildData and addon.db.global.guildData.oldest
end

--- @return integer
function GuildData:GetNumPlayers()
	return addon.db.global.guildData and addon.db.global.guildData.count or 0
end

--- Sends the data to the council members in the group.
---@param onlyMissing boolean? Skip those who've already been sent the current data.
---@return integer #Number of players it was sent to.
function GuildData:Share(onlyMissing)
	local generated = self:GetGenerated()
	if not generated or CommsRestrictions:IsRestricted() then return 0 end
	local count = 0
	local council = Council:GetCouncilInGroup()
	for _, player in ipairs(council) do
		if player.guid ~= addon.player.guid and not (onlyMissing and private.shared[player.guid] == generated) then
			Comms:Send { target = player, command = COMMAND, data = addon.db.global.guildData.text, prio = "BULK", }
			private.shared[player.guid] = generated
			count = count + 1
		end
	end
	TempTable:Release(council)
	Log:D("Shared with", count)
	return count
end

function GuildData:ShareIfNeeded() return self:Share(true) end

function GuildData:ResetShared() wipe(private.shared) end

---@param text string
---@param sender string
function GuildData:OnReceived(text, sender)
	local player = Player:Get(sender)
	if not player.guid or player.guid == addon.player.guid then return end
	if not IsGuildMember(player.guid) then
		return Log:W("Ignored data from outside of the guild:", sender)
	end
	local count, reason = self:Import(text)
	Log:D("Received from", sender, count or reason)
	if count then
		private.shared[player.guid] = self:GetGenerated()
		addon:SendMessage("RCGuildDataChanged")
	end
end

---------------------------------------------
-- Internal functions
---------------------------------------------

---@return {generated: integer, oldest: integer, count: integer, players: table<string, GuildDataPlayer>}? data
---@return string? reason
function private:Parse(text)
	local lines = {}
	for line in text:gmatch("[^~\r\n]+") do
		line = line:match("^%s*(.-)%s*$")
		if line ~= "" then tinsert(lines, line) end
	end

	local identifier, version, generated, count, extra = strsplit(";", lines[1] or "")
	generated, count = tonumber(generated), tonumber(count)
	if identifier ~= IDENTIFIER or extra or not generated or generated <= 0 or generated % 1 ~= 0
		or not count or count < 1 then
		return nil, "This isn't guild data. Run tools/wcl_sync and paste its result."
	elseif version ~= FORMAT_VERSION then
		return nil, "The data was made for another version of the addon."
	elseif lines[#lines] ~= "END" or #lines - 2 ~= count then
		return nil, "The text is incomplete, copy it again."
	end

	local players, oldest = {}, generated
	for i = 2, #lines - 1 do
		local fields = { strsplit(";", lines[i]), }
		local firstSeen = tonumber(fields[5])
		if #fields ~= NUM_FIELDS or fields[1] == "" or players[fields[1]] or fields[2] == ""
			or not firstSeen or firstSeen <= 0 or firstSeen > generated or firstSeen % 1 ~= 0 then
			return nil, "Couldn't read line " .. i .. "."
		end
		-- An empty field means unknown. A broken percentage must not silently become unknown.
		for index = 6, 8 do
			local value = tonumber(fields[index])
			if fields[index] ~= "" and not (value and value >= 0 and value <= 100) then
				return nil, "Invalid percentage on line " .. i .. "."
			end
		end
		players[fields[1]] = {
			class = fields[2],
			spec = fields[3] ~= "" and fields[3] or nil,
			role = fields[4] ~= "" and fields[4] or nil,
			firstSeen = firstSeen,
			attendance = tonumber(fields[6]),
			parse = tonumber(fields[7]),
			consumables = tonumber(fields[8]),
		}
		oldest = math.min(oldest, firstSeen)
	end
	return { generated = generated, oldest = oldest, count = count, players = players, }
end
