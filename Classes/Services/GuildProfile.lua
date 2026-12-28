--- GuildProfile.lua Sets up the addon the way the guild uses it.
-- Raiders only choose between "Interested" and "Pass". Who should get the item is decided from the candidates'
-- data (see CandidateScore.lua), not from their response.
--
-- This changes the profile rather than the defaults: the MLDB only contains differences from the defaults,
-- so with changed defaults raiders using the official addon would see "Need" instead of "Interested".

--- @type RCLootCouncil
local addon = select(2, ...)

---@class Services.GuildProfile : Module
local GuildProfile = addon.Init "Services.GuildProfile"

--- Increase to apply the setup again to profiles that already have it.
local PROFILE_VERSION = 1

-- Intentionally not localized
local INTERESTED = "Interested"

function GuildProfile:OnInitialize()
	addon.db.RegisterCallback(self, "OnProfileChanged", "Apply")
	addon.db.RegisterCallback(self, "OnProfileCopied", "Apply")
	addon.db.RegisterCallback(self, "OnProfileReset", "Apply")
	self:Apply()
end

--- Sets up the current profile.
--- Only happens once per profile, so any later changes in the options are kept.
function GuildProfile:Apply()
	local profile = addon.db.profile
	if (profile.guildProfileVersion or 0) >= PROFILE_VERSION then return end

	local buttons, responses = profile.buttons.default, profile.responses.default
	buttons.numButtons = 1
	buttons[1].text = INTERESTED
	buttons[1].whisperKey = "interested, need, 1"
	buttons[1].requireNotes = false
	responses[1].text = INTERESTED
	responses[1].color = { 0, 1, 0, 1, }

	-- Whispers are matched against every button, including those that aren't shown
	for i = 2, #buttons do buttons[i].whisperKey = "" end

	wipe(profile.enabledButtons)

	local votingFrame = profile.modules.RCVotingFrame
	votingFrame.filters.PASS = false
	votingFrame.filters.AUTOPASS = false
	votingFrame.moreInfo = true
	profile.moreInfoClampToScreen = true -- The voting frame is wide

	profile.guildProfileVersion = PROFILE_VERSION
end
