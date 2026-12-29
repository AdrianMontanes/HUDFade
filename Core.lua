-- HUD Fade: fades the whole interface as one layer.
--
-- UI addons like EllesmereUI set their own frames' alpha for mouseover and visibility rules, so fading those
-- frames one by one fights them. We only change UIParent's alpha, which multiplies with whatever they do.
-- The few things that ignore UIParent's alpha (3D models, world names, nameplates) are handled separately.

local ADDON, ns = ...

local HUDFade = {}
_G.HUDFade = HUDFade
ns.core = HUDFade

BINDING_HEADER_HUDFADE = "HUD Fade"
BINDING_NAME_HUDFADE_TOGGLE = "Hide / show the HUD"
BINDING_NAME_HUDFADE_PEEK = "Show the HUD while held"
BINDING_NAME_HUDFADE_SCREENSHOT = "Take a screenshot without the HUD"
BINDING_NAME_HUDFADE_ENABLE = "Turn HUD Fade on / off"
BINDING_NAME_HUDFADE_PAN = "Start / stop the camera pan"

local DEFAULTS = {
	enabled = true,        -- master switch
	startHidden = false,   -- begin each session with the HUD hidden
	idleSeconds = 30,      -- hide after this long with no input at all (0 = never)
	awayMinutes = 10,      -- after this long with no input, hide even over an open window or chat box
	hiddenAlpha = 0,       -- opacity while hidden (0 = true black)
	fadeOut = 1.0,         -- seconds to fade out
	fadeIn = 0.2,          -- seconds to fade back in
	showCombat = true,
	showTarget = true,
	showCasting = false,
	showWindows = true,    -- bags, map, popups, chat typing, any window you open
	showDead = true,
	hideNames = true,      -- floating player/NPC names and chat bubbles
	hideNameplates = true,
	hideOutline = true,    -- target selection circle and outlines
	hideDamage = true,     -- damage and healing numbers over targets
	mouseWakes = true,     -- mouse movement ends idle hiding (it always counts while the HUD is visible)
	mouseClicks = true,    -- a click ends idle hiding (it always counts while the HUD is visible)
	activeCamera = false,  -- turning the camera counts as activity for the idle timer
	activeAutorun = false, -- auto-run, follow and flight paths count as activity for the idle timer
	replaceAltZ = true,    -- the game's Hide UI key (Alt+Z) runs our toggle instead
	cleanPrintScreen = false, -- the game's screenshot key leaves the HUD out
	minimapButton = true,
	oneBarAtATime = true,  -- on mouseover, only the action bar under the mouse comes back
	pixelShift = false,    -- burn-in protection, see Pixel shift below
	shiftPixels = 2,       -- screen pixels
	shiftMinutes = 3,      -- minutes between moves
	panWhen = "away",      -- "off", "idle" or "away": when the camera turns slowly, see Camera pan below
	panSeconds = 180,      -- seconds for one full turn
	welcomeShown = false,  -- the welcome window has been closed once
}
HUDFade.DEFAULTS = DEFAULTS

local GRACE = 1 -- seconds
local held = {} -- movement keys currently held down (holding W counts as input the whole time)

local DB
local state = {
	current = 1,        -- the opacity HUD Fade last gave UIParent
	target = 1,         -- where the fade is heading
	hudOff = false,     -- the toggle
	peek = false,
	shot = false,       -- a clean screenshot is being taken
	inCombat = false,
	casting = false,
	moving = false,
	window = false,     -- the open window seen last tick, so opening one counts as input once
	lastInput = 0,
	lastWanted = -math.huge, -- last time any reason to show the HUD was active (for GRACE)
	suppressed = {},    -- reasons active when the user hid the HUD; ignored until they end
	cvarsHidden = false,
}
HUDFade.state = state

local function now() return GetTime() end

local function say(msg)
	print("|cff7fd4ffHUD Fade|r: " .. msg)
end
HUDFade.Print = say

