require "busted.runner" ()

--- @type RCLootCouncil
local addon = loadfile(".specs/AddonLoader.lua")(false, "RCLootCouncil", nil, 18).LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#GuildData", function()
	--- @type Data.GuildData
	local GuildData = addon.Require "Data.GuildData"
	local Comms = addon.Require "Services.Comms"
	local Council = addon.Require "Data.Council"
	local Player = addon.Require "Data.Player"

	local NOW = 1798000000
	local ROWS = {
		"Señor Anderson;SHAMAN;Enhancement;DAMAGER;1797451200;90;75;33",
		"Some Mage;MAGE;;;1797900000;;;",
	}
	local function Text(generated, rows)
		rows = rows or ROWS
		return ("NOFAME;1;%d;%d~%s~END"):format(generated or NOW, #rows, table.concat(rows, "~"))
	end

	before_each(function()
		addon.db.global.guildData = nil
	end)

	describe("Import", function()
		it("stores every player", function()
			assert.are.equal(2, GuildData:Import(Text()))
			assert.are.same({
				class = "SHAMAN", spec = "Enhancement", role = "DAMAGER",
				firstSeen = 1797451200, attendance = 90, parse = 75, consumables = 33,
			}, GuildData:Get("Señor Anderson"))
		end)

		it("leaves unknown values out", function()
			GuildData:Import(Text())
			assert.are.same({ class = "MAGE", firstSeen = 1797900000, }, GuildData:Get("Some Mage"))
		end)

		it("finds players by name with realm", function()
			GuildData:Import(Text())
			assert.is_table(GuildData:Get("Some Mage-PvP"))
			assert.is_nil(GuildData:Get("Unknown Player"))
			assert.is_nil(GuildData:Get(nil))
		end)

		it("knows the guild's first raid", function()
			GuildData:Import(Text())
			assert.are.equal(1797451200, GuildData:GetOldest())
		end)

		it("handles line breaks and surrounding whitespace", function()
			assert.are.equal(2, GuildData:Import("  " .. Text():gsub("~", "~\r\n") .. "\r\n "))
		end)

		it("accepts a pasted UTF-8 byte order mark and shares clean text", function()
			assert.are.equal(2, GuildData:Import("\239\187\191" .. Text()))
			assert.are.equal(Text(), addon.db.global.guildData.text)
		end)

		it("accepts newer data and rejects older", function()
			GuildData:Import(Text())
			local count, reason = GuildData:Import(Text(NOW - 1))
			assert.is_nil(count)
			assert.is_string(reason)
			assert.are.equal(NOW, GuildData:GetGenerated())
			assert.are.equal(2, GuildData:Import(Text(NOW + 1)))
		end)

		for description, text in pairs {
			["nothing"] = "",
			["something else"] = "player,date,time\nfoo,bar,baz",
			["another version"] = Text():gsub("NOFAME;1", "NOFAME;2"),
			["text that was cut"] = Text():sub(1, -10),
			["missing lines"] = Text():gsub("Some Mage[^~]+~", ""),
			["broken lines"] = Text(NOW, { "Some Mage;MAGE", }),
			["non-text data"] = {},
			["empty roster"] = Text(NOW, {}),
			["duplicate names"] = Text(NOW, { ROWS[1], ROWS[1], }),
			["unknown header fields"] = Text():gsub(";2~", ";2;extra~"),
			["invalid percentage"] = Text():gsub(";90;", ";n/a;"),
			["percentage above 100"] = Text():gsub(";75;", ";101;"),
			["first raid after export"] = Text():gsub("1797451200", tostring(NOW + 1)),
		} do
			it("rejects " .. description .. " and keeps the current data", function()
				GuildData:Import(Text(NOW - 100))
				local count, reason = GuildData:Import(text)
				assert.is_nil(count)
				assert.is_string(reason)
				assert.are.equal(NOW - 100, GuildData:GetGenerated())
			end)
		end

		it("has nothing before importing", function()
			assert.is_nil(GuildData:GetGenerated())
			assert.is_nil(GuildData:GetOldest())
			assert.is_nil(GuildData:Get("Some Mage"))
		end)
	end)

	describe("sharing", function()
		local send, originalCouncil, isGuildMember
		local friend = { name = "Friend Officer", guid = "Player-1-00000002", }

		before_each(function()
			send = stub(Comms, "Send")
			originalCouncil = Council.GetCouncilInGroup
			isGuildMember = _G.IsGuildMember
			Council.GetCouncilInGroup = function()
				return addon.Require "Utils.TempTable":Acquire(addon.player, friend)
			end
			GuildData:ResetShared()
		end)

		after_each(function()
			send:revert()
			Council.GetCouncilInGroup = originalCouncil
			_G.IsGuildMember = isGuildMember
		end)

		it("only sends to the other council members, never to the group", function()
			GuildData:Import(Text())
			assert.are.equal(1, GuildData:Share())
			assert.stub(send).was_called(1)
			local args = send.calls[1].vals[2]
			assert.are.equal(friend.guid, args.target.guid)
			assert.are.equal(Text(), args.data)
		end)

		it("sends nothing without data", function()
			assert.are.equal(0, GuildData:Share())
			assert.stub(send).was_not_called()
		end)

		it("sends nothing, and doesn't count it as sent, while comms are restricted", function()
			local restrictions = addon.Require "Services.CommsRestrictions"
			GuildData:Import(Text())
			restrictions.restrictionsEnabled = true
			assert.are.equal(0, GuildData:ShareIfNeeded())
			restrictions.restrictionsEnabled = false
			assert.are.equal(1, GuildData:ShareIfNeeded())
		end)

		it("automatic sharing doesn't send the same data twice", function()
			GuildData:Import(Text())
			GuildData:ShareIfNeeded()
			GuildData:ShareIfNeeded()
			assert.stub(send).was_called(1)
			GuildData:Import(Text(NOW + 5))
			GuildData:ShareIfNeeded()
			assert.stub(send).was_called(2)
		end)

		it("accepts data from guild members only", function()
			local get = stub(Player, "Get").returns(friend)
			_G.IsGuildMember = function() return false end
			GuildData:OnReceived(Text(), "Friend Officer")
			assert.is_nil(GuildData:GetGenerated())
			_G.IsGuildMember = function(guid) return guid == friend.guid end
			GuildData:OnReceived(Text(), "Friend Officer")
			get:revert()
			assert.are.equal(NOW, GuildData:GetGenerated())
		end)
	end)
end)
