--- @type RCLootCouncil
local addon = select(2, ...)

local name = "RCButton"
--- @class RCButton  : BackdropTemplate, Button, UI.embeds
local Object = {}

function Object:New(parent, name)
   local b = addon.UI.CreateFrame("Button", parent:GetName()..name, parent, "UIPanelButtonTemplate")
	b:SetText("")
	b:SetSize(100,25)
	b.SetAccent = self.SetAccent
	if addon.activeSkin and addon.activeSkin.flat then self:Flatten(b) end
	return b
end

--- Replaces the textures of the template with a flat background.
--- The template keeps updating its own textures, so they're made transparent instead of removed.
function Object:Flatten(b)
	for _, key in ipairs { "Left", "Middle", "Center", "Right", } do
		if b[key] then b[key]:SetAlpha(0) end
	end
	local border = b:CreateTexture(nil, "BACKGROUND", nil, -2)
	border:SetAllPoints()
	border:SetColorTexture(0.35, 0.35, 0.42, 1)
	b.flatBackground = b:CreateTexture(nil, "BACKGROUND", nil, -1)
	b.flatBackground:SetPoint("TOPLEFT", 1, -1)
	b.flatBackground:SetPoint("BOTTOMRIGHT", -1, 1)
	b.flatBackground:SetColorTexture(0.15, 0.15, 0.19, 1)
	b:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
	b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.12)
end

--- Tints the button, only works with flat skins.
function Object:SetAccent(r, g, b)
	if not self.flatBackground then return end
	self.flatBackground:SetColorTexture(0.12 + r * 0.25, 0.12 + g * 0.25, 0.15 + b * 0.25, 1)
end

addon.UI:RegisterElement(Object, name)
