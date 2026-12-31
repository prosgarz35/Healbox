---@diagnostic disable: unnecessary-if, assign-type-mismatch, param-type-mismatch
---@type string
local addonName = ...

---@class HealboxDB
---@field buttonCount number
---@field scale number
---@field spells table<number, string|nil>
---@field icons table<number, string|nil>
---@field positions table<string, any>
---@field showPredictBar boolean
---@field showRoleIcons boolean

local Healbox = {
	activeFrames = {},
	unitFrames = {},
	activeSpellsHash = {},
	canCure = { Curse = false, Disease = false, Magic = false, Poison = false },
	usableCache = {},
	manaCache = {},
	actualSpell = {},
	mainSpell = {},
	pendingButtonUpdate = false,
	pendingRosterUpdate = false,
	pendingScaleUpdate = false,
}

local MAX_BUTTONS = 15
local SPACER = " "

local _G = _G
local wipe, unpack, pairs, ipairs, type, next, pcall = wipe, unpack, pairs, ipairs, type, next, pcall
local math_max, math_min, math_floor = math.max, math.min, math.floor
local string_format = string.format

local CreateFrame, UIParent, GameTooltip = _G.CreateFrame, _G.UIParent, _G.GameTooltip
local IsUsableSpell, IsSpellInRange = _G.IsUsableSpell, _G.IsSpellInRange
local UnitIsVisible, UnitIsDeadOrGhost, UnitIsConnected, UnitExists, UnitName = _G.UnitIsVisible, _G.UnitIsDeadOrGhost, _G.UnitIsConnected, _G.UnitExists, _G.UnitName
local UnitHealth, UnitHealthMax, UnitPower, UnitPowerMax, UnitPowerType = _G.UnitHealth, _G.UnitHealthMax, _G.UnitPower, _G.UnitPowerMax, _G.UnitPowerType
local UnitBuff, UnitDebuff = _G.UnitBuff, _G.UnitDebuff
local PickupSpell, ClearCursor = _G.PickupSpell, _G.ClearCursor

-- Caching global functions for Lua 5.1 performance
local print = _G.print
local InterfaceOptions_AddCategory = _G.InterfaceOptions_AddCategory
local InterfaceOptionsFrame_OpenToCategory = _G.InterfaceOptionsFrame_OpenToCategory

---@type fun(): boolean
local InCombatLockdown = _G.InCombatLockdown

---@type fun(): boolean
local IsShiftKeyDown = _G.IsShiftKeyDown

---@type fun(id: number|string, bookType?: string): string|nil, string|nil, string|nil
local GetSpellInfo = _G.GetSpellInfo

---@type fun(spellName: string): string|nil
local GetSpellLink = _G.GetSpellLink

---@type fun(): string|nil, number|nil, number|nil
local GetCursorInfo = _G.GetCursorInfo

---@type fun(index: number): string|nil
local GetMacroInfo = _G.GetMacroInfo
local GetMacroSpell = _G.GetMacroSpell
local GetMacroIndexByName = _G.GetMacroIndexByName

local function ResolveMacroIndex(spell)
	-- 3.3.5a has no macro GUID; saved by name to survive reordering (re-drag if renamed)
	local idx = GetMacroIndexByName(spell:sub(7))
	return (idx and idx > 0) and idx or nil
end

---@type fun(index: number, bookType: string): boolean
local IsPassiveSpell = _G.IsPassiveSpell

-- Caching frequently used globals (Lua 5.1 CPU optimization)
local GetMacroBody = _G.GetMacroBody
local PickupMacro = _G.PickupMacro
local PowerBarColor = _G.PowerBarColor
local UnitGUID = _G.UnitGUID
local GetSpellCooldown = _G.GetSpellCooldown
local CooldownFrame_SetTimer = _G.CooldownFrame_SetTimer
local GetRaidTargetIndex = _G.GetRaidTargetIndex
local SetRaidTargetIconTexture = _G.SetRaidTargetIconTexture
local GetTime, GetNumRaidMembers = _G.GetTime, _G.GetNumRaidMembers
local UnitGroupRolesAssigned, GetPartyAssignment = _G.UnitGroupRolesAssigned, _G.GetPartyAssignment

local EventFrame = CreateFrame("Frame")

---@type HealboxDB
local DB = {
	buttonCount = 5, scale = 1.0,
	spells = {}, icons = {}, positions = {},
	showPredictBar = true,
	showRoleIcons = true,
}

---@type table<string, boolean|nil>
local unitPowerEvents = {
	UNIT_MANA = true, UNIT_RAGE = true, UNIT_FOCUS = true, UNIT_ENERGY = true, UNIT_RUNIC_POWER = true,
	UNIT_MAXMANA = true, UNIT_MAXRAGE = true, UNIT_MAXFOCUS = true, UNIT_MAXENERGY = true, UNIT_MAXRUNIC_POWER = true,
	UNIT_DISPLAYPOWER = true
}

---@type table<string, table<string, boolean>|nil>
local CuresByName = {}

-- 3.3.5a has no API returning dispel type per spell; standard WotLK only, localized via GetSpellInfo
---@type { [1]: number, [2]: table<string, boolean> }[]
local SPELL_LIST = {
	{ 2782, { Curse = true } },
	{ 2893, { Poison = true } },
	{ 8946, { Poison = true } },
	{ 552, { Disease = true } },
	{ 528, { Disease = true } },
	{ 527, { Magic = true } },
	{ 32375, { Magic = true } },
	{ 526, { Poison = true, Disease = true } }, -- Cure Toxins (3.1.0+)
	{ 51886, { Poison = true, Disease = true, Curse = true } },
	{ 1152, { Poison = true, Disease = true } },
	{ 4987, { Poison = true, Disease = true, Magic = true } },
	{ 475, { Curse = true } }
}

local PRIORITY_ORDER = { "Curse", "Disease", "Magic", "Poison" }
local DEBUFF_PRIORITY = { Curse = 1, Disease = 2, Magic = 3, Poison = 4 }
local foundDebuffs = {}

---@type table<string, {r: number, g: number, b: number}>
local DEBUFF_COLOR = {
	Magic   = { r = 0.00, g = 0.80, b = 1.00 },
	Curse   = { r = 0.90, g = 0.00, b = 1.00 },
	Disease = { r = 0.90, g = 0.50, b = 0.00 },
	Poison  = { r = 0.00, g = 1.00, b = 0.00 }
}