-- Since 12.0 some values are "secrets" (e.g. a target frame's range fade) and comparing one is an error.
-- Frame reads go through ask(), which returns nil on an error or a secret.
local function readable(v)
	if issecretvalue and issecretvalue(v) then return nil end
	return v
end

local function ask(f, method, arg)
	local fn = f and f[method]
	if type(fn) ~= "function" then return nil end
	local ok, v = pcall(fn, f, arg)
	if not ok then return nil end
	return readable(v)
end

-- Same for boolean API calls like UnitExists("target"): an error or a secret counts as false.
local function is(fn, arg)
	if type(fn) ~= "function" then return false end
	local ok, v = pcall(fn, arg)
	return ok and readable(v) and true or false
end

---------------------------------------------------------------------------
-- CVars turned off while hidden (world names, target outline, nameplates)
---------------------------------------------------------------------------
local NAME_CVARS = {
	"UnitNameOwn", "UnitNameNPC", "UnitNameInteractiveNPC", "UnitNameHostleNPC", "UnitNameFriendlySpecialNPCName",
	"UnitNameNonCombatCreatureName", "UnitNameFriendlyPlayerName", "UnitNameEnemyPlayerName",
	"UnitNameFriendlyPetName", "UnitNameEnemyPetName", "UnitNameFriendlyGuardianName", "UnitNameEnemyGuardianName",
	"UnitNameFriendlyTotemName", "UnitNameEnemyTotemName", "UnitNameFriendlyMinionName", "UnitNameEnemyMinionName",
	"chatBubbles", "chatBubblesParty", -- chat bubbles are world text too
}
-- There is no CVar for the target's own name: the game always shows it.

-- Target selection circle, Outline Mode, and the "find yourself" highlight. CVars the client lacks are skipped.
local OUTLINE_CVARS = {
	"ObjectSelectionCircle", "Outline", "findYourselfAnywhere", "findYourselfInBG", "findYourselfInRaid",
}
-- Damage and healing numbers over targets (world text). The _v2 names are the current ones, the rest older clients'.
local DAMAGE_CVARS = {
	"floatingCombatTextCombatDamage_v2", "floatingCombatTextCombatHealing_v2", "floatingCombatTextPetMeleeDamage_v2",
	"floatingCombatTextPetSpellDamage_v2", "floatingCombatTextCombatDamage", "floatingCombatTextCombatHealing",
	"floatingCombatTextPetMeleeDamage", "floatingCombatTextPetSpellDamage",
}
-- nameplateShowFriendlyPlayers also drives EllesmereUI's name-only plates.
local PLATE_CVARS = {
	"nameplateShowEnemies", "nameplateShowFriends", "nameplateShowFriendlyPlayers", "nameplateShowFriendlyNPCs",
}

local getCVar = (C_CVar and C_CVar.GetCVar) or GetCVar
local setCVar = (C_CVar and C_CVar.SetCVar) or SetCVar

local function cvarIs(name, value)
	local ok, v = pcall(getCVar, name)
	return ok and v == value
end

-- Old values are kept in the saved variables, so a crash while hidden still restores them at the next login.
-- Some CVars can't change in combat; a change the game refused is tried again when combat ends.
local function cvarsOff(list)
	for _, name in ipairs(list) do
		local okGet, value = pcall(getCVar, name)
		if okGet and value ~= nil and value ~= "0" and DB.restore[name] == nil then
			if pcall(setCVar, name, "0") and cvarIs(name, "0") then DB.restore[name] = value end
		end
	end
end

local function cvarsBack(list)
	for _, name in ipairs(list) do
		local value = DB.restore[name]
		if value ~= nil and pcall(setCVar, name, value) and (value == "0" or not cvarIs(name, "0")) then
			DB.restore[name] = nil
		end
	end
end

---------------------------------------------------------------------------
-- Minimap: its icons and player arrow ignore UIParent's alpha, and a partly faded map can render blank indoors,
-- so it is hidden outright.
---------------------------------------------------------------------------
local minimapHiddenByUs = false
local minimapBusy = false

local function canTouch(f)
	return not (InCombatLockdown() and ask(f, "IsProtected"))
end

local function hideMinimap()
	local m = Minimap
	if not (m and ns.elements.HidesMinimap()) or not canTouch(m) then return end
	if ask(m, "IsShown") then
		minimapBusy = true
		if pcall(m.Hide, m) then minimapHiddenByUs = true end
		minimapBusy = false
	end
end

-- RareScanner clears its minimap icons and rare areas when its 2 s check finds the minimap hidden, and draws them
-- again only on a zone change. Its minimap module is private, but HereBeDragons keeps it as the owner of its icons.
local function redrawRareScanner()
	local lib = LibStub and LibStub("HereBeDragons-Pins-2.0", true)
	local owners = lib and lib.minimapPinRegistry
	if type(owners) ~= "table" then return end
	for owner, icons in pairs(owners) do
		if type(owner) == "table" and type(owner.RefreshAllData) == "function"
			and type(owner.SetCameraAway) == "function" then
			if type(icons) == "table" and next(icons) == nil then owner.RefreshAllData(true) end
			return
		end
	end
end

local function showMinimap()
	local m = Minimap
	if not (m and minimapHiddenByUs) or not canTouch(m) then return end
	minimapHiddenByUs = false
	minimapBusy = true
	pcall(m.Show, m)
	minimapBusy = false
	C_Timer.After(0, function() pcall(redrawRareScanner) end)
end

local function hookMinimap()
	if not Minimap or not hooksecurefunc then return end
	-- Re-hide it right away if another addon shows it while we have it hidden.
	hooksecurefunc(Minimap, "Show", function(m)
		if minimapBusy or not minimapHiddenByUs or not canTouch(m) then return end
		minimapBusy = true
		pcall(m.Hide, m)
		minimapBusy = false
	end)
end

local function worldTextOff()
	if DB.hideNames then cvarsOff(NAME_CVARS) end
	if DB.hideOutline then cvarsOff(OUTLINE_CVARS) end
	if DB.hideDamage then cvarsOff(DAMAGE_CVARS) end
end

local function worldTextBack()
	cvarsBack(NAME_CVARS)
	cvarsBack(OUTLINE_CVARS)
	cvarsBack(DAMAGE_CVARS)
end

local function hideGameText()
	state.cvarsHidden = true
	worldTextOff()
	hideMinimap()
	-- Nameplates on a later frame: removing every plate is the most expensive part.
	if DB.hideNameplates then
		C_Timer.After(0.1, function()
			if state.cvarsHidden and DB.hideNameplates and not InCombatLockdown() then cvarsOff(PLATE_CVARS) end
		end)
	end
end

local function showGameText()
	worldTextBack()
	cvarsBack(PLATE_CVARS)
	showMinimap()
	state.cvarsHidden = false
end

local function restoreAllCVars()
	for name, value in pairs(DB.restore) do
		pcall(setCVar, name, value)
	end
	wipe(DB.restore)
	state.cvarsHidden = false
end

---------------------------------------------------------------------------
-- Sharing the UI with DynamicCam
---------------------------------------------------------------------------
-- DynamicCam can fade the UI in a situation (at a mailbox, on a mount). While it does, it keeps its opacity in
-- UIParent.ludius_intendedUIParentAlpha, and a hook of its own sets that back whenever anyone else changes it.
-- Afterwards it returns the UI to UIParent.ludius_alphaBeforeFadeOut. Its other addons do the same.
-- We share the UI with it: the lower of the two opacities wins, and when it is done the UI returns to ours.
local ludius = { mine = nil, theirs = nil } -- what we last wrote to its opacity, and its own one
local function theirAlpha()
	local hold = UIParent.ludius_intendedUIParentAlpha
	if type(hold) ~= "number" then
		ludius.mine, ludius.theirs = nil, nil
		return nil
	end
	if hold ~= ludius.mine then ludius.theirs = hold end
	return ludius.theirs or hold
end

-- The opacity UIParent ends up with when we want a.
local function shared(a)
	local theirs = theirAlpha()
	return theirs and math.min(a, theirs) or a
end

---------------------------------------------------------------------------
-- 3D models ignore their parent's alpha, so they are faded directly with SetModelAlpha.
---------------------------------------------------------------------------
local MODEL_TYPES = { Model = true, PlayerModel = true, DressUpModel = true, CinematicModel = true, TabardModel = true }
local models = {}                                  -- every model found under UIParent
local baseAlpha = setmetatable({}, { __mode = "k" }) -- model -> its alpha before we changed it
local lastScan = -100

local function underUIParent(f)
	for _ = 1, 25 do
		local p = ask(f, "GetParent")
		if type(p) ~= "table" then return false end
		if p == UIParent then return true end
		f = p
	end
	return false
end

---------------------------------------------------------------------------
-- Parts that ignore UIParent's alpha: frames like the vehicle leave button, and textures and text like Everchat's
-- chat tabs. Each is faded on its own. Once the HUD is fully hidden it is made to follow UIParent's alpha instead,
-- because an alpha animation (Everchat's unread glow) overrides any alpha we set, and it gets its own setting back
-- as the HUD returns.
---------------------------------------------------------------------------
local weak = { __mode = "k" }
local loners = setmetatable({}, weak)       -- every part under UIParent seen ignoring its alpha
local said = setmetatable({}, weak)         -- part -> what its addon last gave SetIgnoreParentAlpha
local lonerBase = setmetatable({}, weak)    -- part -> its own alpha, while we write one
local lonerWritten = setmetatable({}, weak) -- part -> what we last wrote
local rejoined = setmetatable({}, weak)     -- parts we made follow UIParent's alpha while the HUD is fully hidden
local stuck = setmetatable({}, weak)        -- parts never made to follow it, see fadePart

local function addPart(o)
	if loners[o] then return end
	loners[o] = true
	-- A tooltip is closed while the HUD is hidden instead, see closeTooltip.
	if o == GameTooltip or ask(o, "GetObjectType") == "GameTooltip" then stuck[o] = true end
end

-- Since 12.0 the game can answer with a secret once an addon has set it, so what the addon told
-- SetIgnoreParentAlpha counts first. nil: can't tell.
local function ignoresUI(o)
	if rejoined[o] then return true end -- our change, not its addon's
	if said[o] ~= nil then return said[o] end
	return ask(o, "IsIgnoringParentAlpha")
end

local selfSet = false -- true while we change a part's setting ourselves, so the hook below skips it
local function setIgnore(o, on)
	selfSet = true
	local ok = pcall(o.SetIgnoreParentAlpha, o, on)
	selfSet = false
	return ok
end

local settingPart = false -- true while we set a part's alpha, so its SetAlpha hook skips our own writes
local function writeAlpha(o, a)
	settingPart = true
	local ok = pcall(o.SetAlpha, o, a)
	settingPart = false
	return ok
end

-- A protected part can't be changed in combat: it stays with the UI's opacity until combat ends.
local function giveBack(o)
	if rejoined[o] and canTouch(o) then
		rejoined[o] = nil
		setIgnore(o, true)
	end
end

local function restorePart(o)
	giveBack(o)
	local base = lonerBase[o]
	if base == nil then return end
	local cur = ask(o, "GetAlpha")
	-- If its addon changed it since our last write, that is its alpha now.
	if not (type(cur) == "number" and lonerWritten[o] and math.abs(cur - lonerWritten[o]) > 0.01) then
		writeAlpha(o, base)
	end
	lonerBase[o], lonerWritten[o] = nil, nil
end

-- An addon setting a part's alpha while the HUD is faded (Everchat does on every step of its chat's own fade) would
-- show it until our next pass, so it blinks. Take that as the part's own alpha and fade it at once.
local alphaHooked = setmetatable({}, weak)
local function partAlphaSet(o, a)
	if settingPart or lonerBase[o] == nil then return end
	a = readable(a)
	if type(a) ~= "number" then return end
	lonerBase[o] = a
	local fa = ns.elements.LevelFor(o) or state.current
	if fa < 0.999 and writeAlpha(o, a * fa) then lonerWritten[o] = a * fa end
end

local function hookPartAlpha(o)
	if alphaHooked[o] or not hooksecurefunc or ask(o, "IsProtected") then return end
	alphaHooked[o] = true
	pcall(hooksecurefunc, o, "SetAlpha", function(p, a) pcall(partAlphaSet, p, a) end)
end

-- a: the UI's opacity. A part inside an element shown apart from the HUD (Elements.lua) follows that element instead.
local function fadePart(o, a)
	local el = ns.elements
	if el.Owns(o) then return end -- an element we lifted out of the fade ourselves
	local ignores = ignoresUI(o)
	if ignores == nil then return end -- a secret answer: guessing wrong could leave it invisible
	if not ignores then -- it follows the UI's opacity again, by its addon's choice
		restorePart(o)
		loners[o] = nil
		return
	end
	said[o] = true -- the game may answer with a secret once we have changed it ourselves
	local fa = el.LevelFor(o) or a
	if fa >= 0.999 then
		restorePart(o)
		return
	end
	if rejoined[o] then
		if fa < 0.01 then return end -- still fully hidden
		giveBack(o)
	end
	local cur = ask(o, "GetAlpha")
	-- Its addon changed it since our last write: use that as its own alpha from now on.
	if type(cur) == "number" and (lonerBase[o] == nil or math.abs(cur - (lonerWritten[o] or -1)) > 0.01) then
		lonerBase[o] = cur
	end
	-- Only fade it if we know what to put back afterwards.
	if lonerBase[o] then
		hookPartAlpha(o)
		local want = lonerBase[o] * fa
		if cur == want or writeAlpha(o, want) then lonerWritten[o] = want end
	end
	if fa < 0.01 and not stuck[o] and canTouch(o) and setIgnore(o, false) then
		if ask(o, "IsIgnoringParentAlpha") == true then
			stuck[o] = true -- its addon puts it straight back: only its alpha is faded from now on
		else
			rejoined[o] = true
		end
	end
end

local walking = false -- true while applyLoners goes through the parts
local function walk(a)
	for o in pairs(loners) do fadePart(o, a) end
end

local function applyLoners(a)
	walking = true
	pcall(walk, a)
	walking = false
end

local pending, pendingQueued = {}, false
local function settle()
	pendingQueued = false
	local list = pending
	pending = {}
	for o in pairs(list) do
		if underUIParent(o) then
			addPart(o)
			if state.current < 0.999 then fadePart(o, state.current) end
		end
	end
end

-- An addon taking a part out of the UI's fade, or putting it back, with SetIgnoreParentAlpha.
local function ignoreSet(o, on)
	if selfSet or type(o) ~= "table" or MODEL_TYPES[ask(o, "GetObjectType") or ""] then return end -- see fadeModel
	if issecretvalue and issecretvalue(on) then
		said[o] = nil
		return
	end
	said[o] = on and true or false
	rejoined[o] = nil -- set by its addon now, not by us
	if not loners[o] then
		if not on then return end
		-- Looked at again once this frame's code has run too, since addons often place a new part right after.
		if walking or not underUIParent(o) then
			pending[o] = true
			if not pendingQueued then
				pendingQueued = true
				C_Timer.After(0, settle)
			end
			return
		end
		addPart(o)
	end
	if state.current < 0.999 and not walking then fadePart(o, state.current) end
end

-- Each kind of frame, texture and text shares one table of methods, so a hook there sees every part an addon takes
-- out of the UI's fade the moment it does (the scans only see frames, and only every so often). Hooked as this
-- file loads, before other addons build their UI at login.
local PART_KINDS = { "Frame", "Button", "CheckButton", "StatusBar", "Slider", "EditBox", "ScrollFrame", "Cooldown",
	"MessageFrame", "ScrollingMessageFrame", "SimpleHTML", "ColorSelect", "GameTooltip" }
local function hookParts()
	if not (hooksecurefunc and CreateFrame) then return end
	local ok, probe = pcall(CreateFrame, "Frame")
	if not (ok and type(probe) == "table") then return end
	pcall(probe.Hide, probe)
	local samples = { probe }
	for _, kind in ipairs(PART_KINDS) do
		local made, f = pcall(CreateFrame, kind, nil, probe)
		if made then samples[#samples + 1] = f end
	end
	for _, make in ipairs({ "CreateTexture", "CreateFontString", "CreateLine" }) do
		local made, r = pcall(probe[make], probe)
		if made then samples[#samples + 1] = r end
	end
	local hooked = {}
	for _, o in ipairs(samples) do
		local mt = type(o) == "table" and getmetatable(o)
		local methods = type(mt) == "table" and mt.__index
		if type(methods) == "table" and not hooked[methods] and type(methods.SetIgnoreParentAlpha) == "function" then
			hooked[methods] = true
			pcall(hooksecurefunc, methods, "SetIgnoreParentAlpha", function(p, on) pcall(ignoreSet, p, on) end)
		end
	end
end
hookParts()

local function sortFrame(f, ms)
	local kind = ask(f, "GetObjectType")
	if kind and MODEL_TYPES[kind] and f.SetModelAlpha then
		if underUIParent(f) then ms[#ms + 1] = f end
	elseif not loners[f] and ask(f, "IsIgnoringParentAlpha") == true and underUIParent(f) then
		-- A secret answer is left alone: guessing wrong could leave the frame invisible.
		addPart(f)
	end
end

-- Textures and text are only looked at in the login scan, as there are many more of them than frames. Later ones are
-- caught by the SetIgnoreParentAlpha hook. rawequal keeps a secret answer out, without the cost of ask().
local function noteParts(...)
	for i = 1, select("#", ...) do
		local r = select(i, ...)
		if rawequal(r:IsIgnoringParentAlpha(), true) and not loners[r] and underUIParent(r) then addPart(r) end
	end
end
local function sortRegions(f) noteParts(f:GetRegions()) end

-- Listed by name as a fallback; setting alpha on a normal child frame is harmless.
local function addNamedLoners()
	for _, name in ipairs({ "MainMenuBarVehicleLeaveButton" }) do
		local b = _G[name]
		if type(b) == "table" and b.SetAlpha then addPart(b) end
	end
end

-- Full scan, only at login while the loading screen hides the cost.
local function scanModels()
	if not EnumerateFrames then return end
	lastScan = now()
	local ms = {}
	local f = EnumerateFrames()
	while f do
		pcall(sortFrame, f, ms)
		pcall(sortRegions, f)
		f = EnumerateFrames(f)
	end
	addNamedLoners()
	models = ms
end

-- After login, rescan in small batches in the background (a full scan at hide time hitches). Target and focus
-- changes ask for an early pass, since some addons create portraits on first use.
local SCAN_BATCH, SCAN_EVERY = 300, 15
local scan = {}
local function scanSoon()
	if lastScan > now() - SCAN_EVERY + 1 then lastScan = now() - SCAN_EVERY + 1 end
end
local function scanStep()
	if not EnumerateFrames then return end
	if not scan.next then
		if now() - lastScan < SCAN_EVERY then return end
		local ok, first = pcall(EnumerateFrames)
		if not (ok and first) then lastScan = now() return end
		scan.next, scan.models = first, {}
	end
	local f = scan.next
	for _ = 1, SCAN_BATCH do
		pcall(sortFrame, f, scan.models)
		local ok, nxt = pcall(EnumerateFrames, f)
		f = ok and nxt or nil
		if not f then break end
	end
	scan.next = f
	if not f then
		addNamedLoners()
		models = scan.models
		scan.models = nil
		lastScan = now()
	end
end

-- For /hudfade what: the frame under the mouse and how it relates to UIParent.
function HUDFade.DescribeMouseFrame()
	local f
	if GetMouseFoci then f = (GetMouseFoci() or {})[1] elseif GetMouseFocus then f = GetMouseFocus() end
	if not f then return "nothing (the 3D world)" end
	local chain, x = {}, f
	for _ = 1, 8 do
		if type(x) ~= "table" then break end
		local name = ask(x, "GetName")
		chain[#chain + 1] = tostring(name or ask(x, "GetObjectType") or "?")
		if x == UIParent then break end
		x = ask(x, "GetParent")
	end
	local ign = ignoresUI(f)
	local row = ns.elements.RowFor(f)
	local apart = ign == true and not ns.elements.Owns(f)
	return table.concat(chain, " < ") .. (apart and " (ignores the UI's opacity)" or "")
		.. (row and (", part of " .. row.label .. " on the Elements page") or "")
end

local settingModel = false -- true while we set a model's alpha, so the SetModelAlpha hook skips our own writes
local function setModelAlpha(m, a)
	settingModel = true
	pcall(m.SetModelAlpha, m, a)
	settingModel = false
end

-- A model inside an element shown apart from the HUD (Elements.lua) follows that element instead.
local function fadeModel(m, a)
	a = ns.elements.LevelFor(m) or a
	if a >= 0.999 then
		local base = baseAlpha[m]
		if base then
			setModelAlpha(m, base)
			baseAlpha[m] = nil
		end
	else
		-- Hidden models too, so one that appears while the HUD is hidden is already faded.
		if baseAlpha[m] == nil then
			local own = ask(m, "GetModelAlpha")
			baseAlpha[m] = type(own) == "number" and own or 1
		end
		setModelAlpha(m, baseAlpha[m] * a)
	end
end

-- An addon that sets its portrait's alpha while the HUD is faded (ElvUI does whenever its unit frame's alpha
-- changes) would show it until our next pass, so it blinks. Take that as the model's own alpha and fade it at once.
local modelLevel = 1 -- the opacity models were last faded to
local function modelAlphaSet(m, a)
	if settingModel or baseAlpha[m] == nil then return end
	local lv = ns.elements.LevelFor(m) or modelLevel
	if lv >= 0.999 then return end
	a = readable(a)
	if type(a) ~= "number" then return end
	baseAlpha[m] = a
	fadeModel(m, modelLevel)
end

-- Models caught by hookModels, on top of the ones the scans found.
local seenModels = setmetatable({}, { __mode = "k" })

-- Models follow the UI's opacity, DynamicCam's dim included: the game doesn't apply it to them, so a portrait
-- would stay solid while the rest of the UI is dimmed.
local function fadeModelsTo(a)
	modelLevel = a
	for _, m in ipairs(models) do fadeModel(m, a) end
	for m in pairs(seenModels) do fadeModel(m, a) end
end

local function syncModels()
	local a = shared(state.current)
	if math.abs(a - modelLevel) > 0.001 then fadeModelsTo(a) end
end

local function applyModels(a)
	applyLoners(a)
	fadeModelsTo(shared(a))
end

-- The background scan can take a while in a big UI, and a portrait created on first use (EllesmereUI's target
-- portrait) would stay solid until it got there. Every model gets SetUnit or similar before it draws anything,
-- so hooking those methods catches new models right away.
local function noteModel(m)
	if seenModels[m] or not underUIParent(m) then return end
	seenModels[m] = true
	if modelLevel < 0.999 then fadeModel(m, modelLevel) end
end

local function hookModels()
	if not hooksecurefunc then return end
	local hooked = {}
	for kind in pairs(MODEL_TYPES) do
		local ok, f = pcall(CreateFrame, kind)
		local mt = ok and type(f) == "table" and getmetatable(f)
		local methods = type(mt) == "table" and mt.__index
		if type(methods) == "table" and not hooked[methods] then
			hooked[methods] = true
			for _, name in ipairs({ "SetUnit", "SetDisplayInfo", "SetCreature", "SetModel" }) do
				if type(methods[name]) == "function" then
					pcall(hooksecurefunc, methods, name, function(m) pcall(noteModel, m) end)
				end
			end
			if type(methods.SetModelAlpha) == "function" then
				pcall(hooksecurefunc, methods, "SetModelAlpha", function(m, a) pcall(modelAlphaSet, m, a) end)
			end
		end
		if ok and type(f) == "table" then pcall(f.Hide, f) end
	end
end

---------------------------------------------------------------------------
-- Nameplates (EllesmereUI's names too) sit outside UIParent, so its fade misses them. They follow the fade
-- until the nameplate CVars switch them off at its end. In combat those CVars are locked, so the plates stay
-- on and just stay faded out while the HUD is hidden.
-- The game sets each nameplate's own opacity every frame (distance fade), so the frames inside it are faded.
---------------------------------------------------------------------------
local plates = {} -- unit -> nameplate
local platesFaded = setmetatable({}, { __mode = "k" }) -- nameplate -> { frame inside it -> its own opacity }

-- 1 with the HUD fully shown, 0 at the hidden opacity, so they are gone right when the fade ends.
local function plateAlpha(a)
	if not DB.hideNameplates then return 1 end
	-- A fight alone is showing the HUD (or part of it): the nameplates follow their In combat box.
	if state.combatShow then return ns.elements.InCombat("nameplates") and 1 or 0 end
	local low = DB.hiddenAlpha or 0
	if a >= 0.999 or low >= 0.999 then return 1 end
	return math.max(0, math.min(1, (a - low) / (1 - low)))
end

-- Nameplates and their frames are pooled: whatever we faded goes back to its own opacity before reuse.
local function unfadePlate(p)
	local kids = platesFaded[p]
	if not kids then return end
	platesFaded[p] = nil
	for kid, own in pairs(kids) do pcall(kid.SetAlpha, kid, own) end
end

local function fadeKids(p, a, ok, ...)
	if not ok then return end
	local kids = platesFaded[p]
	for i = 1, select("#", ...) do
		local kid = select(i, ...)
		local own = kids and kids[kid]
		if own == nil and type(kid) == "table" and not ask(kid, "IsForbidden") then
			own = ask(kid, "GetAlpha")
			if type(own) ~= "number" then own = 1 end
			if not kids then
				kids = {}
				platesFaded[p] = kids
			end
			kids[kid] = own
		end
		if own ~= nil then pcall(kid.SetAlpha, kid, own * a) end
	end
end

local function fadePlate(p, a)
	if a >= 0.999 then
		unfadePlate(p)
	elseif not ask(p, "IsForbidden") then
		-- New frames (an addon's plate built after ours saw the unit) are picked up on the next step.
		fadeKids(p, a, pcall(p.GetChildren, p))
	end
end

local function applyPlates(a)
	local pa = plateAlpha(a)
	for _, p in pairs(plates) do fadePlate(p, pa) end
end

local function plateAdded(unit)
	local ok, p = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	if not (ok and type(p) == "table") then return end
	plates[unit] = p
	local a = plateAlpha(state.current)
	fadePlate(p, a)
	if a < 0.999 then
		-- Other addons build their part of the plate on the same event, maybe after us.
		C_Timer.After(0, function()
			if plates[unit] == p then fadePlate(p, plateAlpha(state.current)) end
		end)
	end
end

local function plateRemoved(unit)
	local p = plates[unit]
	plates[unit] = nil
	if p then fadePlate(p, 1) end
end

---------------------------------------------------------------------------
-- The fade
---------------------------------------------------------------------------
local writing = false
local function setUIAlpha(a)
	if theirAlpha() then
		a = shared(a)
		ludius.mine = a
		UIParent.ludius_intendedUIParentAlpha = a -- so its hook keeps ours instead of undoing it
	end
	writing = true
	local ok, err = pcall(UIParent.SetAlpha, UIParent, a)
	writing = false
	return ok, err
end

-- Where DynamicCam returns the UI when its situation ends: what we want now, not what it saw when it started.
local function handBack(a)
	if type(UIParent.ludius_alphaBeforeFadeOut) == "number" then UIParent.ludius_alphaBeforeFadeOut = a end
end

-- Another addon raising the UI above ours while we fade or hide it: put ours back at once, before it can show.
local function guardUIAlpha()
	if writing or not DB then return end
	local a = ask(UIParent, "GetAlpha")
	if type(a) == "number" and a > shared(state.current) + 0.01 then setUIAlpha(state.current) end
	syncModels()
end

-- A tooltip that ignores the UI's opacity (DynamicCam's Keep Tooltip makes it) would show over a hidden HUD, and the
-- game's own fade-out after you hover something outruns our fade. Keep it closed while the HUD is fully hidden.
local function closeTooltip(tip)
	if ns.elements.KeepsTooltip(tip) then return end -- over an element shown apart from the HUD
	if shared(state.current) < 0.01 and ask(tip, "IsShown") and ignoresUI(tip) == true then
		pcall(tip.Hide, tip)
	end
end

local applyFailed = false
local function apply(a)
	state.current = a
	local ok, err = setUIAlpha(a)
	if not ok and not applyFailed then
		applyFailed = true
		say("the game refused to change the UI's opacity (" .. tostring(err) .. ").")
	end
	applyModels(a)
	applyPlates(a)
end

local driver = CreateFrame("Frame")
driver:Hide()
driver:SetScript("OnUpdate", function(self, elapsed)
	local cur, tgt = state.current, state.target
	local span = math.max(1 - (DB.hiddenAlpha or 0), 0.01)
	if tgt < cur then
		local secs = math.max(DB.fadeOut, 0.01)
		cur = math.max(tgt, cur - elapsed * span / secs)
	else
		local secs = math.max(DB.fadeIn, 0.01)
		cur = math.min(tgt, cur + elapsed * span / secs)
	end
	apply(cur)
	if cur == tgt then
		self:Hide()
		if state.textPending and tgt < 0.999 then
			state.textPending = false
			hideGameText()
		end
	end
end)

local function setTarget(a, instant)
	if a < state.target and a < 0.999 and not state.cvarsHidden then
		-- Starting to hide. CVars and the minimap change once the fade ends: doing it on the first frame hitches.
		state.textPending = true
	elseif a >= 0.999 then
		state.textPending = false
		if state.cvarsHidden then showGameText() end
	end
	state.target = a
	-- Elements that stay are lifted out before the fade starts, so they never dip.
	ns.elements.Decide(a, state.combatShow, instant, state.shot)
	if instant then
		apply(a)
		driver:Hide()
	elseif state.current ~= a then
		driver:Show()
	end
	if state.textPending and a < 0.999 and (instant or state.current == a) then
		state.textPending = false
		hideGameText()
	end
end

---------------------------------------------------------------------------
-- Reasons to show the HUD
---------------------------------------------------------------------------
local WINDOWS = {
	"GameMenuFrame", "SettingsPanel", "InterfaceOptionsFrame", "VideoOptionsFrame", "WorldMapFrame",
	"CharacterFrame", "SpellBookFrame", "PlayerSpellsFrame", "PlayerTalentFrame", "TalentFrame", "ClassTalentFrame",
	"QuestFrame", "QuestLogFrame", "GossipFrame", "MerchantFrame", "MailFrame", "OpenMailFrame", "LootFrame",
	"TradeFrame", "AuctionHouseFrame", "AuctionFrame", "BankFrame", "GuildBankFrame", "ClassTrainerFrame",
	"FriendsFrame", "PVEFrame", "CollectionsJournal", "EncounterJournal", "AchievementFrame", "ProfessionsFrame",
	"TradeSkillFrame", "MacroFrame", "KeyBindingFrame", "ReadyCheckFrame", "LFGDungeonReadyPopup", "TaxiFrame",
	"FlightMapFrame", "ItemTextFrame", "BarberShopFrame", "SocialUIFrame",
	"StaticPopup1", "StaticPopup2", "StaticPopup3", "StaticPopup4",
	"ContainerFrameCombinedBags", "ContainerFrame1", "ContainerFrame2", "ContainerFrame3", "ContainerFrame4",
	"ContainerFrame5", "ContainerFrame6",
	-- EllesmereUI
	"EUI_MainBagFrame", "EUI_BagsWindowFrame", "EUI_ReagentBagFrame",
	-- Immersion's quest and gossip window, which ignores the UI's opacity
	"ImmersionFrame",
}

-- Addons add helper frames to the window lists to hook Escape. One outside the UI (no parent) that takes no room
-- on screen is not a window, even when it stays shown, like WIM's for its whisper windows (chat, not windows).
local function helper(f)
	if ask(f, "GetParent") ~= nil then return false end
	return ask(f, "GetWidth") == 0 or ask(f, "GetHeight") == 0
end

local function shown(name)
	local f = _G[name]
	if type(f) ~= "table" then return false end
	if f.which == "DEATH" then return false end -- the Release Spirit popup, see softReasons
	if ask(f, "IsVisible") ~= true or helper(f) then return false end
	-- Escape asks IsShown, which an addon can replace to say whether its frame counts as open.
	if type(rawget(f, "IsShown")) == "function" then return ask(f, "IsShown") and true or false end
	return true
end

-- Edit Mode or a UI addon's own mode for moving frames: returns which one is open, or nil.
local LAYOUT_MODES = {
	["Edit Mode"] = true, ["EllesmereUI unlock mode"] = true, ["ElvUI movers"] = true,
	["Bartender4 unlocked"] = true, ["Dominos unlocked"] = true,
}

local function arranging()
	if EditModeManagerFrame and ask(EditModeManagerFrame, "IsShown") == true then return "Edit Mode" end
	local eui = _G.EllesmereUI
	if type(eui) == "table" and type(eui.IsUnlockModeActive) == "function" then
		local ok, on = pcall(eui.IsUnlockModeActive, eui)
		if ok and readable(on) == true then return "EllesmereUI unlock mode" end
	end
	local elv = type(_G.ElvUI) == "table" and _G.ElvUI[1] -- ElvUI is { E, L, V, P, G }
	if type(elv) == "table" and elv.ConfigurationMode == true then return "ElvUI movers" end
	local bt = _G.Bartender4
	if type(bt) == "table" and bt.Locked == false then return "Bartender4 unlocked" end
	local dom = _G.Dominos
	if type(dom) == "table" and type(dom.Locked) == "function" then
		local ok, locked = pcall(dom.Locked, dom)
		if ok and locked == false then return "Dominos unlocked" end
	end
	return nil
end

-- Returns what is open (for /hudfade why), or nil. Layout modes count as open windows.
local function windowOpen()
	if GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus() then return "typing" end
	if GetCursorInfo and GetCursorInfo() then return "holding something on the cursor" end
	local layout = arranging()
	if layout then return layout end
	for _, name in ipairs(WINDOWS) do
		if shown(name) then return name end
	end
	if UISpecialFrames then -- every window that closes with Escape, including other addons'
		for _, name in ipairs(UISpecialFrames) do
			if shown(name) then return name end
		end
	end
	if UIPanelWindows then -- every window the game places itself, including ones newer than the list above
		for name in pairs(UIPanelWindows) do
			if type(name) == "string" and shown(name) then return name end
		end
	end
	return nil
end

-- Away: after awayMinutes with no input the HUD hides even over open windows and with idle hiding set to Never,
-- so a window left open while AFK can't keep it on screen for hours. Combat still shows it.
local function isAway(t)
	local minutes = tonumber(DB.awayMinutes) or 10
	return minutes > 0 and (t - state.lastInput) >= minutes * 60
end

-- Reasons that show the HUD even while idle. window: what windowOpen() returned this tick, if known.
local function urgentReasons(out, window)
	if state.peek then out.peek = true end
	if DB.showCombat and state.inCombat then out.combat = true end
	if DB.showWindows and not isAway(now()) then
		local w = window
		if w == nil then w = windowOpen() end
		if w then out.window = w end
	end
end

-- Reasons that show the HUD only while not idle. Death counts as input once (PLAYER_DEAD), so lying dead while
-- AFK still hides the HUD after the idle time. That is also why the Release Spirit popup is not a window.
-- After the hide key, a target or a cast leaves it hidden: you hid it on purpose, often to frame a shot.
local function softReasons(out)
	if DB.showDead and is(UnitIsDead, "player") then out.dead = true end
	if state.hudOff then return end
	if DB.showTarget and is(UnitExists, "target") then out.target = true end
	if DB.showCasting and state.casting then out.casting = true end
end

local reasons = {}
local function currentReasons(idle, window)
	wipe(reasons)
	urgentReasons(reasons, window)
	if not idle then softReasons(reasons) end
	-- A reason that was active when the user hid the HUD stays ignored until it ends.
	for r in pairs(state.suppressed) do
		if not reasons[r] then state.suppressed[r] = nil else reasons[r] = nil end
	end
	return reasons
end

local function isIdle(t)
	return (DB.idleSeconds > 0 and (t - state.lastInput) >= DB.idleSeconds) or isAway(t)
end

-- Typing counts as input; an edit box left open without typing does not.
local function typing(t)
	local box = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
	if not box then
		state.typingIn, state.typed = nil, nil
		return
	end
	local text = ask(box, "GetText")
	if box ~= state.typingIn or text ~= state.typed then state.lastInput = t end
	state.typingIn, state.typed = box, text
end

-- Immersion can hide the rest of the UI while you talk (its "Hide interface" option), fading UIParent out over
-- 0.2 s. Showing the HUD at once, while that fade still runs, leaves the last word to Immersion.
local function hidesUI(window)
	local setup = window == "ImmersionFrame" and _G.ImmersionSetup
	return type(setup) == "table" and setup.hideui == true
end

-- Only a fight among the reasons to show the HUD.
local function onlyCombat(r)
	for k in pairs(r) do
		if k ~= "combat" then return false end
	end
	return r.combat == true
end

local syncPan -- Camera pan, below

local function update(instant)
	if not DB then return end
	local t = now()
	if state.shot then
		state.combatShow = false
		setTarget(0, true)
		syncPan(t)
		return
	end
	if not DB.enabled then
		state.combatShow = false
		if state.target < 0.999 or state.current < 0.999 or state.cvarsHidden then setTarget(1, true) end
		handBack(1)
		syncPan(t)
		return
	end
	if DB.showWindows then typing(t) end
	-- Opening a window counts as input, like typing, so the HUD stays for the idle time after it closes.
	-- Not while away, so a popup that arrives then (an invite) can't wake it.
	local window = DB.showWindows and not isAway(t) and windowOpen() or false
	if window and window ~= state.window then state.lastInput = t end
	state.window = window
	local idle = isIdle(t)
	local base = not state.hudOff and not idle
	local active = currentReasons(idle, window)
	local reason = next(active) ~= nil
	if reason then
		state.lastWanted = t
		state.combatOnly = onlyCombat(active)
	end
	-- Short grace after a reason ends so the HUD doesn't blink between pulls. Idle and the hide key act at once.
	local show = base or reason or (not idle and (t - state.lastWanted) < GRACE)
	-- A fight alone: if some elements are unticked for combat, only the ticked ones come back (Elements.lua).
	state.combatShow = show and not base and state.combatOnly or false
	if state.combatShow and ns.elements.PartialCombat() then show = false end
	if show and state.target < 0.999 and hidesUI(window) then instant = true end
	setTarget(show and 1 or DB.hiddenAlpha, instant)
	handBack(state.target)
	-- While hidden: reapply our alpha if something changed it, and fade models that just appeared.
	if state.target < 0.999 and not driver:IsShown() then
		local a = ask(UIParent, "GetAlpha")
		if type(a) == "number" and math.abs(a - shared(state.target)) > 0.01 then
			apply(state.target)
		else
			applyModels(state.current)
			applyPlates(state.current) -- plates that got new parts or were reset by their addon
		end
		if GameTooltip then closeTooltip(GameTooltip) end
	elseif not driver:IsShown() then
		syncModels() -- DynamicCam's dim starting or ending
		applyPlates(state.current) -- nameplates kept hidden in a fight, or back after it
	end
	syncPan(t)
end
HUDFade.Update = update

-- Presets for what else hides in the game world. The active one is derived from the settings, so a change by
-- hand shows as Custom.
local PRESETS = {
	{
		name = "Everything",
		values = { hideNames = true, hideNameplates = true, hideOutline = true, hideDamage = true },
	},
	{
		-- Same as the game's Hide UI (Alt+Z): world names, damage numbers and the target circle stay.
		name = "Blizzard",
		values = { hideNames = false, hideNameplates = true, hideOutline = false, hideDamage = false },
	},
}
HUDFade.PRESETS = PRESETS

function HUDFade.CurrentPreset()
	for i, p in ipairs(PRESETS) do
		local same = true
		for k, v in pairs(p.values) do
			if (DB[k] and true or false) ~= v then same = false break end
		end
		if same then return i end
	end
	return nil
end

function HUDFade.ApplyPreset(i)
	local p = PRESETS[i]
	if not p then return end
	for k, v in pairs(p.values) do DB[k] = v end
	update()
end

-- /hudfade why: returns the lines to print (the first one goes after the "HUD Fade:" prefix).
local REASON_ORDER = { "peek", "combat", "dead", "window", "target", "casting" }
local REASON_TEXT = {
	peek = "Peek key held", combat = "Combat", dead = "Death",
	target = "Target", casting = "Casting",
}

local function windowText(v)
	if v == "typing" then return "Typing" end
	if v == "holding something on the cursor" then return "Holding something on the cursor" end
	if LAYOUT_MODES[v] then return v end
	return "Window open (" .. tostring(v) .. ")"
end

local function listLines(lines, label, items)
	if #items == 1 then
		lines[#lines + 1] = label .. " " .. items[1]
	else
		lines[#lines + 1] = label
		for _, item in ipairs(items) do lines[#lines + 1] = "   - " .. item end
	end
end

function HUDFade.Explain(skipTyping)
	if not DB.enabled then
		return { "|cffff4040Disabled|r", "The HUD stays visible while HUD Fade is off. Turn it on with /hudfade on." }
	end
	local lines = { "|cff40ff40Enabled|r" }
	local t = now()
	local idle = isIdle(t)
	local idleFor = math.max(0, math.floor(t - state.lastInput))

	if state.target < 0.999 then
		local why = {}
		if state.hudOff then why[#why + 1] = "You hid it" end
		if isAway(t) then
			why[#why + 1] = string.format("Away for %d min (open windows no longer keep it visible)",
				math.floor(idleFor / 60))
		elseif idle then
			why[#why + 1] = string.format("Idle for %ds", idleFor)
		end
		if state.shot then why[#why + 1] = "Taking a screenshot" end
		if #why == 0 then why[1] = "Something just ended, so it is hiding again" end
		listLines(lines, "HUD hidden due to:", why)
		if state.combatShow then
			lines[#lines + 1] = "In combat: only the elements ticked under In combat (/hudfade elements) come back."
		end
		local apart = ns.elements.Describe()
		if #apart > 0 then listLines(lines, "Shown anyway:", apart) end
		return lines
	end

	local causes = {}
	local active = currentReasons(idle)
	for _, k in ipairs(REASON_ORDER) do
		local v = active[k]
		if v and k == "window" then
			if not (skipTyping and v == "typing") then causes[#causes + 1] = windowText(v) end
		elseif v then
			causes[#causes + 1] = REASON_TEXT[k]
		end
	end
	if not state.hudOff and not idle then
		if DB.idleSeconds <= 0 then
			causes[#causes + 1] = "Hide when idle is set to Never"
		else
			local detail = string.format("%d/%gs", idleFor, DB.idleSeconds)
			local keysHeld = {}
			for k in pairs(held) do keysHeld[#keysHeld + 1] = k end
			if #keysHeld > 0 then
				detail = detail .. ", holding " .. table.concat(keysHeld, " ")
			elseif state.moving and DB.activeAutorun then
				detail = detail .. ", auto-running counts as active"
			end
			causes[#causes + 1] = "Not enough time idling (" .. detail .. ")"
		end
	end
	if #causes == 0 then causes[1] = "Something just ended, it hides in a moment" end
	listLines(lines, "HUD visible due to:", causes)
	local theirs = theirAlpha()
	if theirs and theirs < 0.999 then
		lines[#lines + 1] = string.format("DynamicCam or a similar addon dims it to %d%% for now.",
			math.floor(theirs * 100 + 0.5))
	end
	return lines
end

---------------------------------------------------------------------------
-- Camera pan: once you are idle or away (panWhen), the camera turns slowly around your character while the HUD is
-- hidden, so the game world doesn't sit still on screen either. It is the game's own camera turn, the one AFK screens
-- use. Any key, click, mouse or controller movement stops it at once, and it waits that time again before turning.
-- Started by hand (a key or /hudfade pan) it keeps turning while you play, until stopped the same way.
---------------------------------------------------------------------------
local pan = {
	on = false,
	speed = nil,      -- what we passed to MoveViewRightStart
	manual = false,   -- started by hand
	mine = false,     -- true while we call the camera functions, so our hooks skip our own calls
	touched = 0,      -- last input of any kind, keys and mouse moves the idle timer ignores included
	stoppedAt = nil,  -- when input last stopped the automatic pan
	others = {},      -- "left"/"right" -> true while another addon or a key binding turns the camera that way
}

local function camera(fn, ...)
	if type(fn) ~= "function" then return false end
	pan.mine = true
	local ok = pcall(fn, ...)
	pan.mine = false
	return ok
end

local function stopPan()
	if not pan.on then return end
	pan.on, pan.speed = false, nil
	camera(MoveViewRightStop)
end

local function touched()
	pan.touched = now()
	if pan.manual or not pan.on then return end
	pan.stoppedAt = pan.touched
	stopPan()
end

-- Each direction is one turn at one speed, like a held key: a later start replaces the speed, and any stop ends it.
-- Another addon (DynamicCam's rotation, an AFK screen) or a key binding turning the camera wins until it stops.
local function otherStart(dir)
	if pan.mine then return end
	pan.others[dir] = true
	if not pan.on then return end
	if dir == "right" then pan.on, pan.speed = false, nil else stopPan() end
end

local function otherStop(dir)
	if pan.mine then return end
	pan.others[dir] = nil
	if dir == "right" then pan.on, pan.speed = false, nil end -- that stopped ours too
end

local function hookCamera()
	if not hooksecurefunc then return end
	for dir, names in pairs({ left = { "MoveViewLeftStart", "MoveViewLeftStop" },
		right = { "MoveViewRightStart", "MoveViewRightStop" } }) do
		if type(_G[names[1]]) == "function" then
			-- A start at speed 0 is a stop.
			pcall(hooksecurefunc, names[1], function(speed)
				if speed == 0 then otherStop(dir) else otherStart(dir) end
			end)
		end
		if type(_G[names[2]]) == "function" then
			pcall(hooksecurefunc, names[2], function() otherStop(dir) end)
		end
	end
end

-- ElvUI's AFK screen turns the camera through its own copy of the function, which our hooks don't see.
local function elvuiAFK()
	local E = type(_G.ElvUI) == "table" and _G.ElvUI[1]
	if type(E) ~= "table" or type(E.GetModule) ~= "function" then return false end
	local ok, afk = pcall(E.GetModule, E, "AFK", true)
	return ok and type(afk) == "table" and afk.isAFK == true
end

-- Whether the camera is free for us: no cinematic or vehicle, and nobody else turning it. A pan started by hand
-- keeps turning in a fight; the automatic one waits.
local function cameraFree(inFights)
	if not inFights and (state.inCombat or InCombatLockdown()) then return false end
	if is(UnitInVehicle, "player") then return false end
	if ask(_G.CinematicFrame, "IsShown") or ask(_G.MovieFrame, "IsShown") then return false end
	return next(pan.others) == nil and not elvuiAFK()
end

local IDLE_ENOUGH = { idle = isIdle, away = isAway } -- panWhen -> whether you have been idle long enough

-- How long without any input at all before the automatic pan turns.
local function panDelay()
	local away = (tonumber(DB.awayMinutes) or 10) * 60
	local idle = tonumber(DB.idleSeconds) or 0
	if DB.panWhen == "idle" and idle > 0 then return math.min(idle, away) end
	return away
end

local function wantPan(t)
	if not DB.enabled then return false end
	if pan.manual then return cameraFree(true) end
	local enough = IDLE_ENOUGH[DB.panWhen]
	if not enough or state.target >= 0.999 or not enough(t) then return false end
	return t - pan.touched >= panDelay() and cameraFree(false)
end

-- The game's turn speed is a share of the cameraYawMoveSpeed CVar, in degrees per second.
local function panSpeed()
	local ok, yaw = pcall(getCVar, "cameraYawMoveSpeed")
	yaw = ok and tonumber(yaw) or 180
	if yaw <= 0 then yaw = 180 end
	return 360 / math.max(tonumber(DB.panSeconds) or 180, 10) / yaw
end

syncPan = function(t)
	if not DB.enabled then pan.manual = false end
	if not wantPan(t) then
		stopPan()
		return
	end
	local speed = panSpeed()
	if pan.on and pan.speed == speed then return end
	if camera(MoveViewRightStart, speed) then pan.on, pan.speed = true, speed end
end

-- The Camera pan key and /hudfade pan: start a pan by hand, or stop any pan. Returns true if the camera turns now,
-- false if it stopped, nil if it can't turn. The key press counts as input, and our key listener may see it before
-- the binding runs: then it has just stopped the automatic pan, and the press means stop.
function HUDFade.TogglePan()
	if not DB.enabled then
		say("is turned off. Turn it on in /hudfade options, with your on/off key, or with /hudfade on.")
		return nil
	end
	local t = now()
	if pan.manual or pan.on or pan.stoppedAt == t then
		pan.manual = false
		stopPan()
		return false
	end
	pan.manual = true
	syncPan(t)
	if not pan.on then
		pan.manual = false
		say("can't turn the camera right now: a cinematic or a vehicle, or another addon is turning it.")
		return nil
	end
	return true
end

---------------------------------------------------------------------------
-- Input (for the idle timer)
---------------------------------------------------------------------------
local function input()
	state.lastInput = now()
end

local keys = CreateFrame("Frame")
-- Only movement keys count as input. Other keys act through their effects instead (a target, a cast, a window).
local MOVE_ACTIONS = {
	MOVEFORWARD = true, MOVEBACKWARD = true, STRAFELEFT = true, STRAFERIGHT = true, TURNLEFT = true,
	TURNRIGHT = true, JUMP = true, SITORSTAND = true, MOVEANDSTEER = true, PITCHUP = true, PITCHDOWN = true,
	TOGGLEAUTORUN = true,
}
local function isMoveKey(key)
	if not (key and GetBindingAction) then return false end
	local ok, action = pcall(GetBindingAction, key, true)
	return ok and action and MOVE_ACTIONS[action] or false
end

local function onKey(_, key)
	touched()
	if isMoveKey(key) then
		if key ~= GetBindingKey("TOGGLEAUTORUN") then held[key] = true end
		input()
	end
end
local function onKeyUp(_, key)
	if key then held[key] = nil end
end
local function listenToKeys()
	-- Only listen if keys can propagate to the game, otherwise we would swallow them.
	if keys.SetPropagateKeyboardInput and pcall(keys.SetPropagateKeyboardInput, keys, true) then
		keys:EnableKeyboard(true)
		keys:SetScript("OnKeyDown", onKey)
		keys:SetScript("OnKeyUp", onKeyUp)
		return true
	end
	return false
end

---------------------------------------------------------------------------
-- Mouse (for the idle timer), checked a few times a second
---------------------------------------------------------------------------
local lastX, lastY, dragAt = 0, 0, -1

local function pollMouse()
	local t = now()
	local left = IsMouseButtonDown and IsMouseButtonDown("LeftButton")
	local right = IsMouseButtonDown and IsMouseButtonDown("RightButton")
	local x, y = GetCursorPosition()
	if left or right or (IsMouselooking and IsMouselooking()) then
		-- Mouselook: the cursor jump on release is not real movement. Both buttons means running; turning the
		-- camera only counts with activeCamera.
		lastX, lastY, dragAt = x, y, t
		touched()
		if (left and right) or DB.activeCamera then input() end
	elseif t - dragAt < 0.3 then
		lastX, lastY = x, y
	elseif math.abs(x - lastX) > 2 or math.abs(y - lastY) > 2 then
		lastX, lastY = x, y
		touched()
		-- Always counts while visible; after idle hiding only with mouseWakes (so alt-tabbing back can't wake it).
		if DB.mouseWakes or not isIdle(t) then input() end
	end
	if IsKeyDown then -- drop keys whose release we missed
		for k in pairs(held) do
			local ok, down = pcall(IsKeyDown, k)
			if ok and readable(down) == false then held[k] = nil end
		end
	end
	if state.moving then
		-- Held movement keys count; auto-run, follow and flight paths only with activeAutorun.
		if next(held) or DB.activeAutorun then input() end
	end
end

-- A click is a quick press and release. Holding a button to move the camera is left to pollMouse.
local CLICK_TIME = 0.3
local pressedAt = {}
local function click()
	-- Always counts while visible; after idle hiding only with mouseClicks.
	if DB.mouseClicks or not isIdle(now()) then input() end
end
local function mouseDown(button)
	touched()
	if button == "LeftButton" or button == "RightButton" then
		pressedAt[button] = now()
	else
		click()
	end
end
local function mouseUp(button)
	local t = pressedAt[button]
	pressedAt[button] = nil
	if t and now() - t < CLICK_TIME then click() end
end

---------------------------------------------------------------------------
-- Controllers (for the idle timer): the movement stick counts like a held movement key, and a button bound to a
-- movement action (jump) like that key. The camera stick only counts with activeCamera, like the mouse.
-- Read a few times a second, so no gamepad input is ever taken from the game.
---------------------------------------------------------------------------
local PAD_DEAD = 0.2 -- how far a stick must be pushed to count, out of 1

local function pollPad()
	local pad = C_GamePad
	if not (pad and pad.GetDeviceMappedState and is(pad.IsEnabled)) then return end
	local ok, s = pcall(pad.GetDeviceMappedState)
	if not (ok and type(s) == "table") then return end
	local moved, turned, any = false, false, false
	if type(s.sticks) == "table" and pad.StickIndexToConfigName then
		for i, stick in ipairs(s.sticks) do
			local len = type(stick) == "table" and readable(stick.len)
			if type(len) == "number" and len > PAD_DEAD then
				any = true
				local okName, name = pcall(pad.StickIndexToConfigName, i - 1) -- it counts from 0
				if okName and name == "Movement" then moved = true end
				if okName and name == "Camera" then turned = true end
			end
		end
	end
	if type(s.buttons) == "table" and pad.ButtonIndexToBinding then
		for i, down in ipairs(s.buttons) do
			if readable(down) == true then
				any = true
				local okKey, key = pcall(pad.ButtonIndexToBinding, i - 1)
				if okKey and isMoveKey(key) then moved = true end
			end
		end
	end
	if any then touched() end
	if moved or (turned and DB.activeCamera) then input() end
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
local function suppressCurrent()
	wipe(state.suppressed)
	local r = {}
	urgentReasons(r)
	softReasons(r)
	r.peek = nil
	for k in pairs(r) do state.suppressed[k] = true end
end

function HUDFade.IsHidden()
	return state.target < 0.999
end

function HUDFade.Hide()
	state.hudOff = true
	suppressCurrent()
	state.lastWanted = -math.huge
	update()
end

function HUDFade.Show()
	state.hudOff = false
	wipe(state.suppressed)
	input()
	update()
end

function HUDFade.Toggle()
	if not DB.enabled then
		say("is turned off. Turn it on in /hudfade options, with your on/off key, or with /hudfade on.")
		return
	end
	if HUDFade.IsHidden() then HUDFade.Show() else HUDFade.Hide() end
end

-- Master switch. Off restores everything and gives the Hide UI key back to the game.
function HUDFade.SetEnabled(on)
	DB.enabled = on and true or false
	state.hudOff = false
	state.peek = false
	wipe(state.suppressed)
	input()
	HUDFade.ApplyOverrides(true)
	update(true)
	HUDFade.UpdateShift()
	if HUDFade.RefreshOptions then HUDFade.RefreshOptions() end
	say(DB.enabled and "on." or "off. The HUD stays visible and your Hide UI key works as normal.")
end

function HUDFade.ToggleEnabled()
	HUDFade.SetEnabled(not DB.enabled)
end

function HUDFade.Peek(down)
	if not DB.enabled then return end
	state.peek = down and true or false
	if down then input() else state.lastWanted = -math.huge end
	update(down)
end

-- The game's folder for this client, named in the first "saved" message of a session.
local function screenshotFolder()
	local ok, _, _, _, toc = pcall(GetBuildInfo)
	toc = ok and readable(toc)
	if type(toc) ~= "number" then return nil end
	if toc >= 16000 and toc < 20000 then return "World of Warcraft\\_forever_\\Screenshots" end
	if toc >= 110000 then return "World of Warcraft\\_retail_\\Screenshots" end
	return nil
end

local shotNamed = false
local function shotDone(saved)
	if not saved then
		say("the screenshot failed.")
	elseif shotNamed then
		say("screenshot saved.")
	else
		shotNamed = true
		local folder = screenshotFolder()
		say("screenshot saved to " .. (folder or "the Screenshots folder of your game") .. ".")
	end
end

function HUDFade.CleanScreenshot()
	if not Screenshot then return end
	state.shot = true
	update(true)
	-- CVar changes take a frame to show, so wait before taking the shot.
	C_Timer.After(0.25, function()
		Screenshot()
		-- Fallback in case SCREENSHOT_SUCCEEDED/FAILED never fires.
		C_Timer.After(2, function()
			if state.shot then state.shot = false; update() end
		end)
	end)
end

---------------------------------------------------------------------------
-- Key overrides (Alt+Z and Print Screen)
---------------------------------------------------------------------------
local bindOwner = CreateFrame("Frame")
local boundSignature
local function applyOverrides(force)
	if InCombatLockdown() then
		state.pendingBinds = true
		return
	end
	local parts = {}
	local plan = {}
	if DB.enabled and DB.replaceAltZ then
		for _, key in ipairs({ GetBindingKey("TOGGLEUI") }) do plan[#plan + 1] = { key, "HUDFADE_TOGGLE" } end
	end
	if DB.enabled and DB.cleanPrintScreen then
		for _, key in ipairs({ GetBindingKey("SCREENSHOT") }) do plan[#plan + 1] = { key, "HUDFADE_SCREENSHOT" } end
	end
	for _, p in ipairs(plan) do parts[#parts + 1] = p[1] .. "=" .. p[2] end
	local signature = table.concat(parts, ",")
	if signature == boundSignature and not force then return end
	boundSignature = signature
	ClearOverrideBindings(bindOwner)
	for _, p in ipairs(plan) do SetOverrideBinding(bindOwner, true, p[1], p[2]) end
	state.pendingBinds = false
end
HUDFade.ApplyOverrides = applyOverrides

---------------------------------------------------------------------------
-- Pixel shift (burn-in protection): every few minutes, move UIParent a pixel or two around a small circle.
-- All frames move together and no layout is saved. The original anchors come back when it is turned off, in
-- layout modes and at logout. Never moves in combat (UIParent is protected then).
---------------------------------------------------------------------------
local SHIFT_STEPS = { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 }, { -1, 1 }, { -1, 0 }, { -1, -1 }, { 0, -1 }, { 1, -1 } }
local shift = {
	index = (math.random and math.random(#SHIFT_STEPS)) or 1, -- random start point each session
	nextAt = 0,
	base = nil,     -- UIParent's own anchors, while we have it moved
	sig = nil,      -- what its anchors looked like right after our last move
	px = 0, py = 0, -- current offset, in pixels
	inset = 0,      -- how far in from every screen edge the interface is kept, in pixels
	ex = 0, ey = 0, -- resulting move of the bottom-left corner, in UI units
	fights = 0, since = 0, gaveUp = false,
	lastSync = -100,
}

local function readAnchors(f)
	local n = ask(f, "GetNumPoints")
	if type(n) ~= "number" or n < 1 then return nil end
	local t = {}
	for i = 1, n do
		local ok, point, rel, relPoint, x, y = pcall(f.GetPoint, f, i)
		x, y = readable(x), readable(y)
		if not ok or type(point) ~= "string" or type(x) ~= "number" or type(y) ~= "number" then return nil end
		t[i] = { point, rel, relPoint, x, y }
	end
	return t
end

local function anchorSig(t)
	if not t then return "" end
	local parts = {}
	for i, a in ipairs(t) do
		parts[i] = string.format("%s|%s|%s|%.2f|%.2f", a[1], tostring(a[2]), tostring(a[3]), a[4], a[5])
	end
	return table.concat(parts, ";")
end

-- Moves UIParent by dx, dy and insets it from every screen edge. With the inset as large as the largest move,
-- a frame placed against an edge never goes past it.
local function placeUI(t, dx, dy, inset)
	UIParent:ClearAllPoints()
	for _, a in ipairs(t) do
		local point, x, y = a[1], a[4] + dx, a[5] + dy
		if point:find("LEFT") then x = x + inset elseif point:find("RIGHT") then x = x - inset end
		if point:find("TOP") then y = y - inset elseif point:find("BOTTOM") then y = y + inset end
		UIParent:SetPoint(point, a[2], a[3], x, y)
	end
end

-- How far a move takes the bottom-left corner (EllesmereUI positions from there, see below).
local function cornerMove(t, dx, dy, inset)
	local x, y
	for _, a in ipairs(t) do
		local point = a[1]
		if point:find("LEFT") then x = dx + inset elseif not x and point:find("RIGHT") then x = dx - inset end
		if point:find("BOTTOM") then y = dy + inset elseif not y and point:find("TOP") then y = dy - inset end
	end
	return x or dx, y or dy
end

-- One screen pixel in UIParent's own units.
local function pixelUnit()
	local factor
	if PixelUtil and PixelUtil.GetPixelToUIUnitFactor then
		local ok, f = pcall(PixelUtil.GetPixelToUIUnitFactor)
		factor = ok and readable(f) or nil
	end
	if type(factor) ~= "number" and GetPhysicalScreenSize then
		local ok, _, h = pcall(GetPhysicalScreenSize)
		h = ok and readable(h) or nil
		if type(h) == "number" and h > 0 then factor = 768 / h end
	end
	local scale = ask(UIParent, "GetScale")
	if type(factor) ~= "number" or type(scale) ~= "number" or scale <= 0 then return nil end
	return factor / scale
end

-- Unshift while a layout mode is open, so saved positions never include the offset.
local function layoutModeOpen()
	return arranging() ~= nil
end

local hookEUI

local function syncShift(force)
	local t = now()
	if not force and t - shift.lastSync < 1 then return end
	shift.lastSync = t
	hookEUI()
	if not DB or InCombatLockdown() then return end
	local cur = readAnchors(UIParent)
	if not cur then return end
	-- Something else moved UIParent (an ultrawide addon, the game): adopt that, and give up if it keeps happening.
	if shift.base and anchorSig(cur) ~= shift.sig then
		shift.base, shift.px, shift.py, shift.inset, shift.ex, shift.ey = nil, 0, 0, 0, 0, 0
		if t - shift.since > 10 then shift.since, shift.fights = t, 0 end
		shift.fights = shift.fights + 1
		if shift.fights >= 3 and not shift.gaveUp then
			shift.gaveUp = true
			say("pixel shift stopped: another addon keeps moving the interface back. /hudfade shift on tries again.")
		end
	end
	local px, py, inset = 0, 0, 0
	if DB.enabled and DB.pixelShift and not shift.gaveUp and not layoutModeOpen() then
		if t >= shift.nextAt then
			shift.index = shift.index % #SHIFT_STEPS + 1
			shift.nextAt = t + math.max(DB.shiftMinutes or 3, 0.5) * 60
		end
		local step = SHIFT_STEPS[shift.index]
		local d = DB.shiftPixels or 2
		px, py, inset = step[1] * d, step[2] * d, d
	end
	local unit = pixelUnit()
	if not unit then return end
	-- A UI scale change changes the size of a pixel, so it counts as a change too.
	if px == shift.px and py == shift.py and inset == shift.inset and (unit == shift.unit or inset == 0) then return end
	local base = shift.base or cur
	if not pcall(placeUI, base, px * unit, py * unit, inset * unit) then
		-- Never leave the interface without a position.
		pcall(placeUI, base, 0, 0, 0)
		shift.base, shift.px, shift.py, shift.inset, shift.ex, shift.ey, shift.gaveUp = nil, 0, 0, 0, 0, 0, true
		say("pixel shift stopped: the game refused to move the interface.")
		return
	end
	if inset == 0 then -- back at the original anchors
		shift.base, shift.sig, shift.ex, shift.ey = nil, nil, 0, 0
	else
		shift.base, shift.sig = base, anchorSig(readAnchors(UIParent))
		shift.ex, shift.ey = cornerMove(base, px * unit, py * unit, inset * unit)
	end
	shift.px, shift.py, shift.inset, shift.unit = px, py, inset, unit
end

-- EllesmereUI positions elements anchored to other elements (like the cast bar under the player frame) from
-- screen coordinates, so under a shift they would move twice. Its SetFramePoint is wrapped to take our offset
-- back out for those. Its unlock mode listener unshifts before any mover reads a position.
local euiHook, euiListening

local function euiAnchored(eui, frame)
	local db = _G.EllesmereUIDB
	local anchors = type(db) == "table" and db.unlockAnchors
	local elements = eui._unlockRegisteredElements
	if type(anchors) ~= "table" or type(elements) ~= "table" then return false end
	for key, info in pairs(anchors) do
		local element = type(info) == "table" and info.target and elements[key]
		if type(element) == "table" and type(element.getFrame) == "function" then
			local ok, f = pcall(element.getFrame, key)
			if ok and f == frame then return true end
		end
	end
	return false
end

local function euiPlace(eui, frame, rel, relPoint, x, y)
	if rel ~= UIParent or relPoint ~= "CENTER" then return x, y end
	if type(readable(x)) ~= "number" or type(readable(y)) ~= "number" then return x, y end
	if not euiAnchored(eui, frame) then return x, y end
	local fs, us = ask(frame, "GetEffectiveScale"), ask(UIParent, "GetEffectiveScale")
	if type(fs) ~= "number" or type(us) ~= "number" or fs <= 0 or us <= 0 then return x, y end
	return x - shift.ex * us / fs, y - shift.ey * us / fs
end

hookEUI = function()
	local eui = _G.EllesmereUI
	if type(eui) ~= "table" then return end
	local set = eui.SetFramePoint
	if not euiHook and type(set) == "function" then -- once; every addon has loaded by now
		euiHook = function(frame, point, rel, relPoint, x, y, ...)
			if shift.ex ~= 0 or shift.ey ~= 0 then
				local ok, px, py = pcall(euiPlace, eui, frame, rel, relPoint, x, y)
				if ok then x, y = px, py end
			end
			return set(frame, point, rel, relPoint, x, y, ...)
		end
		eui.SetFramePoint = euiHook
	end
	if not euiListening and type(eui.RegisterUnlockModeListener) == "function" then
		euiListening = true
		pcall(eui.RegisterUnlockModeListener, eui, "HUDFade", function(active)
			if active then syncShift(true) end
		end)
	end
end

-- Unshift before logout or reload, in case another addon saves frame positions from the screen.
local function restoreShift()
	if shift.base and not InCombatLockdown() then pcall(placeUI, shift.base, 0, 0, 0) end
	shift.base, shift.sig, shift.px, shift.py, shift.inset, shift.ex, shift.ey = nil, nil, 0, 0, 0, 0, 0
end

function HUDFade.UpdateShift()
	if DB and DB.pixelShift and shift.gaveUp then shift.gaveUp, shift.fights = false, 0 end
	syncShift(true)
end

function HUDFade.ShiftNow()
	shift.nextAt = 0
	syncShift(true)
end

function HUDFade.ShiftStatus()
	if not DB.pixelShift then return "pixel shift is off." end
	local text = "pixel shift is on: " .. DB.shiftPixels .. " px every " .. DB.shiftMinutes .. " min"
	if not DB.enabled then return text .. ", but HUD Fade is turned off." end
	if shift.gaveUp then return text .. ", stopped because another addon keeps moving the interface back." end
	text = text .. ". Offset now " .. shift.px .. "," .. shift.py .. " px, kept " .. shift.inset
		.. " px in from the screen edges"
	if InCombatLockdown() then return text .. ", waiting for combat to end." end
	return text .. string.format(", next move in %d s.", math.max(0, shift.nextAt - now()))
end

-- Shared with Elements.lua, which loads next.
ns.internal = {
	ask = ask, now = now, state = state, showMinimap = showMinimap, hideMinimap = hideMinimap,
	refade = function() applyModels(state.current) end,
	setIgnore = setIgnore, rejoined = function(f) return rejoined[f] == true end,
	said = function(o) return said[o] end,
}

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_DEAD")
pcall(events.RegisterEvent, events, "PLAYER_FOCUS_CHANGED")
pcall(events.RegisterEvent, events, "GLOBAL_MOUSE_DOWN")
if C_NamePlate then
	pcall(events.RegisterEvent, events, "NAME_PLATE_UNIT_ADDED")
	pcall(events.RegisterEvent, events, "NAME_PLATE_UNIT_REMOVED")
end
pcall(events.RegisterEvent, events, "GLOBAL_MOUSE_UP")
events:RegisterEvent("PLAYER_STARTED_MOVING")
events:RegisterEvent("PLAYER_STOPPED_MOVING")
events:RegisterEvent("UPDATE_BINDINGS")
events:RegisterEvent("SCREENSHOT_SUCCEEDED")
events:RegisterEvent("SCREENSHOT_FAILED")
events:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")

local function copyDefaults(src, dst)
	for k, v in pairs(src) do
		if dst[k] == nil then dst[k] = v end
	end
end

events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= ADDON then return end
		HUDFadeDB = HUDFadeDB or {}
		DB = HUDFadeDB
		-- Damage numbers are new in 1.1.0: follow the names, so a saved preset stays as it was.
		if DB.hideNames ~= nil and DB.hideDamage == nil then DB.hideDamage = DB.hideNames end
		-- Camera pan When AFK is the default since 1.5.0. Off, the 1.4 default, was saved for everyone who had 1.4
		-- without them picking it, so it moves over once. Players past the welcome window hear about it in chat.
		if not DB.panAwayDefault then
			DB.panAwayDefault = true
			if DB.panWhen == nil or DB.panWhen == "off" then
				DB.panWhen = "away"
				DB.panNews = DB.welcomeShown or nil
			end
		end
		copyDefaults(DEFAULTS, DB)
		DB.restore = DB.restore or {}
		if type(DB.elements) ~= "table" then DB.elements = {} end
		if type(DB.elementCombat) ~= "table" then DB.elementCombat = {} end
		if type(DB.addedFrames) ~= "table" then DB.addedFrames = {} end
		if type(DB.removedRows) ~= "table" then DB.removedRows = {} end
		-- The Minimap box under "also hide" became the Minimap element in 1.3.0: unticked meant keep it.
		if DB.hideMinimap == false and DB.elements.minimap == nil then DB.elements.minimap = "show" end
		DB.hideMinimap = nil
		-- Leftovers of the removed pointer option (its CVars come back through restoreAllCVars).
		DB.hideCursor, DB.hideCursorSteer, DB.mouseReported, DB.log = nil, nil, nil, nil
		DB.welcomed = nil -- the old chat welcome's flag: everyone sees the welcome window once
		HUDFade.db = DB
	elseif event == "PLAYER_LOGIN" then
		-- CVars left off by a crash while hidden.
		restoreAllCVars()
		pcall(scanModels)
		pcall(hookModels)
		pcall(hookCamera)
		-- Hooked at login, after every addon has loaded, so ours runs after DynamicCam's own hook.
		if hooksecurefunc then pcall(hooksecurefunc, UIParent, "SetAlpha", function() pcall(guardUIAlpha) end) end
		if GameTooltip and GameTooltip.HookScript then
			pcall(GameTooltip.HookScript, GameTooltip, "OnShow", function(tip) pcall(closeTooltip, tip) end)
		end
		state.inCombat = InCombatLockdown() and true or false
		state.lastInput = now()
		pan.touched = now()
		hookMinimap()
		state.hudOff = DB.startHidden
		if not listenToKeys() then state.pendingKeys = true end
		applyOverrides(true)
		C_Timer.NewTicker(0.1, function()
			pollMouse()
			pollPad()
			update()
			syncShift()
			scanStep()
		end)
		update(true)
	elseif event == "PLAYER_LOGOUT" then
		restoreAllCVars()
		restoreShift()
	elseif event == "PLAYER_LEAVING_WORLD" then
		pan.manual = false -- loading screens and logout
		stopPan()
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- Fires just before combat lockdown: the last chance to turn nameplates back on. While the HUD stays
		-- hidden they are faded out, and they fade in with it.
		state.inCombat = true
		cvarsBack(PLATE_CVARS)
		update(DB.showCombat)
	elseif event == "PLAYER_REGEN_ENABLED" then
		state.inCombat = false
		applyLoners(state.current) -- protected parts that couldn't get their setting back in combat
		if state.pendingKeys and listenToKeys() then state.pendingKeys = false end
		if state.pendingBinds then applyOverrides(true) end
		if state.cvarsHidden then
			worldTextOff() -- in case combat blocked a change
			if DB.hideNameplates then cvarsOff(PLATE_CVARS) end
			hideMinimap()
		else
			worldTextBack()
			showMinimap() -- in case combat blocked it
		end
		update()
		syncShift(true)
	elseif event == "PLAYER_FOCUS_CHANGED" then
		scanSoon()
	elseif event == "PLAYER_TARGET_CHANGED" then
		scanSoon()
		state.suppressed.target = nil
		if DB.showTarget and is(UnitExists, "target") then input() end
		update()
	elseif event == "PLAYER_DEAD" then
		state.suppressed.dead = nil
		if DB.showDead then input() end
		update()
	elseif event == "PLAYER_STARTED_MOVING" then
		state.moving = true
	elseif event == "PLAYER_STOPPED_MOVING" then
		state.moving = false
		wipe(held) -- a missed key release (e.g. after Alt+Tab) must not count as held forever
	elseif event == "UPDATE_BINDINGS" then
		applyOverrides()
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		if DB then plateAdded(arg1) end
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		plateRemoved(arg1)
	elseif event == "GLOBAL_MOUSE_DOWN" then
		if DB then mouseDown(arg1) end
	elseif event == "GLOBAL_MOUSE_UP" then
		if DB then mouseUp(arg1) end
	elseif event == "SCREENSHOT_SUCCEEDED" or event == "SCREENSHOT_FAILED" then
		if state.shot then
			C_Timer.After(0.1, function()
				state.shot = false
				update()
				shotDone(event == "SCREENSHOT_SUCCEEDED")
			end)
		end
	elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
		state.casting = true
		state.suppressed.casting = nil
		if DB.showCasting then input() end
		update()
	elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		state.casting = false
		update()
	end
end)
