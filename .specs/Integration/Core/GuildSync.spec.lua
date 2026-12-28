require "busted.runner" ()

--- @type RCLootCouncil
local addon = loadfile(".specs/AddonLoader.lua")(false, "RCLootCouncil", nil, 18).LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#GuildSync", function()
	--- @type Services.GuildSync
	local GuildSync = addon.Require "Services.GuildSync"
	local GuildData = addon.Require "Data.GuildData"
	local printed, originalPrint

	local function Text(generated)
		return ("NOFAME;1;%d;1\nSome Mage;MAGE;Fire;DAMAGER;%d;100;50;100\nEND"):format(generated, generated)
	end

	before_each(function()
		addon.db.global.guildData = nil
		printed, originalPrint = {}, addon.Print
		addon.Print = function(_, ...) tinsert(printed, table.concat({ ..., }, " ")) end
	end)

	after_each(function()
		addon.Print = originalPrint
	end)

	it("opens with '/rc guild'", function()
		local command = addon.customChatCmd.guild
		command.module[command.func](command.module)
		assert.is_true(GuildSync.frame:IsShown())
	end)

	it("describes the age of the data", function()
		local now = GetServerTime()
		assert.is_truthy(GuildSync:GetStatus():find("No guild data", nil, true))
		GuildData:Import(Text(now - 2 * 3600))
		assert.is_truthy(GuildSync:GetStatus():find("2 hours ago", nil, true))
		assert.is_falsy(GuildSync:GetStatus():find("old", nil, true))
		addon.db.global.guildData.generated = now - 10 * 24 * 3600
		assert.is_truthy(GuildSync:GetStatus():find("10 days ago", nil, true))
		assert.is_truthy(GuildSync:GetStatus():find("old", nil, true))
	end)

	it("reports the result of importing", function()
		assert.is_false(GuildSync:Import("nonsense"))
		assert.is_truthy(printed[1]:find("isn't guild data", nil, true))
		assert.is_true(GuildSync:Import(Text(GetServerTime())))
		assert.is_truthy(printed[2]:find("1 player", nil, true))
		assert.is_table(GuildData:Get("Some Mage"))
	end)

	it("shares automatically when the master looter starts a session", function()
		local share = stub(GuildData, "ShareIfNeeded")
		addon.isMasterLooter = false
		addon:SendMessage("RCSessionChangedPost", 1)
		assert.stub(share).was_not_called()
		addon.isMasterLooter = true
		addon:SendMessage("RCSessionChangedPost", 1)
		assert.stub(share).was_called(1)
		share:revert()
		addon.isMasterLooter = false
	end)
end)

describe("#GuildOptions", function()
	local options = addon:OptionsTable().args.mlSettings.args.guildScoreTab.args

	before_each(function()
		addon.db:ResetProfile()
	end)

	it("has a weight for every metric", function()
		for metric, weight in pairs(addon.Require "Services.CandidateScore".DEFAULT_WEIGHTS) do
			assert.is_table(options.weights.args[metric], metric)
			assert.are.equal(weight, options.weights.args[metric].get())
			options.weights.args[metric].set(nil, 42)
			assert.are.equal(42, addon.db.profile.guildScore.weights[metric])
		end
	end)

	it("can go back to the defaults", function()
		options.weights.args.parse.set(nil, 99)
		options.raiderRank.set(nil, "Member")
		options.reset.func()
		assert.are.equal(15, addon.db.profile.guildScore.weights.parse)
		assert.are.equal("Raider", addon.db.profile.guildScore.raiderRank)
	end)
end)

describe("#Skin #nofame", function()
	it("is complete, and its media is registered", function()
		local lsm = LibStub "LibSharedMedia-3.0"
		local skin = addon.defaults.profile.skins.nofame
		for _, part in ipairs { skin, skin.scrollTable, } do
			assert.is_true(lsm:IsValid("background", part.background))
			assert.is_true(lsm:IsValid("border", part.border))
			assert.are.equal(4, #part.bgColor)
			assert.are.equal(4, #part.borderColor)
		end
	end)

	it("can be switched to and from", function()
		for _, skin in ipairs { "nofame", "forever", "nofame", } do
			addon:ActivateSkin(skin)
			assert.is_false(addon:IsSkinDirty())
			assert.is_table(addon:CreateButton("Test", UIParent))
		end
	end)
end)
