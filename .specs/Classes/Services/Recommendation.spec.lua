require "busted.runner" ()

--- @type RCLootCouncil
local addon = loadfile(".specs/AddonLoader.lua")(false, "RCLootCouncil", nil, 18).LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#Recommendation", function()
	--- @type Services.Recommendation
	local Recommendation = addon.Require "Services.Recommendation"
	local GuildData = addon.Require "Data.GuildData"
	local CandidateScore = addon.Require "Services.CandidateScore"

	local DAY = 24 * 60 * 60
	local now
	local originals = {}

	--- In the warlock list, and nobody else's
	local WARLOCK_BIS
	for item in pairs(addon.BisData.WARLOCK.Affliction) do
		local shared
		for class, specs in pairs(addon.BisData) do
			for _, items in pairs(specs) do shared = shared or class ~= "WARLOCK" and items[item] end
		end
		if not shared then
			WARLOCK_BIS = item
			break
		end
	end

	local function Session(candidates, itemName)
		for name, candidate in pairs(candidates) do
			candidate.rank = candidate.rank or "Raider"
			candidate.class = candidate.class or "WARLOCK"
			if candidate.response == nil then candidate.response = 1 end
			candidate.diff = candidate.diff or 0
			candidate.name = name
		end
		return {
			link = ("|cffa335ee|Hitem:252561::::::::60:::::|h[%s]|h|r"):format(itemName or "Some Item"),
			candidates = candidates,
		}
	end

	local function Import(rows)
		GuildData:Import(("NOFAME;1;%d;%d\n%s\nEND"):format(now, #rows, table.concat(rows, "\n")))
	end

	setup(function()
		originals.GetGuildRanks, originals.isCouncil = addon.GetGuildRanks, addon.isCouncil
		addon.GetGuildRanks = function()
			return { ["Guild Master"] = 1, Officer = 2, Raider = 3, Trial = 4, Social = 5, }
		end
	end)

	teardown(function()
		addon.GetGuildRanks, addon.isCouncil = originals.GetGuildRanks, originals.isCouncil
	end)

	before_each(function()
		now = GetServerTime()
		addon.isCouncil = true
		addon.isMasterLooter = false
		addon.db.global.guildData = nil
		wipe(addon:GetHistoryDB())
		addon.db:ResetProfile()
		Recommendation:ClearCache()
	end)

	describe("access", function()
		it("is only for the council and the master looter", function()
			addon.isCouncil = false
			assert.is_nil(Recommendation:Get(Session { A = {}, }))
			addon.isMasterLooter = true
			assert.is_table(Recommendation:Get(Session { A = {}, }))
		end)
	end)

	describe("ranks", function()
		it("puts raiders and officers above everyone else", function()
			local result = Recommendation:Get(Session {
				Officer = { rank = "Officer", }, Raider = {}, Trial = { rank = "Trial", diff = 50, },
				Social = { rank = "Social", diff = 50, }, Pug = { rank = "Unguilded", diff = 50, },
			})
			assert.is_true(result.positions.Officer <= 2)
			assert.is_true(result.positions.Raider <= 2)
			for _, name in ipairs { "Trial", "Social", "Pug", } do assert.is_true(result.positions[name] > 2) end
		end)

		it("still knows trials when the raider rank doesn't exist", function()
			addon.db.profile.guildScore.raiderRank = "Renamed"
			local result = Recommendation:Get(Session { Trial = { rank = "Trial", diff = 50, }, Raider = {}, })
			assert.are.equal(1, result.positions.Raider)
		end)
	end)

	describe("responses", function()
		it("only ranks those who want the item", function()
			local result = Recommendation:Get(Session {
				Interested = {}, Pass = { response = "PASS", }, Auto = { response = "AUTOPASS", },
				Waiting = { response = "WAIT", },
			})
			assert.are.same({ Interested = 1, }, result.positions)
			assert.are.same({ Interested = true, }, result.recommended)
		end)

		it("keeps the winner in the list after awarding", function()
			local result = Recommendation:Get(Session { Winner = { response = "AWARDED", real_response = 1, }, })
			assert.are.equal(1, result.positions.Winner)
		end)

		it("has information about those who passed", function()
			Import { "Pass;WARLOCK;Affliction;DAMAGER;" .. now .. ";80;70;60", }
			local result = Recommendation:Get(Session { Pass = { response = "PASS", }, })
			assert.are.equal(80, result.info.Pass.attendance)
		end)
	end)

	describe("item", function()
		it("prefers the player it's best in slot for", function()
			local result = Recommendation:Get(Session({
				Warlock = {}, Mage = { class = "MAGE", diff = 100, },
			}, WARLOCK_BIS))
			assert.is_true(result.info.Warlock.isBis)
			assert.is_falsy(result.info.Mage.isBis)
			assert.are.same({ Warlock = true, }, result.recommended)
		end)

		it("uses the spec from Warcraft Logs", function()
			assert.is_true(Recommendation:IsBis("DRUID", "Guardian", "Halberd of Regret"))
			assert.is_false(Recommendation:IsBis("DRUID", "Balance", "Halberd of Regret"))
			assert.is_true(Recommendation:IsBis("DRUID", "Feral", "Sorlandris, Branch of a Thousand Shapes"))
		end)

		it("checks every spec of the class when it's unknown", function()
			assert.is_true(Recommendation:IsBis("DRUID", nil, "Halberd of Regret"))
			assert.is_false(Recommendation:IsBis("MAGE", nil, "Halberd of Regret"))
			assert.is_false(Recommendation:IsBis("UNKNOWN", nil, "Halberd of Regret"))
		end)

		it("knows every spec name used by Warcraft Logs", function()
			for class, specs in pairs {
				DRUID = { "Balance", "Feral", "Guardian", "Restoration", },
				HUNTER = { "BeastMastery", "Beast Mastery", "Marksmanship", "Survival", },
				MAGE = { "Arcane", "Fire", "Frost", },
				PALADIN = { "Holy", "Protection", "Retribution", },
				PRIEST = { "Discipline", "Holy", "Shadow", },
				ROGUE = { "Assassination", "Combat", "Subtlety", },
				SHAMAN = { "Elemental", "Enhancement", "Restoration", },
				WARLOCK = { "Affliction", "Demonology", "Destruction", },
				WARRIOR = { "Arms", "Fury", "Protection", },
			} do
				for _, spec in ipairs(specs) do
					assert.is_true(#Recommendation:GetBisLists(class, spec) > 0, class .. " " .. spec)
				end
			end
		end)

		it("gains nothing from an item that's already equipped", function()
			local result = Recommendation:Get(Session({
				Owner = { gear1 = "item:252561", }, Other = { diff = 1, },
			}, WARLOCK_BIS))
			assert.is_true(result.info.Owner.alreadyOwned)
			assert.are.equal(1, result.positions.Other)
		end)
	end)

	describe("loot history", function()
		local function Won(daysAgo, isAwardReason)
			return { id = (now - daysAgo * DAY) .. "-1", isAwardReason = isAwardReason, }
		end

		it("counts recent items, but not disenchants and the like", function()
			addon:GetHistoryDB().Lucky = { Won(100), Won(13), Won(2), Won(1, true), }
			local result = Recommendation:Get(Session { Lucky = {}, Unlucky = {}, })
			assert.are.equal(2, result.info.Lucky.recentItems)
			assert.are.equal(0, result.info.Unlucky.recentItems)
			assert.are.equal(1, result.positions.Unlucky)
		end)

		it("survives broken entries", function()
			addon:GetHistoryDB().Lucky = { {}, { id = "x", }, Won(1), }
			assert.are.equal(1, Recommendation:Get(Session { Lucky = {}, }).info.Lucky.recentItems)
		end)
	end)

	describe("guild data", function()
		it("prefers the more dedicated player", function()
			Import {
				"Always;WARLOCK;Affliction;DAMAGER;" .. now - 20 * DAY .. ";100;90;100",
				"Sometimes;WARLOCK;Affliction;DAMAGER;" .. now - 2 * DAY .. ";20;30;0",
			}
			local result = Recommendation:Get(Session { Always = {}, Sometimes = {}, })
			assert.are.same({ Always = true, }, result.recommended)
			assert.are.equal(1, result.entries.Always.score.confidence)
		end)

		it("doesn't judge tanks on their parses", function()
			Import { "Tank;WARRIOR;Protection;TANK;" .. now .. ";100;1;100", }
			local result = Recommendation:Get(Session { Tank = { class = "WARRIOR", }, })
			assert.is_nil(result.entries.Tank.score.parts.parse)
		end)
	end)

	it("uses the weights of the profile", function()
		Import {
			"Parser;WARLOCK;Affliction;DAMAGER;" .. now .. ";0;100;0",
			"Attender;WARLOCK;Affliction;DAMAGER;" .. now .. ";100;0;0",
		}
		local session = Session { Parser = {}, Attender = {}, }
		for metric in pairs(CandidateScore.DEFAULT_WEIGHTS) do addon.db.profile.guildScore.weights[metric] = 0 end
		addon.db.profile.guildScore.weights.parse = 10
		assert.are.same({ Parser = true, }, Recommendation:Get(session).recommended)
		addon.db.profile.guildScore.weights.attendance = 20
		assert.are.same({ Attender = true, }, Recommendation:Get(session).recommended)
	end)

	it("recommends nobody when it's a session without candidates", function()
		assert.are.same({}, Recommendation:Get(Session {}).recommended)
		assert.is_nil(Recommendation:Get(nil))
	end)
end)