local BACKDROP_TPL = {
	bgFile = "Interface/Tooltips/UI-Tooltip-Background", edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
	tile = true, tileSize = 8, edgeSize = 8, insets = { left = 2, right = 2, top = 2, bottom = 2 }
}

local function CreateBar(parent, name, height, color, anchor)
	local bar = CreateFrame("StatusBar", parent:GetName()..name, parent)
	bar:SetSize(116, height)
	bar:SetPoint("TOPLEFT", anchor or parent, anchor and "BOTTOMLEFT" or "TOPLEFT", anchor and 0 or 2, anchor and 0 or -2)
	bar:SetStatusBarTexture("Interface/TargetingFrame/UI-StatusBar")
	bar:SetStatusBarColor(unpack(color))
	bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	return bar
end

local function CreateBuffFrame(parent, index)
	local buff = CreateFrame("Frame", parent:GetName().."_Buff"..index, parent)
	buff:SetSize(20, 20)
	buff:SetPoint("RIGHT", index == 1 and parent or parent["buff"..(index-1)], "LEFT", -2, 0)
	
	buff.icon = buff:CreateTexture(nil, "ARTWORK")
	buff.icon:SetAllPoints()
	
	buff.count = buff:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	buff.count:SetPoint("BOTTOMRIGHT", 2, -2)
	
	buff.cooldown = CreateFrame("Cooldown", buff:GetName().."CD", buff, "CooldownFrameTemplate")
	buff.cooldown:SetAllPoints()
	buff.cooldown:SetReverse(true)
	
	parent["buff"..index] = buff
	buff:Hide()
	return buff
end

local function CreateCurseBar(parent, sizeX, sizeY, edgeSize)
	local cb = CreateFrame("Frame", nil, parent)
	cb:SetFrameLevel(parent:GetFrameLevel() + 2)
	cb:SetSize(sizeX, sizeY)
	cb:SetPoint("CENTER")
	cb:SetBackdrop({ edgeFile = "Interface/Tooltips/UI-Tooltip-Border", edgeSize = edgeSize, insets = { left = 0, right = 0, top = 0, bottom = 0 } })
	cb:Hide()
	return cb
end

local function CreatePredictBar(parent)
	local bar = CreateFrame("StatusBar", parent:GetName().."_PredictBar", parent)
	bar:SetSize(116, 24) -- Height matches healthBar
	bar:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -2) -- Same anchor as healthBar
	bar:SetStatusBarTexture("Interface/TargetingFrame/UI-StatusBar")
	bar:SetStatusBarColor(0.2, 0.8, 0.2, 0.6) -- Semi-transparent bright green
	bar:Hide()
	return bar
end

local function CreateSpellButton(parent, index)
	local btn = CreateFrame("Button", parent:GetName().."_Spell"..index, parent, "SecureActionButtonTemplate")
	btn:SetSize(28, 28)
	btn.index = index
	btn:SetPoint("LEFT", parent, "RIGHT", 4 + (index - 1) * 32, 0)
	
	btn:SetAttribute("type1", "spell")
	btn:SetAttribute("useparent-unit", true)
	btn:RegisterForClicks("AnyUp")
	btn:RegisterForDrag("LeftButton")
	
	btn.icon = btn:CreateTexture(nil, "ARTWORK")
	btn.icon:SetAllPoints()
	btn.icon:SetTexture("Interface/Icons/INV_Misc_QuestionMark")
	btn.icon:SetVertexColor(0.5, 0.5, 0.5)
	btn:SetHighlightTexture("Interface/Buttons/ButtonHilight-Square", "ADD")
	btn:SetPushedTexture("Interface/Buttons/UI-Quickslot-Depress")

	btn.cooldown = CreateFrame("Cooldown", btn:GetName().."CD", btn, "CooldownFrameTemplate")
	btn.cooldown:SetAllPoints()

	btn.CurseBar = CreateCurseBar(btn, 36, 36, 28)
	
	btn:SetScript("OnEnter", function(s) Healbox:OnSpellButtonEnter(s) end)
	btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
	btn:SetScript("OnReceiveDrag", function(s) Healbox:OnSpellButtonReceiveDrag(s) end)
	btn:SetScript("OnDragStart", function(s) Healbox:OnSpellButtonDragStart(s) end)
	
	return btn
end

