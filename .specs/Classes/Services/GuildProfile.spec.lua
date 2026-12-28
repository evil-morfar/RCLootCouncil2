require "busted.runner" ()

_G.PASS = "Pasar" -- Pretend to be a client that isn't English

--- @type RCLootCouncil
local addon = loadfile(".specs/AddonLoader.lua")(false, "RCLootCouncil", nil, 18).LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#GuildProfile", function()
	--- @type Services.GuildProfile
	local GuildProfile
	--- @type Data.MLDB
	local MLDB
	local profile

	setup(function()
		GuildProfile = addon.Require "Services.GuildProfile"
		MLDB = addon.Require "Data.MLDB"
	end)

	before_each(function()
		addon.db:ResetProfile()
		profile = addon.db.profile
		addon.mldb = {}
	end)

	after_each(function()
		MLDB:Clear()
	end)

	describe("profile", function()
		it("only has the 'Interested' button", function()
			assert.are.equal(1, profile.buttons.default.numButtons)
			assert.are.equal("Interested", profile.buttons.default[1].text)
			assert.are.equal("Interested", profile.responses.default[1].text)
		end)

		it("has no buttons for specific item types", function()
			profile.guildProfileVersion = nil
			profile.enabledButtons.WEAPON = true
			profile.enabledButtons.SETS = true
			GuildProfile:Apply()
			assert.is_falsy(profile.enabledButtons.WEAPON)
			assert.is_falsy(profile.enabledButtons.SETS)
		end)

		it("replaces buttons the player had before installing", function()
			profile.guildProfileVersion = nil
			profile.buttons.default.numButtons = 5
			profile.buttons.default[1].text = "BiS"
			GuildProfile:Apply()
			assert.are.equal(1, profile.buttons.default.numButtons)
			assert.are.equal("Interested", profile.buttons.default[1].text)
		end)

		it("hides those who passed, and shows the details of the others", function()
			local options = profile.modules.RCVotingFrame
			assert.is_false(options.filters.PASS)
			assert.is_false(options.filters.AUTOPASS)
			assert.is_truthy(options.filters.STATUS)
			assert.is_truthy(options.filters[1])
			assert.is_true(options.moreInfo)
		end)

		it("respects changes made afterwards", function()
			profile.buttons.default.numButtons = 2
			GuildProfile:Apply()
			assert.are.equal(2, profile.buttons.default.numButtons)
		end)

		it("is applied to new profiles", function()
			addon.db:SetProfile("Another profile")
			assert.are.equal(1, addon.db.profile.buttons.default.numButtons)
			assert.are.equal("Interested", addon.db.profile.buttons.default[1].text)
			addon.db:SetProfile("Default")
		end)

		it("doesn't touch the defaults", function()
			-- The MLDB only contains differences from these, and raiders with the official addon rely on them
			assert.are.equal(_G.NEED, addon.defaults.profile.buttons.default[1].text)
			assert.are.equal(3, addon.defaults.profile.buttons.default.numButtons)
		end)

		it("doesn't understand whispers for the removed buttons", function()
			for i = 2, #profile.buttons.default do
				assert.is_nil(profile.buttons.default[i].whisperKey:match("%w"))
			end
			assert.is_truthy(profile.buttons.default[1].whisperKey:find("interested", nil, true))
		end)
	end)

	it("sends the button to raiders with the official addon", function()
		local mldb = MLDB:Update()
		assert.are.equal(1, mldb.buttons.default.numButtons)
		assert.are.equal("Interested", mldb.buttons.default[1].text)
		assert.are.equal("Interested", mldb.responses.default[1].text)
	end)

	it("shows 'Interested' and 'Pass' in the loot frame", function()
		addon:OnMLDBReceived(MLDB:GetForTransmit(MLDB:Update()))
		--- @type RCLootFrame
		local LootFrame = addon:GetModule "RCLootFrame"
		LootFrame:Enable()
		local createButton = spy.on(addon, "CreateButton")
		LootFrame:Start { {
			link = "|cffa335ee|Hitem:165514::::::::::::::::::|h[Test]|h|r",
			ilvl = 60,
			texture = 1,
			equipLoc = "INVTYPE_HAND",
			typeCode = "default",
			session = 1,
			classes = 0xffffffff,
		}, }
		local shown = {}
		for i, call in ipairs(createButton.calls) do shown[i] = call.vals[2] end
		createButton:revert()
		assert.are.same({ "Interested", "Pass", }, shown)
	end)
end)