local function InitialConfigFunction(self)
	self:SetSize(120, 32)
	self:SetBackdrop(BACKDROP_TPL)
	self:SetBackdropColor(0, 0, 0, 0.8)
	self:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)
	self:SetAttribute("type1", "target")
	self:RegisterForClicks("AnyUp")

	self.predictBar = CreatePredictBar(self)
	self.healthBar = CreateBar(self, "HealthBar", 24, {0, 1, 0})
	self.healthBar:SetFrameLevel(self.predictBar:GetFrameLevel() + 1) -- healthBar renders above predictBar
	self.healthBar.text:SetPoint("LEFT", 6, 0)
	self.healthBar.text:SetJustifyH("LEFT")
	
	self.healthBar.hpText = self.healthBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.healthBar.hpText:SetPoint("RIGHT", -6, 0)

	self.roleIcon = self.healthBar:CreateTexture(nil, "OVERLAY")
	self.roleIcon:SetSize(14, 14)
	self.roleIcon:SetPoint("LEFT", 4, 0)
	self.roleIcon:SetTexture("Interface/LFGFrame/UI-LFG-ICON-PORTRAITROLES")
	self.roleIcon:Hide()

	self.raidIcon = self.healthBar:CreateTexture(nil, "OVERLAY")
	self.raidIcon:SetSize(14, 14)
	self.raidIcon:SetPoint("CENTER")
	self.raidIcon:SetTexture("Interface/TargetingFrame/UI-RaidTargetingIcons")
	self.raidIcon:Hide()
	
	self.manaBar = CreateBar(self, "ManaBar", 4, {0, 0, 1}, self.healthBar)
	
	self.CurseBar = CreateCurseBar(self, 124, 32, 16)
	self.CurseBar:ClearAllPoints()
	self.CurseBar:SetPoint("TOPLEFT", self, "TOPLEFT", -4, 4)
	self.CurseBar:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", -4, -4)

	self.spellButtons = {}
	self.buffFrames = {}
	for i = 1, 4 do self.buffFrames[i] = CreateBuffFrame(self, i) end
	for i = 1, MAX_BUTTONS do self.spellButtons[i] = CreateSpellButton(self, i) end

	Healbox.activeFrames[#Healbox.activeFrames + 1] = self

	self:SetScript("OnShow", function(f) Healbox:OnFrameShow(f) end)
	self:SetScript("OnHide", function(f) Healbox:OnFrameHide(f) end)
	self:SetScript("OnAttributeChanged", function(f, name, value) Healbox:OnFrameAttributeChanged(f, name, value) end)
end

function Healbox:CreatePartyHeader()
	local container = CreateFrame("Frame", "HealboxPartyContainer", UIParent)
	container:SetSize(120, 16)
	container:EnableMouse(true)
	container:SetMovable(true)
	container:SetClampedToScreen(true)
	container:RegisterForDrag("LeftButton")
	local function StopPartyDrag(f)
		if not f.isMoving or InCombatLockdown() then return end
		f.isMoving = false
		f:StopMovingOrSizing()
		local p, _, rp, x, y = f:GetPoint()
		if not p then return end
		DB.positions["Party"] = DB.positions["Party"] or {}
		local pos = DB.positions["Party"]
		pos.point, pos.relativePoint, pos.x, pos.y = p, rp, x, y
	end
	container.stopDrag = StopPartyDrag
	container:SetScript("OnDragStart", function(f)
		if not InCombatLockdown() then f.isMoving = true; f:StartMoving() end
	end)
	container:SetScript("OnDragStop", StopPartyDrag)
	container:SetScript("OnHide", StopPartyDrag)
	
	local title = container:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	title:SetPoint("TOPLEFT", 5, -2)
	title:SetText("Party")
	
	local bg = container:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetTexture(0, 0, 0, 0.5)
	
	local header = CreateFrame("Frame", "HealboxPartyHeader", container, "SecureGroupHeaderTemplate")
	header:SetPoint("TOPLEFT", container, "BOTTOMLEFT", 0, -2)
	header:SetAttribute("template", "SecureUnitButtonTemplate")
	header.initialConfigFunction = InitialConfigFunction
	header:SetAttribute("showPlayer", true)
	header:SetAttribute("showParty", true)
	header:SetAttribute("showSolo", true)
	header:SetAttribute("yOffset", -1)
	
	-- Pre-allocate all 5 party buttons at login so combat roster joins work
	header:SetAttribute("maxColumns", 1)
	header:SetAttribute("unitsPerColumn", 5)

	local validPoints = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 1, CENTER = 1, RIGHT = 1, BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1 }
	local pos = DB.positions["Party"]
	local p, rp, x, y = "TOPLEFT", "TOPLEFT", 100, -200
	if type(pos) == "table" then
		p = validPoints[pos.point] and pos.point or p
		rp = validPoints[pos.relativePoint] and pos.relativePoint or rp
		x = tonumber(pos.x) or x
		y = tonumber(pos.y) or y
	end

	container:SetPoint(p, UIParent, rp, x, y) -- SetClampedToScreen keeps Party handle on screen
	header:SetAttribute("startingIndex", -4)
	header:Show()
	header:SetAttribute("startingIndex", 1)
	container.header = header
	self.partyContainer = container
end

function Healbox:CreateOptionsUI()
	local panel = CreateFrame("Frame", "HealboxOptionsPanel", UIParent)
	panel.name = "Healbox"
	
	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Healbox Settings")

	local function CreateSlider(name, text, minVal, maxVal, step, yOffset, formatStr, dbKey, updateFunc)
		local slider = CreateFrame("Slider", "HealboxSlider"..name, panel, "OptionsSliderTemplate")
		slider:SetPoint("TOPLEFT", 16, yOffset)
		slider:SetMinMaxValues(minVal, maxVal)
		slider:SetValueStep(step)
		
		local label = _G[slider:GetName().."Text"]
		_G[slider:GetName().."Low"]:SetText(minVal)
		_G[slider:GetName().."High"]:SetText(maxVal)
		
		local function OnChanged(_, val)
			if step >= 1 then val = math_floor(val + 0.5) end
			label:SetText(text .. ": " .. string_format(formatStr, val))
			DB[dbKey] = val
			if updateFunc then updateFunc() end
		end
		local initVal = DB[dbKey] or minVal
		slider:SetValue(initVal)
		label:SetText(text .. ": " .. string_format(formatStr, initVal))
		slider:SetScript("OnValueChanged", OnChanged)
		return slider
	end

	-- In combat, UpdateButtons defers secure button show/hide until PLAYER_REGEN_ENABLED
	CreateSlider("ButtonCount", "Number of Buttons", 1, MAX_BUTTONS, 1, -60, "%.0f", "buttonCount", function() Healbox:UpdateSpells() end)
	CreateSlider("Scale", "Scale", 0.5, 2.0, 0.05, -110, "%.2f", "scale", function() Healbox:UpdateScale() end)

	local function CreateCheckbox(name, text, yOffset, dbKey, updateFunc)
		local cb = CreateFrame("CheckButton", "Healbox"..name.."Toggle", panel, "InterfaceOptionsCheckButtonTemplate")
		cb:SetPoint("TOPLEFT", 16, yOffset)
		_G[cb:GetName().."Text"]:SetText(text)
		-- CheckButtons in WotLK use OnClick, and GetChecked() returns 1/nil
		cb:SetScript("OnClick", function(s)
			DB[dbKey] = (s:GetChecked() and true or false)
			if updateFunc then updateFunc() end
		end)
		cb:SetChecked(DB[dbKey])
		return cb
	end

	CreateCheckbox("PredictBar", "Show Predicted Heals", -160, "showPredictBar", function() Healbox:UpdatePredictBars() end)
	CreateCheckbox("RoleIcons", "Show Role Icons", -190, "showRoleIcons", function() Healbox:PLAYER_ROLES_ASSIGNED() end)

	InterfaceOptions_AddCategory(panel)
end

local function CleanSpellToID(hc)
	if type(hc.spellToID) == "table" then
		for k, v in pairs(hc.spellToID) do
			if not v then hc.spellToID[k] = nil end
		end
	end
end

-- Guard against LibHealComm-4.0 r66 dropping PLAYER_ENTERING_WORLD, false-caching spellToID, and nil talent .spent
local function SyncHealComm(self)
	local hc = self.HealComm
	if not hc then return end
	local pGuid = UnitGUID("player")
	if pGuid and type(hc.guidToUnit) == "table" then hc.guidToUnit[pGuid] = "player" end
	CleanSpellToID(hc)
	if type(hc.talentData) == "table" then
		for _, v in pairs(hc.talentData) do
			if type(v) == "table" and v.spent == nil then v.spent = 0 end
		end
	end
	if hc.PLAYER_TALENT_UPDATE then hc:PLAYER_TALENT_UPDATE() end
	if hc.ZONE_CHANGED_NEW_AREA then hc:ZONE_CHANGED_NEW_AREA() end
	local syncRoster = GetNumRaidMembers() > 0 and hc.RAID_ROSTER_UPDATE or hc.PARTY_MEMBERS_CHANGED
	if syncRoster then pcall(syncRoster, hc) end
end

local function EnsureUnitSynced(self, unit)
	local hc = self.HealComm
	local guid = hc and UnitGUID(unit)
	if guid and type(hc.guidToUnit) == "table" and not hc.guidToUnit[guid] then
		SyncHealComm(self)
	end
end

local function PurgeHealComm(hc, now)
	CleanSpellToID(hc)
	if type(hc.pendingHeals) == "table" then
		for _, spells in pairs(hc.pendingHeals) do
			for _, pending in pairs(spells) do
				if (pending.bitType == hc.DIRECT_HEALS or pending.bitType == hc.BOMB_HEALS) and (pending.endTime or 0) + 1 < now then
					wipe(pending)
				end
			end
		end
	end
end

local function UpdateFramePredict(frame, hc, now4)
	local unit = hc and frame.TargetUnit
	if type(unit) == "string" and UnitExists(unit) and UnitIsConnected(unit) and not UnitIsDeadOrGhost(unit) then
		local guid = UnitGUID(unit)
		-- No cutoff for casts so slow heals show immediately; 4s window for HoTs/bombs
		local predictedHeal = guid and math_floor(((hc:GetHealAmount(guid, hc.CASTED_HEALS) or 0) + (hc:GetHealAmount(guid, hc.HOT_HEALS + hc.BOMB_HEALS, now4) or 0)) * (hc:GetHealModifier(guid) or 1)) or 0
		local maxHp = UnitHealthMax(unit) or 1
		local currentHp = UnitHealth(unit) or 0
		if predictedHeal > 0 and currentHp < maxHp then
			frame.predictBar:SetMinMaxValues(0, maxHp)
			frame.predictBar:SetValue(math_min(maxHp, currentHp + predictedHeal))
			frame.predictBar:Show()
			return
		end
	end
	frame.predictBar:Hide()
end

function Healbox:UpdatePredictBars()
	local hc = DB.showPredictBar and self.HealComm
	local now4 = hc and (GetTime() + 4)
	for fi = 1, #self.activeFrames do
		UpdateFramePredict(self.activeFrames[fi], hc, now4)
	end
end

function Healbox:ADDON_LOADED(name)
	if name ~= addonName then return end
	EventFrame:UnregisterEvent("ADDON_LOADED")

	local savedDB = type(_G.HealboxDB) == "table" and _G.HealboxDB or {}
	for k, v in pairs(DB) do
		if savedDB[k] == nil or (type(v) == "table" and type(savedDB[k]) ~= "table") then
			savedDB[k] = type(v) == "table" and {} or v
		end
	end
	DB = savedDB
	DB.buttonCount = math_min(MAX_BUTTONS, math_max(1, math_floor((tonumber(DB.buttonCount) or 5) + 0.5)))
	DB.scale = math_min(2.0, math_max(0.5, tonumber(DB.scale) or 1.0))
	if type(DB.showPredictBar) ~= "boolean" then DB.showPredictBar = true end
	if type(DB.showRoleIcons) ~= "boolean" then DB.showRoleIcons = true end
	_G.HealboxDB = DB

	self:CreateOptionsUI()

	_G.SLASH_HEALBOX1 = "/healbox"
	_G.SLASH_HEALBOX2 = "/hb"
	_G.SlashCmdList["HEALBOX"] = function()
		-- WotLK bug: first call opens the frame, second selects the category
		InterfaceOptionsFrame_OpenToCategory("Healbox")
		InterfaceOptionsFrame_OpenToCategory("Healbox")
	end
end

function Healbox:PLAYER_LOGIN()
	-- Pre-compute CuresByName cache (Healium optimization - cache lookup table once)
	for _, data in ipairs(SPELL_LIST) do
		local name = GetSpellInfo(data[1])
		if name then 
			if not CuresByName[name] then CuresByName[name] = {} end
			for k, v in pairs(data[2]) do
				if v then CuresByName[name][k] = true end
			end
		end
	end

	self:CreatePartyHeader()
	self:UpdateSpells()
	self:UpdateScale()
	
	EventFrame:RegisterEvent("UNIT_HEALTH")
	EventFrame:RegisterEvent("UNIT_MAXHEALTH")
	EventFrame:RegisterEvent("UNIT_CONNECTION")
	EventFrame:RegisterEvent("UNIT_NAME_UPDATE")
	EventFrame:RegisterEvent("UNIT_AURA")
	
	for ev in pairs(unitPowerEvents) do EventFrame:RegisterEvent(ev) end

	EventFrame:RegisterEvent("PARTY_MEMBERS_CHANGED")
	EventFrame:RegisterEvent("RAID_ROSTER_UPDATE")
	EventFrame:RegisterEvent("RAID_TARGET_UPDATE")
	EventFrame:RegisterEvent("PLAYER_ROLES_ASSIGNED")
	EventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
	EventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	EventFrame:RegisterEvent("SPELLS_CHANGED")
	EventFrame:RegisterEvent("UPDATE_MACROS")
	EventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
	EventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
	EventFrame:RegisterEvent("SPELL_UPDATE_COOLDOWN")
	EventFrame:RegisterEvent("SPELL_UPDATE_USABLE")

	-- LibHealComm-4.0 Integration (delayed to PLAYER_LOGIN to ensure all addons are loaded)
	-- Dual fallback: LibStub (Ace3 standard) or _G (standalone/VuhDo/X-Perl)
	local HealComm = (LibStub and LibStub:GetLibrary("LibHealComm-4.0", true)) or _G.LibHealComm
	if HealComm then
		self.HealComm = HealComm
		HealComm.RegisterCallback(self, "HealComm_HealStarted", "UpdatePredictBars")
		HealComm.RegisterCallback(self, "HealComm_HealUpdated", "UpdatePredictBars")
		HealComm.RegisterCallback(self, "HealComm_HealDelayed", "UpdatePredictBars")
		HealComm.RegisterCallback(self, "HealComm_HealStopped", "UpdatePredictBars")
		HealComm.RegisterCallback(self, "HealComm_ModifierChanged", "UpdatePredictBars")
		HealComm.RegisterCallback(self, "HealComm_GUIDDisappeared", "UpdatePredictBars")
		SyncHealComm(self)
	end
end

local ROLE_COORDS = {
	TANK    = { 0, 19/64, 22/64, 41/64 },
	HEALER  = { 20/64, 39/64, 1/64, 20/64 },
	DAMAGER = { 20/64, 39/64, 22/64, 41/64 },
}

local function UpdateUnitRole(frame, unit)
	local coords
	if DB.showRoleIcons and unit and UnitExists(unit) then
		local isTank, isHealer, isDamage = UnitGroupRolesAssigned(unit)
		local role = (isTank and "TANK") or (isHealer and "HEALER") or (isDamage and "DAMAGER")
			or (GetPartyAssignment("MAINTANK", unit) and "TANK")
		coords = role and ROLE_COORDS[role]
	end
	if coords then
		frame.roleIcon:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
		frame.roleIcon:Show()
		frame.healthBar.text:SetPoint("LEFT", 20, 0)
	else
		frame.roleIcon:Hide()
		frame.healthBar.text:SetPoint("LEFT", 6, 0)
	end
end

---@param event string
---@param unit string
function Healbox:OnUnitEvent(event, unit)
	if not self.unitFrames[unit] then return end
	local isHealth = (event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH")
	local isAura = (event == "UNIT_AURA")
	local isName = (event == "UNIT_NAME_UPDATE")
	local hc = isHealth and DB.showPredictBar and self.HealComm
	local now4 = hc and (GetTime() + 4)
	
	for frame in pairs(self.unitFrames[unit]) do 
		if isHealth then 
			self:UpdateUnitHealth(frame, unit)
			UpdateFramePredict(frame, hc, now4)
		elseif isAura then 
			self:UpdateUnitBuffs(frame, unit)
			self:UpdateUnitDebuffs(frame, unit)
		elseif isName then
			frame.healthBar.text:SetText(UnitName(unit) or "Unknown")
			UpdateUnitRole(frame, unit)
		else 
			self:UpdateUnitMana(frame, unit) 
		end
	end
	if isName then EnsureUnitSynced(self, unit) end
end

-- WoW 3.3.5a SecureGroupHeader can stay blank after roster/combat/zone transitions
function Healbox:RefreshHeader()
	SyncHealComm(self)
	self:PLAYER_ROLES_ASSIGNED()
	if InCombatLockdown() then
		self.pendingRosterUpdate = true
		return
	end
	self.pendingRosterUpdate = false
	local h = self.partyContainer and self.partyContainer.header
	if h then h:Hide(); h:Show() end
end

function Healbox:PLAYER_REGEN_DISABLED()
	local c = self.partyContainer
	if c and c.stopDrag then c.stopDrag(c) end
end

function Healbox:PLAYER_REGEN_ENABLED()
	if self.pendingButtonUpdate then
		self.pendingButtonUpdate = false
		self:UpdateButtons()
	end
	if self.pendingRosterUpdate then
		self:RefreshHeader()
	end
	if self.pendingScaleUpdate then
		self.pendingScaleUpdate = false
		self:UpdateScale()
	end
end

function Healbox:SPELLS_CHANGED()
	SyncHealComm(self)
	self:UpdateSpells()
end

function Healbox:UPDATE_MACROS()
	self:UpdateSpells()
end

local function ParseMacroMainSpell(mIndex)
	local body = mIndex and GetMacroBody(mIndex)
	if type(body) ~= "string" then return nil end
	local castLine = body:match("/cast%s+([^\n]+)")
	if not castLine then return nil end
	local clean = castLine:gsub("%[.-]%s*", ""):match("^([^;]+)")
	clean = clean and clean:match("^%s*(.-)%s*$")
	return (clean and clean ~= "") and clean or nil
end

function Healbox:UpdateSpells()
	wipe(self.activeSpellsHash)
	wipe(self.actualSpell)
	wipe(self.mainSpell)
	for k in pairs(self.canCure) do self.canCure[k] = false end

	local count, spells, icons = DB.buttonCount, DB.spells, DB.icons

	for i = 1, MAX_BUTTONS do
		local spellName = spells[i]
		if type(spellName) == "string" and spellName ~= "" then
			local actualSpell, mIndex = spellName, nil
			if spellName:sub(1, 6) == "macro:" then
				-- shortcut: uses GetMacroSpell + first /cast for indicators/tooltip; no custom condition parser
				mIndex = ResolveMacroIndex(spellName)
				local main = ParseMacroMainSpell(mIndex)
				self.mainSpell[spellName] = main
				actualSpell = (mIndex and GetMacroSpell(mIndex)) or main or spellName
			end
			self.actualSpell[spellName] = actualSpell

			if mIndex then
				local _, _, mIcon = GetSpellInfo(actualSpell)
				if not mIcon then _, mIcon = GetMacroInfo(mIndex) end
				if mIcon then icons[i] = mIcon end
			elseif not icons[i] then
				_, _, icons[i] = GetSpellInfo(actualSpell)
			end

			if i <= count then
				self.activeSpellsHash[actualSpell] = true
				local cure = CuresByName[actualSpell]
				if cure then
					for k, v in pairs(cure) do if v then self.canCure[k] = true end end
				end
			end
		end
	end

	self:UpdateSpellCache()

	for i = 1, #self.activeFrames do
		local frame = self.activeFrames[i]
		if frame.TargetUnit then
			self:UpdateUnitBuffs(frame, frame.TargetUnit)
			self:UpdateUnitDebuffs(frame, frame.TargetUnit)
		end
	end
	self:UpdateButtons()
end

function Healbox:UpdateSpellCache()
	local count = DB.buttonCount
	local spells = DB.spells
	for i = 1, count do
		local spellName = spells[i]
		if type(spellName) == "string" and spellName ~= "" then
			local isUsable, notEnoughMana = IsUsableSpell(self.actualSpell[spellName] or spellName)
			self.usableCache[spellName] = isUsable
			self.manaCache[spellName] = notEnoughMana
		end
	end
end

function Healbox:UpdateCooldowns()
	local count, spells = DB.buttonCount, DB.spells
	for i = 1, count do
		local spellName = spells[i]
		local start, duration, enabled
		if type(spellName) == "string" and spellName ~= "" then
			start, duration, enabled = GetSpellCooldown(self.actualSpell[spellName] or spellName)
		end
		for fi = 1, #self.activeFrames do
			local cd = self.activeFrames[fi].spellButtons[i].cooldown
			if start and duration and duration > 0 and enabled == 1 then
				CooldownFrame_SetTimer(cd, start, duration, enabled)
			else
				cd:Hide()
			end
		end
	end
end

function Healbox:SPELL_UPDATE_COOLDOWN()
	-- Throttle: only set flag, actual update happens in OnUpdateTimer
	self.needsCacheUpdate = true
end

function Healbox:SPELL_UPDATE_USABLE()
	self:UpdateSpellCache()
end

function Healbox:UpdateButtons()
	if InCombatLockdown() then self.pendingButtonUpdate = true; return end

	local count, spells, icons = DB.buttonCount, DB.spells, DB.icons

	for fi = 1, #self.activeFrames do
		local frame = self.activeFrames[fi]

		for i = 1, count do
			local btn = frame.spellButtons[i]
			btn:Show()
			local spell = spells[i]
			local hasSpell = (type(spell) == "string" and spell ~= "")
			local validIcon = hasSpell and type(icons[i]) == "string" and icons[i]
			if hasSpell and spell:sub(1, 6) == "macro:" then
				local macroIndex = ResolveMacroIndex(spell)
				-- 3.3.5a does not inject frame unit into macro body; macro handles its own target
				btn:SetAttribute("type1", "macro")
				btn:SetAttribute("macro", macroIndex)
				if not macroIndex then validIcon = nil end -- show placeholder icon when macro is missing/renamed
			else
				btn:SetAttribute("type1", "spell")
				btn:SetAttribute("spell", hasSpell and spell or nil)
			end
			btn.icon:SetTexture(validIcon or "Interface/Icons/INV_Misc_QuestionMark")
			local c = hasSpell and 1 or 0.5
			btn.icon:SetVertexColor(c, c, c)
			btn.colorState = nil
		end
		for i = count + 1, MAX_BUTTONS do frame.spellButtons[i]:Hide() end

		if frame.CurseBar then
			local last = count > 0 and frame.spellButtons[count] or frame
			frame.CurseBar:SetPoint("RIGHT", last, "RIGHT", 4, 0)
		end
	end
	self:UpdateCooldowns()
end

function Healbox:UpdateScale()
	-- Deferred in combat because partyContainer parents a protected SecureGroupHeader
	if InCombatLockdown() then self.pendingScaleUpdate = true; return end
	if self.partyContainer then
		self.partyContainer:SetScale(DB.scale)
	end
end

local BTN_COLORS = {
	[1] = { 1, 0.3, 0.3 }, -- Out of range
	[2] = { 1, 1, 1 },     -- Ready
	[3] = { 0.5, 0.5, 1 }, -- OOM
	[4] = { 0.3, 0.3, 0.3 }, -- Unavailable / dead
}

local function SetBtnState(btn, state)
	if btn.colorState == state then return end
	btn.colorState = state
	local c = BTN_COLORS[state]
	btn.icon:SetVertexColor(c[1], c[2], c[3])
end

local function GetBtnState(self, spellName, unit, canCheck)
	if not canCheck then return 4 end
	local isUsable, notEnoughMana = self.usableCache[spellName], self.manaCache[spellName]
	local inRange = IsSpellInRange(self.actualSpell[spellName] or spellName, unit) -- checks frame unit, even if macro targets elsewhere
	return ((isUsable or notEnoughMana) and inRange == 0 and 1)
		or (isUsable and 2) or (notEnoughMana and 3) or 4
end

function Healbox:OnUpdateTimer()
	local count = DB.buttonCount
	local spells = DB.spells

	if self.needsCacheUpdate then
		self:UpdateSpellCache()
		self:UpdateCooldowns()
		self.needsCacheUpdate = false
	end

	if self.HealComm then PurgeHealComm(self.HealComm, GetTime()) end
	self:UpdatePredictBars()

	for fi = 1, #self.activeFrames do
		local frame = self.activeFrames[fi]
		local unit = frame.TargetUnit
		if unit then
			local canCheck = type(unit) == "string" and UnitIsVisible(unit) and not UnitIsDeadOrGhost(unit)
			for i = 1, count do
				local spellName = spells[i]
				if type(spellName) == "string" and spellName ~= "" then
					SetBtnState(frame.spellButtons[i], GetBtnState(self, spellName, unit, canCheck))
				end
			end
		end
	end
end

function Healbox:PLAYER_ROLES_ASSIGNED()
	for i = 1, #self.activeFrames do
		local frame = self.activeFrames[i]
		if frame.TargetUnit then UpdateUnitRole(frame, frame.TargetUnit) end
	end
end

local function UpdateUnitRaidIcon(frame, unit)
	local idx = unit and GetRaidTargetIndex(unit)
	if idx then
		SetRaidTargetIconTexture(frame.raidIcon, idx)
		frame.raidIcon:Show()
	else
		frame.raidIcon:Hide()
	end
end

function Healbox:RAID_TARGET_UPDATE()
	for i = 1, #self.activeFrames do
		local frame = self.activeFrames[i]
		if frame.TargetUnit then UpdateUnitRaidIcon(frame, frame.TargetUnit) end
	end
end

---@param frame any
---@param unit string
function Healbox:RefreshFrameData(frame, unit)
	if not unit then return end
	EnsureUnitSynced(self, unit)
	frame.healthBar.text:SetText(UnitName(unit) or "Unknown")
	UpdateUnitRole(frame, unit)
	UpdateUnitRaidIcon(frame, unit)
	self:UpdateUnitHealth(frame, unit)
	local hc = DB.showPredictBar and self.HealComm
	UpdateFramePredict(frame, hc, hc and (GetTime() + 4))
	self:UpdateUnitMana(frame, unit)
	self:UpdateUnitBuffs(frame, unit)
	self:UpdateUnitDebuffs(frame, unit)
end

---@param frame any
---@param unit string
function Healbox:UpdateUnitHealth(frame, unit)
	if not UnitExists(unit) then return end
	local maxHp = math_max(1, UnitHealthMax(unit))
	local isOffline = not UnitIsConnected(unit)
	local isDead = UnitIsDeadOrGhost(unit)
	local hp = (isOffline or isDead) and 0 or UnitHealth(unit)
	local percent = hp / maxHp
	
	frame.healthBar:SetMinMaxValues(0, maxHp)
	frame.healthBar:SetValue(hp)
	frame.healthBar.hpText:SetText(isOffline and "Offline" or isDead and "Dead" or math_floor(percent * 100) .. "%")
	
	if isOffline or isDead then
		frame.healthBar:SetStatusBarColor(0.5, 0.5, 0.5)
	elseif percent < 0.3 then 
		frame.healthBar:SetStatusBarColor(1, 0, 0)
	elseif percent < 0.6 then 
		frame.healthBar:SetStatusBarColor(1, 0.9, 0)
	else 
		frame.healthBar:SetStatusBarColor(0, 1, 0) 
	end
end

---@param frame any
---@param unit string
function Healbox:UpdateUnitMana(frame, unit)
	if not UnitExists(unit) then return end
	frame.manaBar:SetMinMaxValues(0, math_max(1, UnitPowerMax(unit)))
	frame.manaBar:SetValue((not UnitIsConnected(unit) or UnitIsDeadOrGhost(unit)) and 0 or UnitPower(unit))
	
	local pType, pToken = UnitPowerType(unit)
	-- Use PowerBarColor from global cache (Healium pattern)
	local colorInfo = PowerBarColor[pToken] or PowerBarColor[pType]
	if colorInfo then
		local r, g, b = colorInfo.r or 0, colorInfo.g or 0, colorInfo.b or 1
		frame.manaBar:SetStatusBarColor(r, g, b)
	end
end

---@param frame any
---@param unit string
function Healbox:UpdateUnitBuffs(frame, unit)
	local buffIndex = 1
	for i = 1, 40 do
		local name, _, icon, count, _, duration, expirationTime, unitCaster = UnitBuff(unit, i, "HELPFUL")
		if not name then break end
		if unitCaster == "player" and self.activeSpellsHash[name] then
			local buffFrame = frame.buffFrames[buffIndex]
			if buffFrame then
				buffFrame.icon:SetTexture(icon)
				buffFrame.count:SetText((count or 0) > 1 and count or "")
				if duration and duration > 0 then
					buffFrame.cooldown:SetCooldown(expirationTime - duration, duration)
					buffFrame.cooldown:Show()
				else
					buffFrame.cooldown:Hide()
				end
				buffFrame:Show()
				buffIndex = buffIndex + 1
				if buffIndex > 4 then break end
			end
		end
	end
	for i = buffIndex, 4 do if frame.buffFrames[i] then frame.buffFrames[i]:Hide() end end
end

---@param frame any
---@param unit string
function Healbox:UpdateUnitDebuffs(frame, unit)
	local highestWeight = 10
	local highestType
	wipe(foundDebuffs)

	for i = 1, 40 do
		local name, _, _, _, dType = UnitDebuff(unit, i, "HARMFUL")
		if not name then break end
		local w = dType and DEBUFF_PRIORITY[dType]
		if w then
			foundDebuffs[dType] = true
			if self.canCure[dType] and w < highestWeight then
				highestWeight, highestType = w, dType
			end
		end
	end

	local currentColor = frame.hasDebuffColor
	if highestType then
		local color = DEBUFF_COLOR[highestType]
		frame.hasDebuffColor = color
		if currentColor ~= color then
			frame.CurseBar:SetBackdropBorderColor(color.r, color.g, color.b)
			frame.CurseBar:Show()
		end
	elseif currentColor then
		frame.hasDebuffColor = nil
		frame.CurseBar:Hide()
	end

	local count = DB.buttonCount
	local spells = DB.spells

	for i = 1, count do
		local btn = frame.spellButtons[i]
		local s = spells[i]
		local cure = s and CuresByName[self.actualSpell[s] or s]
		local btnHighlight
		if cure then
			for j = 1, 4 do
				local dt = PRIORITY_ORDER[j]
				if cure[dt] and foundDebuffs[dt] then btnHighlight = dt; break end
			end
		end
		if btnHighlight then
			if btn.lastDebuffType ~= btnHighlight then
				local color = DEBUFF_COLOR[btnHighlight]
				btn.CurseBar:SetBackdropBorderColor(color.r, color.g, color.b)
				btn.CurseBar:Show()
				btn.lastDebuffType = btnHighlight
			end
		elseif btn.lastDebuffType then
			btn.CurseBar:Hide()
			btn.lastDebuffType = nil
		end
	end
end

local RANGE_TEXT = {
	[0] = { "|cFFFF3333Out of Range|r", 1, 0.3, 0.3 },
	[1] = { "|cFF33FF33In Range|r", 0.3, 1, 0.3 },
}
local RANGE_NA = { "|cFF888888Not Applicable|r", 0.5, 0.5, 0.5 }

function Healbox:OnSpellButtonEnter(btn)
	local spellName = DB.spells[btn.index]
	GameTooltip:SetOwner(btn, "ANCHOR_TOPLEFT")

	if type(spellName) ~= "string" or spellName == "" then
		GameTooltip:SetText("|cFFFFFFFFNo Spell|n|cFF00FF00Drag and drop a spell or macro|nhere from your spellbook.")
		GameTooltip:Show()
		return
	end

	if spellName:sub(1, 6) == "macro:" then
		local macroIndex = ResolveMacroIndex(spellName)
		local macroName, iconPath = macroIndex and GetMacroInfo(macroIndex)
		if macroName then
			GameTooltip:SetText(iconPath and ("|T" .. iconPath .. ":16|t " .. macroName) or macroName, 1, 1, 1)
			local main = self.mainSpell[spellName]
			local link = main and GetSpellLink(main)
			if type(link) == "string" then
				GameTooltip:AddLine(SPACER, 0, 0, 0)
				GameTooltip:AddLine("Main Spell: " .. link, 0.5, 0.8, 1)
			end
		else
			GameTooltip:SetText("|cFFFF3333Missing Macro:|r " .. spellName:sub(7), 1, 1, 1)
		end
	else
		local link = GetSpellLink(spellName)
		if type(link) == "string" then GameTooltip:SetHyperlink(link) else GameTooltip:SetText(spellName, 1, 1, 1) end
	end

	local unit = btn:GetParent().TargetUnit -- always checks frame unit, even if a macro targets elsewhere
	if unit and UnitExists(unit) then
		GameTooltip:AddLine(SPACER, 0, 0, 0)
		GameTooltip:AddLine("Target: |cFF00FF00" .. (UnitName(unit) or ""), 1, 1, 1)
		local r = RANGE_TEXT[IsSpellInRange(self.actualSpell[spellName] or spellName, unit)] or RANGE_NA
		GameTooltip:AddLine(r[1], r[2], r[3], r[4])
	end
	GameTooltip:Show()
end

local function PickupSaved(entry)
	if type(entry) ~= "string" or entry == "" then return end
	if entry:sub(1, 6) == "macro:" then
		local idx = ResolveMacroIndex(entry)
		if idx then PickupMacro(idx) end
	else
		PickupSpell(entry)
	end
end

function Healbox:OnSpellButtonReceiveDrag(btn)
	if InCombatLockdown() then print("|cFFFF0000Healbox:|r Cannot change spells in combat."); return end

	local infoType, index, bookType = GetCursorInfo()
	local saveValue, icon

	if infoType == "spell" and index then
		if IsPassiveSpell(index, bookType) then print("|cFFFF0000Healbox:|r Cannot assign passive spells."); return end
		local sName = GetSpellInfo(index, bookType)
		if sName then saveValue, _, icon = GetSpellInfo(sName) end
	elseif infoType == "macro" and index then
		local mName, iconPath = GetMacroInfo(index)
		saveValue, icon = "macro:" .. (mName or tostring(index)), iconPath
	else
		return
	end

	local oldSpell = DB.spells[btn.index]
	DB.spells[btn.index] = saveValue
	DB.icons[btn.index] = icon
	self:UpdateSpells()
	ClearCursor()

	if IsShiftKeyDown() then PickupSaved(oldSpell) end
end

function Healbox:OnSpellButtonDragStart(btn)
	if InCombatLockdown() or not IsShiftKeyDown() then return end

	local spellName = DB.spells[btn.index]
	if type(spellName) == "string" and spellName ~= "" then
		DB.spells[btn.index] = nil
		DB.icons[btn.index] = nil
		self:UpdateSpells()
		PickupSaved(spellName)
	end
end

local updateTimer = 0
local function OnUpdateTimerTick(_, elapsed)
	updateTimer = updateTimer + elapsed
	if updateTimer >= 0.15 then
		updateTimer = 0
		Healbox:OnUpdateTimer()
	end
end

local function SetFrameUnit(self, frame, unit)
	local old = frame.TargetUnit
	if type(old) == "string" and self.unitFrames[old] then
		self.unitFrames[old][frame] = nil
		if not next(self.unitFrames[old]) then self.unitFrames[old] = nil end
	end
	if type(unit) == "string" and frame:IsShown() then
		frame.TargetUnit = unit
		self.unitFrames[unit] = self.unitFrames[unit] or {}
		self.unitFrames[unit][frame] = true
		self:RefreshFrameData(frame, unit)
	else
		frame.TargetUnit = nil
		frame.predictBar:Hide()
	end
	EventFrame:SetScript("OnUpdate", next(self.unitFrames) and OnUpdateTimerTick or nil)
end

---@param frame any
function Healbox:OnFrameShow(frame)
	frame.healthBar:SetFrameLevel(frame.predictBar:GetFrameLevel() + 1) -- re-enforce z-order after header Hide/Show
	SetFrameUnit(self, frame, frame:GetAttribute("unit"))
end

---@param frame any
function Healbox:OnFrameHide(frame)
	SetFrameUnit(self, frame, nil)
end

---@param frame any
---@param name string
---@param value any
function Healbox:OnFrameAttributeChanged(frame, name, value)
	if name == "unit" then SetFrameUnit(self, frame, value) end
end

EventFrame:RegisterEvent("ADDON_LOADED")
EventFrame:RegisterEvent("PLAYER_LOGIN")

-- Event Handlers table for O(1) dispatch (explicit args to avoid GC churn in Lua 5.1)
local function OnPowerEvent(unit)
	Healbox:OnUnitEvent("UNIT_POWER", unit)
end

local function OnRosterEvent()
	Healbox:RefreshHeader()
end

local EventHandlers = {
	UNIT_HEALTH = function(unit) Healbox:OnUnitEvent("UNIT_HEALTH", unit) end,
	UNIT_MAXHEALTH = function(unit) Healbox:OnUnitEvent("UNIT_MAXHEALTH", unit) end,
	UNIT_CONNECTION = function(unit) Healbox:OnUnitEvent("UNIT_HEALTH", unit); Healbox:OnUnitEvent("UNIT_POWER", unit) end,
	UNIT_NAME_UPDATE = function(unit) Healbox:OnUnitEvent("UNIT_NAME_UPDATE", unit) end,
	UNIT_AURA = function(unit) Healbox:OnUnitEvent("UNIT_AURA", unit) end,
	PARTY_MEMBERS_CHANGED = OnRosterEvent,
	RAID_ROSTER_UPDATE = OnRosterEvent,
	PLAYER_ENTERING_WORLD = OnRosterEvent,
	ZONE_CHANGED_NEW_AREA = OnRosterEvent,
}

for ev in pairs(unitPowerEvents) do
	EventHandlers[ev] = OnPowerEvent
end

---@type string
---@param event string
local function OnEvent(_, event, arg1)
	-- _: EventFrame (not used), event name, arg1 (unit or nil)
	local handler = EventHandlers[event]
	if handler then
		handler(arg1)
	else
		local method = rawget(Healbox, event)
		if method then 
			method(Healbox, arg1) 
		end
	end
end

EventFrame:SetScript("OnEvent", OnEvent)
