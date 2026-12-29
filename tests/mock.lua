-- Runs HUD Fade against a small fake WoW API, outside the game:
--   lua5.1 tests/mock.lua .
-- The scenario runs top to bottom, and each check builds on the state the earlier ones left.

---------------------------------------------------------------------------
-- Fake WoW API
---------------------------------------------------------------------------
local T = 0 -- game time, in seconds
local lockdown = false
local timers, ticker = {}, nil
local binds = {}
local typingIn = nil
local cx = 0 -- cursor x
local buttons = {}
local target = false
local dead = false
local mouselook = false
local mlBinds, mouselookStarted = {}, nil
local shots = 0
local shiftDown = false
local failed = false

function GetTime() return T end
function InCombatLockdown() return lockdown end

local cvars = {
	chatBubbles = "1", cameraYawMoveSpeed = "180", cameraPitchMoveSpeed = "90",
	UnitNameNPC = "1", UnitNameOwn = "0", ObjectSelectionCircle = "1", Outline = "2",
	nameplateShowEnemies = "1", nameplateShowFriends = "1", nameplateShowFriendlyPlayers = "1",
	floatingCombatTextCombatDamage_v2 = "1", floatingCombatTextCombatHealing_v2 = "1",
}
local refuseDamage = false -- the game ignoring a change without an error
C_CVar = {
	GetCVar = function(n) return cvars[n] end,
	SetCVar = function(n, v)
		if lockdown and n:find("nameplate") then error("blocked") end
		if refuseDamage and n:find("floatingCombatText") then return end
		cvars[n] = v
	end,
}

-- Any method a fake frame doesn't define exists and does nothing.
local function stubMethod() return function() end end

-- Models share one method table, like the game's widget method tables, so a hook there sees every model.
local modelMethods = setmetatable({
	SetUnit = function() end,
	SetModelAlpha = function(self, a) self.malpha = a end,
	GetModelAlpha = function(self) return self.malpha or 1 end,
}, { __index = stubMethod })

-- Textures and text share a method table per kind too, so a hook there sees every one of them.
local regionMethods = setmetatable({
	SetAlpha = function(self, a) self.alpha = a end,
	GetAlpha = function(self) return self.alpha end,
	GetParent = function(self) return self.parent end,
	GetObjectType = function(self) return self.kind end,
	SetIgnoreParentAlpha = function(self, on) self.ignoring = on and true or false end,
	IsIgnoringParentAlpha = function(self) return self.ignoring end,
}, { __index = stubMethod })

local function newRegion(parent, kind)
	local r = setmetatable({ parent = parent, alpha = 1, ignoring = false, kind = kind }, { __index = regionMethods })
	parent.regions[#parent.regions + 1] = r
	return r
end

local frames = {}
local function newFrame(kind)
	local f = { scripts = {}, shown = true, alpha = 1, events = {}, kind = kind or "Frame", regions = {} }
	f[0] = newproxy() -- the game's frames carry their userdata here
	function f:GetName() return self.name end
	function f:SetScript(n, fn) self.scripts[n] = fn end
	function f:Hide() self.shown = false end
	function f:Show() self.shown = true end
	function f:IsShown() return self.shown end
	function f:IsVisible() return self.shown end
	function f:RegisterEvent(e) self.events[e] = true end
	function f:RegisterUnitEvent(e) self.events[e] = true end
	function f:SetAlpha(a) self.alpha = a end
	function f:GetAlpha() return self.alpha end
	function f:EnableKeyboard(on) self.keyboard = on end
	function f:SetPropagateKeyboardInput() end
	function f:GetObjectType() return self.kind end
	function f:GetParent() return self.parent end
	function f:GetEffectiveScale() return 1 end
	function f:CreateTexture() return newRegion(self, "Texture") end
	function f:CreateFontString() return newRegion(self, "FontString") end
	function f:GetRegions() return unpack(self.regions) end
	local isModel = kind == "PlayerModel" or kind == "Model"
	setmetatable(f, { __index = isModel and modelMethods or stubMethod })
	frames[#frames + 1] = f
	return f
end

UIParent = newFrame()
UIParent.points = { { "TOPLEFT", nil, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", nil, "BOTTOMRIGHT", 0, 0 } }
function UIParent:GetNumPoints() return #self.points end
function UIParent:GetPoint(i)
	local a = self.points[i]
	return a[1], a[2], a[3], a[4], a[5]
end
function UIParent:ClearAllPoints()
	if lockdown then error("blocked") end
	self.points = {}
end
function UIParent:SetPoint(p, r, rp, x, y)
	if lockdown then error("blocked") end
	table.insert(self.points, { p, r, rp, x, y })
end
function UIParent:GetScale() return 0.5 end

-- 768 / 1536 = 0.5 UI units per pixel at scale 1, so at UIParent's 0.5 scale 1 px = 1 unit.
function GetPhysicalScreenSize() return 2560, 1536 end

-- The interface's offset from its normal place, and how far in from the screen edges it is kept.
local function uiOffset()
	local a, b = UIParent.points[1], UIParent.points[2]
	return (a[4] + b[4]) / 2, (a[5] + b[5]) / 2
end
local function uiInset()
	local a, b = UIParent.points[1], UIParent.points[2]
	return (a[4] - b[4]) / 2, (b[5] - a[5]) / 2
end

Minimap = newFrame()
Minimap.parent = UIParent

function hooksecurefunc(t, name, fn)
	if type(t) == "string" then t, name, fn = _G, t, name end
	local orig = t[name]
	rawset(t, name, function(...)
		local r = orig(...)
		fn(...)
		return r
	end)
end

-- DynamicCam's hook, which loads before HUD Fade: while it fades the UI, it puts its own opacity back.
hooksecurefunc(UIParent, "SetAlpha", function(self, a)
	local held = rawget(self, "ludius_intendedUIParentAlpha")
	if held ~= nil and held ~= a then self:SetAlpha(held) end
end)

function CreateFrame(kind, name, parent)
	local f = newFrame(kind)
	f.parent = parent
	if name then
		f.name = name
		_G[name] = f
	end
	return f
end

function EnumerateFrames(f)
	if not f then return frames[1] end
	for i, x in ipairs(frames) do
		if x == f then return frames[i + 1] end
	end
end

-- Frames the model scan should find
local model = newFrame("PlayerModel")
model.parent = UIParent
model.malpha = 1
function model:SetModelAlpha(a) self.malpha = a end
function model:GetModelAlpha() return self.malpha end

local lone = newFrame() -- ignores its parent's alpha
lone.parent = UIParent
function lone:IsIgnoringParentAlpha() return true end

-- A texture set to ignore its parent's alpha before HUD Fade loads (in XML, say): only the login scan sees it
local artFrame = newFrame()
artFrame.parent = UIParent
local earlyArt = newRegion(artFrame, "Texture")
earlyArt.ignoring = true

-- Secret values (12.0): here indexing one errors, like math on one does in the game.
local SECRET = newproxy(true)
getmetatable(SECRET).__index = function() error("attempt to index a secret value") end
function issecretvalue(v) return rawequal(v, SECRET) end

-- Like EllesmereUI's target frame with its range fade: even "ignores parent alpha" is secret.
local secretFrame = newFrame()
secretFrame.parent = UIParent
function secretFrame:IsIgnoringParentAlpha() return SECRET end
function secretFrame:GetAlpha() return SECRET end
function secretFrame:IsVisible() return SECRET end

-- Ignores its parent's alpha but keeps its own alpha secret: must never be left invisible.
local secretLoner = newFrame()
secretLoner.parent = UIParent
function secretLoner:IsIgnoringParentAlpha() return true end
function secretLoner:GetAlpha() return SECRET end

-- Every check on this one errors.
local brokenFrame = newFrame()
brokenFrame.parent = UIParent
function brokenFrame:GetObjectType() error("forbidden") end
function brokenFrame:IsIgnoringParentAlpha() error("forbidden") end

C_Timer = {
	After = function(d, fn) table.insert(timers, { T + d, fn }) end,
	NewTicker = function(_, fn) ticker = fn end,
}

local BINDINGS = {
	W = "MOVEFORWARD", D = "TURNRIGHT", NUMLOCK = "TOGGLEAUTORUN", TAB = "TARGETNEARESTENEMY",
	PAD1 = "JUMP", PAD2 = "INTERACTTARGET",
}
function GetBindingKey(command)
	if command == "TOGGLEUI" then return "ALT-Z" end
	for key, action in pairs(BINDINGS) do
		if action == command then return key end
	end
end
function GetBindingAction(key) return BINDINGS[key] or "" end
function SetOverrideBinding(_, _, key, command) binds[key] = command end
function ClearOverrideBindings() binds = {} end

function GetCurrentKeyBoardFocus() return typingIn end
function GetCursorInfo() return nil end
function GetCursorPosition() return cx, 0 end
function IsMouseButtonDown(b) return buttons[b] or false end
function IsMouselooking() return mouselook end
function IsShiftKeyDown() return shiftDown end
function UnitExists() return target end
function UnitIsDead() return dead end
local inVehicle = false
function UnitInVehicle() return inVehicle end

-- The camera turns one way at a time per direction, at a speed until stopped, like a held key.
local turning = {}
function MoveViewLeftStart(speed) turning.left = speed or 1 end
function MoveViewLeftStop() turning.left = nil end
function MoveViewRightStart(speed) turning.right = speed or 1 end
function MoveViewRightStop() turning.right = nil end

-- HUD Fade no longer hides the pointer: these must stay untouched.
function MouselookStart() mouselookStarted = true end
function SetMouselookOverrideBinding(key, binding) mlBinds[key] = binding end

function Screenshot() shots = shots + 1 end
function GetBuildInfo() return "1.60.1", "1", "Nov 1 2026", 16001 end
UISpecialFrames = {}
local escHandlers = {}
GameMenuEscPriority = { Dialog = 1, AddOn = 8 }
function RegisterGameMenuEscHandler(priority, handler)
	escHandlers[#escHandlers + 1] = { priority = priority, handler = handler }
end
local function closeSpecialWindows() -- what the game runs on Escape
	for _, frameName in ipairs(UISpecialFrames) do
		local f = _G[frameName]
		if f and f.shown then f:Hide() end
	end
end
SlashCmdList = {}
function wipe(t)
	for k in pairs(t) do t[k] = nil end
	return t
end

---------------------------------------------------------------------------
-- Test helpers
---------------------------------------------------------------------------
local function fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

-- Advances game time in 0.1 s ticks, running timers, the ticker and OnUpdate scripts.
local function step(secs)
	for _ = 1, math.floor(secs / 0.1 + 0.5) do
		T = T + 0.1
		for j = #timers, 1, -1 do
			local t = timers[j]
			if t[1] <= T then
				table.remove(timers, j)
				t[2]()
			end
		end
		if ticker then ticker() end
		for _, f in ipairs(frames) do
			if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.1) end
		end
	end
end

local function setTarget(on)
	target = on
	fire("PLAYER_TARGET_CHANGED")
end

local function moveMouse() cx = cx + 40 end

local keyFrame -- the addon's keyboard listener, looked up once it exists
local function keyDown(key) keyFrame.scripts.OnKeyDown(keyFrame, key) end
local function keyUp(key) keyFrame.scripts.OnKeyUp(keyFrame, key) end

local function check(label, cond)
	print((cond and "PASS " or "FAIL ") .. label)
	if not cond then failed = true end
end

local namePlates = {}
C_NamePlate = {}
function C_NamePlate.GetNamePlateForUnit(unit) return namePlates[unit] end

-- Just enough of LibStub, LibDataBroker and LibDBIcon for the minimap button
local icon = {}
function icon:Register(name, obj, db)
	self.name, self.obj, self.db, self.shown = name, obj, db, not db.hide
end
function icon:Show() self.shown = true end
function icon:Hide() self.shown = false end
local broker = {}
function broker:NewDataObject(_, obj) return obj end
local hbdPins = {} -- HereBeDragons' minimap pins, which RareScanner draws its minimap icons with
LibStub = setmetatable({}, {
	__call = function(_, lib)
		if lib == "LibDBIcon-1.0" then return icon end
		if lib == "HereBeDragons-Pins-2.0" then return hbdPins end
		return broker
	end,
})

-- The game tooltip, which DynamicCam's Keep Tooltip makes ignore the UI's opacity
GameTooltip = newFrame()
GameTooltip.parent = UIParent
GameTooltip.shown = false
GameTooltip.ignoring = false
function GameTooltip:IsIgnoringParentAlpha() return self.ignoring end
function GameTooltip:HookScript(n, fn)
	local old = self.scripts[n]
	self.scripts[n] = function(...)
		if old then old(...) end
		fn(...)
	end
end
function GameTooltip:Show()
	self.shown = true
	if self.scripts.OnShow then self.scripts.OnShow(self) end
end

local ns = {}
local function load(file) assert(loadfile(arg[1] .. "/" .. file))("HUDFade", ns) end
load("Core.lua")
load("Elements.lua")
load("Options.lua")
load("Picker.lua")
load("MinimapButton.lua")

---------------------------------------------------------------------------
-- Scenario
---------------------------------------------------------------------------

-- Upgrading from 0.2.x with the pointer hidden at logout: the old settings go and the look speed comes back
HUDFadeDB = {
	hideCursor = true, hideCursorSteer = true, mouseReported = true, log = { "x" },
	restore = { cameraYawMoveSpeed = "180" },
}
cvars.cameraYawMoveSpeed = "18"
fire("ADDON_LOADED", "HUDFade")
fire("PLAYER_LOGIN")
check("the old pointer option's settings are dropped", HUDFadeDB.hideCursor == nil
	and HUDFadeDB.hideCursorSteer == nil and HUDFadeDB.mouseReported == nil and HUDFadeDB.log == nil)
check("and the mouse look speed it had lowered comes back",
	cvars.cameraYawMoveSpeed == "180" and next(HUDFadeDB.restore) == nil)

-- Hide and show
step(1)
check("starts visible", UIParent.alpha == 1)
check("Alt+Z overridden", binds["ALT-Z"] == "HUDFADE_TOGGLE")
HUDFade.Toggle()
step(1.5)
check("toggle hides", UIParent.alpha == 0)
check("NPC names off", cvars.UnitNameNPC == "0" and HUDFadeDB.restore.UnitNameNPC == "1")
check("target circle and outlines off", cvars.ObjectSelectionCircle == "0"
	and HUDFadeDB.restore.ObjectSelectionCircle == "1" and cvars.Outline == "0" and HUDFadeDB.restore.Outline == "2")
check("a setting the game lacks is skipped",
	HUDFadeDB.restore.UnitNameHostleNPC == nil and cvars.UnitNameHostleNPC == nil)
check("own name untouched (was 0)", cvars.UnitNameOwn == "0" and HUDFadeDB.restore.UnitNameOwn == nil)
check("plates off", cvars.nameplateShowEnemies == "0")
check("model faded", model.malpha == 0)
check("frame that ignores parent opacity faded", lone.alpha == 0)
check("frames with secret values left alone", secretFrame.alpha == 1 and secretLoner.alpha == 1)
check("a texture that ignored the UI's opacity before HUD Fade loaded is hidden too",
	earlyArt.alpha < 0.01 and earlyArt.ignoring == false)
check("minimap hidden", Minimap.shown == false)
Minimap:Show()
check("minimap stays hidden if another addon shows it", Minimap.shown == false)
check("friendly player plates off", cvars.nameplateShowFriendlyPlayers == "0")
check("damage numbers off", cvars.floatingCombatTextCombatDamage_v2 == "0"
	and HUDFadeDB.restore.floatingCombatTextCombatDamage_v2 == "1" and cvars.floatingCombatTextCombatHealing_v2 == "0")
check("older damage number settings the game lacks are skipped",
	HUDFadeDB.restore.floatingCombatTextCombatDamage == nil)

-- After the hide key, a new target leaves the HUD hidden, but a window brings it back for a moment
setTarget(true)
step(0.5)
check("after the hide key, a new target leaves it hidden", UIParent.alpha == 0 and cvars.UnitNameNPC == "0")
setTarget(false)
local bag = CreateFrame("Frame", "ContainerFrame1")
step(0.5)
check("a window shows", UIParent.alpha == 1 and cvars.UnitNameNPC == "1")
check("target circle and outlines back", cvars.ObjectSelectionCircle == "1" and cvars.Outline == "2")
check("damage numbers back", cvars.floatingCombatTextCombatDamage_v2 == "1"
	and HUDFadeDB.restore.floatingCombatTextCombatDamage_v2 == nil)
check("model back", model.malpha == 1)
check("that frame back", lone.alpha == 1)
check("that texture back, apart from the UI's opacity again", earlyArt.alpha == 1 and earlyArt.ignoring == true)
check("minimap back", Minimap.shown == true)
bag:Hide()
step(0.5)
check("short grace after the window closes", UIParent.alpha == 1)
step(2)
check("hides after the grace", UIParent.alpha == 0)

-- Combat, toggle, peek and screenshot
HUDFadeDB.hideOutline = false
bag:Show()
step(0.5)
bag:Hide()
step(3)
check("with Target circle off, the outlines stay",
	UIParent.alpha == 0 and cvars.Outline == "2" and cvars.UnitNameNPC == "0")
HUDFadeDB.hideOutline = true

fire("PLAYER_REGEN_DISABLED")
lockdown = true
check("combat shows instantly", UIParent.alpha == 1 and cvars.nameplateShowEnemies == "1")
step(1)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
step(5)
check("hidden again after combat", UIParent.alpha == 0)

HUDFade.Toggle()
step(0.5)
setTarget(true)
step(0.5)
HUDFade.Toggle()
step(1.5)
check("the hide key works with a target", UIParent.alpha == 0)
HUDFade.Toggle()
step(0.5)
check("toggle shows", UIParent.alpha == 1)
setTarget(false)
step(30.3)
check("idle starts hiding right at 30 s (no extra delay)", HUDFade.state.target == 0)
step(1.2)
check("idle hides", UIParent.alpha == 0)
cx = 50
step(0.5)
check("mouse wakes", UIParent.alpha == 1)

HUDFade.Peek(true)
check("peek instant", UIParent.alpha == 1)
HUDFade.CleanScreenshot()
check("shot hides instantly", UIParent.alpha == 0 and cvars.UnitNameNPC == "0")
step(0.3)
check("screenshot taken", shots == 1)
local realPrint = print
local function shotSays(event)
	local out = {}
	print = function(s) out[#out + 1] = s end
	fire(event)
	step(0.5)
	print = realPrint
	return table.concat(out, "\n")
end
local said = shotSays("SCREENSHOT_SUCCEEDED")
check("back after shot", UIParent.alpha == 1)
check("the first screenshot names the folder",
	said:find("screenshot saved to World of Warcraft\\_forever_\\Screenshots.", 1, true))
HUDFade.CleanScreenshot()
step(0.3)
said = shotSays("SCREENSHOT_SUCCEEDED")
check("later ones just say saved", said:find("screenshot saved.", 1, true) and not said:find("Screenshots", 1, true))
HUDFade.CleanScreenshot()
step(0.3)
said = shotSays("SCREENSHOT_FAILED")
check("a failed one says so", said:find("the screenshot failed.", 1, true))
HUDFade.Peek(false)

for _, f in ipairs(frames) do
	if f.scripts.OnKeyDown and f ~= HUDFadeFramePicker then keyFrame = f end
end
HUDFade.Hide()
step(4)
check("the mouse pointer is left alone (that option is gone)", mouselookStarted == nil and next(mlBinds) == nil)

-- The on/off switch
check("hidden before turning off", UIParent.alpha == 0)
SlashCmdList.HUDFADE("off")
check("off shows everything at once", UIParent.alpha == 1 and cvars.UnitNameNPC == "1" and Minimap.shown == true)
check("off gives the Hide UI key back", binds["ALT-Z"] == nil)
HUDFade.Toggle()
step(2)
check("toggle does nothing while off", UIParent.alpha == 1)
step(70)
check("no idle hiding while off", UIParent.alpha == 1)
SlashCmdList.HUDFADE("on")
check("on takes the key again", binds["ALT-Z"] == "HUDFADE_TOGGLE")
HUDFade.Toggle()
step(2)
check("toggle works again", UIParent.alpha == 0)

-- What counts as input for the idle timer
HUDFade.Toggle()
step(0.5)
check("shown for the idle tests", UIParent.alpha == 1)
HUDFadeDB.idleSeconds = 5
keyDown("TAB") -- a non-movement key whose release is never seen must not keep the HUD up
step(0.2)
keyDown("NUMLOCK")
fire("PLAYER_STARTED_MOVING")
step(7)
check("auto-run after Tab (key-up never seen) still goes idle", UIParent.alpha == 0)
fire("PLAYER_STOPPED_MOVING")
moveMouse()
step(0.5)
keyDown("W")
fire("PLAYER_STARTED_MOVING")
step(8)
check("holding W keeps the HUD up", UIParent.alpha == 1)
keyUp("W")
step(7)
check("auto-run (moving, no key held) goes idle", UIParent.alpha == 0)
fire("PLAYER_STOPPED_MOVING")
moveMouse()
step(0.5)
check("pointer move wakes", UIParent.alpha == 1)

buttons.LeftButton = true
step(7)
check("turning the camera does not keep the HUD up", UIParent.alpha == 0)
buttons.LeftButton = nil
HUDFadeDB.activeCamera = true
moveMouse()
step(0.5)
buttons.LeftButton = true
step(7)
check("unless that option is on", UIParent.alpha == 1)
buttons.LeftButton = nil
HUDFadeDB.activeCamera = false
step(7)
check("idle again", UIParent.alpha == 0)

-- A controller: the movement stick and a jump button count, the camera stick only with Camera movement
local padSticks = { { x = 0, y = 0, len = 0 }, { x = 0, y = 0, len = 0 } }
local padButtons = { false, false }
local padOn = true
C_GamePad = {
	IsEnabled = function() return padOn end,
	GetDeviceMappedState = function() return { sticks = padSticks, buttons = padButtons } end,
	StickIndexToConfigName = function(i) return ({ [0] = "Movement", [1] = "Camera" })[i] end,
	ButtonIndexToBinding = function(i) return ({ [0] = "PAD1", [1] = "PAD2" })[i] end,
}
padSticks[1].len = 0.8
fire("PLAYER_STARTED_MOVING")
step(0.5)
check("pushing the movement stick brings the HUD back", UIParent.alpha == 1)
step(8)
check("and keeps it up while you run with it", UIParent.alpha == 1)
padSticks[1].len = 0
fire("PLAYER_STOPPED_MOVING")
step(7)
check("idle once you let go", UIParent.alpha == 0)
padSticks[2].len = 1
step(0.5)
check("the camera stick alone leaves it hidden", UIParent.alpha == 0)
HUDFadeDB.activeCamera = true
step(0.5)
check("unless Camera movement is on", UIParent.alpha == 1)
HUDFadeDB.activeCamera = false
padSticks[2].len = 0
step(7)
padButtons[2] = true
step(0.5)
check("a button for an action, not movement, leaves it hidden", UIParent.alpha == 0)
padButtons[2] = false
padButtons[1] = true
step(0.5)
check("the jump button brings it back", UIParent.alpha == 1)
padButtons[1] = false
padSticks[1].len = 0.1
step(7)
check("a stick resting a little off center doesn't count", UIParent.alpha == 0)
padSticks[1].len = 0.8
padOn = false
step(0.5)
check("with the game's controller support off, the controller is not read", UIParent.alpha == 0)
padSticks[1].len = 0
padOn = true

-- A quick click counts as input; holding a button to move the camera does not
fire("GLOBAL_MOUSE_DOWN", "LeftButton")
step(0.1)
fire("GLOBAL_MOUSE_UP", "LeftButton")
step(0.5)
check("a click brings it back", UIParent.alpha == 1)
step(7)
HUDFadeDB.mouseClicks = false
fire("GLOBAL_MOUSE_DOWN", "LeftButton")
fire("GLOBAL_MOUSE_UP", "LeftButton")
step(0.5)
check("with Mouse clicks off, a click leaves it hidden", UIParent.alpha == 0)
HUDFadeDB.mouseClicks = true
fire("GLOBAL_MOUSE_DOWN", "RightButton")
buttons.RightButton = true
step(1)
buttons.RightButton = nil
fire("GLOBAL_MOUSE_UP", "RightButton")
step(0.5)
check("holding a button to move the camera is not a click", UIParent.alpha == 0)
fire("GLOBAL_MOUSE_DOWN", "MiddleButton")
step(0.5)
check("other mouse buttons count when pressed", UIParent.alpha == 1)
step(7)
check("idle again after clicking", UIParent.alpha == 0)

HUDFadeDB.showTarget = false
keyDown("TAB")
setTarget(true)
step(0.5)
check("Tab while idle-hidden, 'target' off: stays hidden", UIParent.alpha == 0)
setTarget(false)
HUDFadeDB.showTarget = true
keyDown("TAB")
setTarget(true)
step(0.5)
check("Tab while idle-hidden, 'target' on: shows", UIParent.alpha == 1)
setTarget(false)

-- Typing in chat counts as input: after sending, the idle time starts over
step(7)
check("idle-hidden before chatting", UIParent.alpha == 0 and cvars.chatBubbles == "0")
local chatBox = { text = "" }
function chatBox:GetText() return self.text end
typingIn = chatBox
step(0.5)
check("typing brings the HUD and chat bubbles back", UIParent.alpha == 1 and cvars.chatBubbles == "1")
step(9.5)
chatBox.text = "hi"
step(0.5)
typingIn = nil
step(1.5)
check("after sending, it stays up for the idle time", UIParent.alpha == 1)
step(5)
check("then hides again", UIParent.alpha == 0)

-- A chat box or window left open keeps the HUD only until the away time
chatBox.text = ""
typingIn = chatBox
step(0.5)
check("opening the chat box brings it back", UIParent.alpha == 1)
step(30)
check("left open without typing, it stays like any open window", UIParent.alpha == 1)
HUDFadeDB.awayMinutes = 2
step(91)
check("but hides once you have been away 2 min", UIParent.alpha == 0)
check("/hudfade why says you are away",
	table.concat(HUDFade.Explain(), " "):find("Away for 2 min", 1, true) ~= nil)
typingIn = nil
HUDFadeDB.idleSeconds = 0
keyDown("W")
keyUp("W")
step(0.5)
check("a key brings it back", UIParent.alpha == 1)
step(119)
check("with Hide when idle at Never, it stays until the away time", UIParent.alpha == 1)
step(2)
check("and hides once you have been away", UIParent.alpha == 0)
HUDFadeDB.idleSeconds = 5
HUDFadeDB.awayMinutes = 10

-- Opening a window counts as input, so the HUD stays for the idle time after it closes
step(1)
local map = CreateFrame("Frame", "WorldMapFrame")
step(0.5)
check("opening the map brings the HUD back", UIParent.alpha == 1)
step(2)
map:Hide()
step(2)
check("after closing it, the HUD stays for the idle time", UIParent.alpha == 1)
step(4)
check("then hides", UIParent.alpha == 0)
HUDFadeDB.awayMinutes = 2
step(120)
map:Show()
step(0.5)
check("a window that opens while you are away leaves it hidden", UIParent.alpha == 0)
map:Hide()
HUDFadeDB.awayMinutes = 10
step(0.5)

-- Windows the list doesn't name: any the game's window manager places, and Immersion's dialogue
UIPanelWindows = { NewBlizzardFrame = { area = "left" }, NotLoadedFrame = { area = "center" } }
local panel = CreateFrame("Frame", "NewBlizzardFrame")
step(0.5)
check("a window the game places itself brings the HUD back", UIParent.alpha == 1)
panel:Hide()
step(7)
check("hidden again after it closes", UIParent.alpha == 0)
local immersion = CreateFrame("Frame", "ImmersionFrame", UIParent)
step(0.5)
check("Immersion's dialogue counts as a window", UIParent.alpha == 1)
immersion:Hide()
step(7)
check("hidden again after the dialogue", UIParent.alpha == 0)
ImmersionSetup = { hideui = true }
immersion:Show()
UIParent:SetAlpha(0) -- Immersion's own fade of the UI, still running
step(0.1)
UIParent:SetAlpha(0) -- its last step
step(1)
check("with Immersion's Hide interface on, its own fade keeps the UI hidden while you talk", UIParent.alpha == 0)
immersion:Hide()
UIParent:SetAlpha(1) -- Immersion fading the UI back in
ImmersionSetup = nil
step(2)
check("and the UI is back after the dialogue", UIParent.alpha == 1)
step(5)
check("until the idle time", UIParent.alpha == 0)

-- Helper frames addons add to the Escape list. WIM's has no parent and no size and is always shown; its own
-- IsShown says whether a whisper window is open.
local wim = CreateFrame("Frame", "WIM_SpecialWindowMonitor")
function wim:GetParent() return nil end
function wim:GetWidth() return 0 end
function wim:GetHeight() return 0 end
local whisperOpen = false
function wim:IsShown() return whisperOpen and 1 or nil end
table.insert(UISpecialFrames, "WIM_SpecialWindowMonitor")
step(0.5)
check("WIM's helper frame is not a window", UIParent.alpha == 0)
whisperOpen = true
step(0.5)
check("a WIM whisper window is chat, so it leaves the HUD hidden too", UIParent.alpha == 0)
whisperOpen = false

-- EllesmereUI's helper sits under UIParent with no size, shown only while one of its windows is open
local euiProxy = CreateFrame("Frame", "EllesmereUI_EscapeProxy", UIParent)
function euiProxy:GetWidth() return 0 end
function euiProxy:GetHeight() return 0 end
euiProxy:Hide()
table.insert(UISpecialFrames, "EllesmereUI_EscapeProxy")
step(0.5)
check("EllesmereUI's helper, hidden, leaves the HUD hidden", UIParent.alpha == 0)
euiProxy:Show()
step(0.5)
check("shown for an EllesmereUI window, it brings the HUD back", UIParent.alpha == 1)
euiProxy:Hide()
step(7)
check("hidden again after that window closes", UIParent.alpha == 0)

-- Escape asks a frame's IsShown, so an addon's own IsShown decides whether its frame counts as open
local escMonitor = CreateFrame("Frame", "SomeAddonEscapeMonitor", UIParent)
local monitorOpen = false
function escMonitor:IsShown() return monitorOpen end
table.insert(UISpecialFrames, "SomeAddonEscapeMonitor")
step(0.5)
check("a shown frame whose own IsShown says closed is not a window", UIParent.alpha == 0)
monitorOpen = true
step(0.5)
check("once it says open, it brings the HUD back", UIParent.alpha == 1)
monitorOpen = false
escMonitor:Hide()
step(7)
check("hidden again once it closes", UIParent.alpha == 0)

-- DynamicCam fading the UI in a situation, here at a mailbox: it eases UIParent, holding each step with its hook
local function dcEase(to)
	local from, peak = UIParent.alpha, 0
	if from == to then return peak end
	for i = 1, 5 do
		local x = from + (to - from) * i / 5
		UIParent.ludius_intendedUIParentAlpha = x ~= 1 and x or nil
		UIParent:SetAlpha(x)
		peak = math.max(peak, UIParent.alpha)
		step(0.1)
		peak = math.max(peak, UIParent.alpha)
	end
	return peak
end
local function dcEnter(opacity)
	if rawget(UIParent, "ludius_alphaBeforeFadeOut") == nil then UIParent.ludius_alphaBeforeFadeOut = UIParent.alpha end
	dcEase(opacity)
end
local function dcLeave() -- returns the highest opacity the UI showed on the way
	local peak = dcEase(rawget(UIParent, "ludius_alphaBeforeFadeOut"))
	UIParent.ludius_alphaBeforeFadeOut, UIParent.ludius_intendedUIParentAlpha = nil, nil
	return peak
end
local function near(a, b) return math.abs(a - b) < 0.01 end

local mail = CreateFrame("Frame", "MailFrame")
step(0.5)
dcEnter(0.3)
step(1)
check("DynamicCam: its dim applies while the HUD is up", near(UIParent.alpha, 0.3))
check("DynamicCam: portraits dim with it", near(model.malpha, 0.3))
check("DynamicCam: why says it dims the HUD",
	table.concat(HUDFade.Explain(), "\n"):find("dims it to 30%", 1, true) ~= nil)
mail:Hide()
dcLeave()
step(0.5)
check("DynamicCam: the HUD is fully back after its situation", UIParent.alpha == 1 and model.malpha == 1)
step(7)
check("DynamicCam: and idle hides it as usual", UIParent.alpha == 0)
mail:Show()
dcEnter(0.3) -- DynamicCam reacting first remembers the hidden UI as where to return
step(1)
check("DynamicCam: mailbox opened while hidden comes up to its dim", near(UIParent.alpha, 0.3))
mail:Hide()
dcLeave()
step(0.2)
check("DynamicCam: and the HUD is back after, not left hidden", UIParent.alpha == 1)
mail:Show()
step(0.5)
dcEnter(0.3)
step(1)
HUDFade.Hide()
step(2)
check("DynamicCam: the hide key takes the UI below its dim", UIParent.alpha == 0 and model.malpha == 0)
GameTooltip.ignoring = true
GameTooltip:Show()
check("DynamicCam: a tooltip it keeps stays closed while the HUD is hidden", GameTooltip.shown == false)
HUDFade.Show()
step(0.5)
check("DynamicCam: showing again comes back to its dim, not above it",
	near(UIParent.alpha, 0.3) and near(model.malpha, 0.3))
GameTooltip:Show()
check("DynamicCam: and its tooltip opens as usual", GameTooltip.shown == true)
GameTooltip:Hide()
GameTooltip.ignoring = false
HUDFade.Hide()
step(2)
mail:Hide()
local peak = dcLeave()
check("DynamicCam: no flash when its situation ends while hidden", peak < 0.01 and UIParent.alpha == 0)
HUDFade.Show()
step(0.5)
check("DynamicCam: the key brings the HUD back after", UIParent.alpha == 1)
step(7)

-- Mouse moving off: the mouse keeps the HUD up, but only keys bring it back once idle
HUDFadeDB.mouseWakes = false
step(7)
check("idle-hidden", UIParent.alpha == 0)
moveMouse()
step(0.5)
check("mouse wake off: moving the mouse leaves it hidden", UIParent.alpha == 0)
keyDown("W")
keyUp("W")
step(0.5)
check("a movement key brings it back", UIParent.alpha == 1)
for _ = 1, 8 do
	moveMouse()
	step(1)
end
check("while it is up, using the mouse keeps it up", UIParent.alpha == 1)
HUDFadeDB.mouseWakes = true

-- Dying brings the HUD up once, then idle hides it again while you stay dead
step(7)
check("idle-hidden before dying", UIParent.alpha == 0)
dead = true
local deathPopup = CreateFrame("Frame", "StaticPopup1")
deathPopup.which = "DEATH"
fire("PLAYER_DEAD")
step(0.5)
check("dying brings the HUD back", UIParent.alpha == 1)
check("why says you died", table.concat(HUDFade.Explain(), "\n"):find("idling") ~= nil)
step(6)
check("still dead, Release Spirit popup up: hides again after the idle time", UIParent.alpha == 0)
moveMouse()
step(0.5)
check("a mouse move while dead shows it as usual", UIParent.alpha == 1)
deathPopup:Hide()
dead = false
step(6)
check("as a ghost idle works as usual", UIParent.alpha == 0)

HUDFade.Show()
step(0.5)
HUDFade.Hide()
step(2)
check("hidden with the key", UIParent.alpha == 0)
dead = true
deathPopup:Show()
fire("PLAYER_DEAD")
step(0.5)
check("dying shows it even after hiding it with the key", UIParent.alpha == 1)
check("why lists it", table.concat(HUDFade.Explain(), "\n"):find("Death") ~= nil)
step(6)
check("and it hides again after the idle time", UIParent.alpha == 0)

HUDFadeDB.showDead = false
dead = false
deathPopup:Hide()
HUDFade.Show()
step(7)
dead = true
fire("PLAYER_DEAD")
step(0.5)
check("'You die' off: dying while idle-hidden keeps it hidden", UIParent.alpha == 0)
dead = false
HUDFadeDB.showDead = true
moveMouse()
step(0.5)

-- /hudfade why
local function why()
	local out = {}
	print = function(s) out[#out + 1] = s end
	SlashCmdList.HUDFADE("why")
	step(0.6)
	print = realPrint
	return table.concat(out, "\n")
end
moveMouse()
step(2.4)
local w = why()
check("why: enabled, idle progress", w:find("Enabled", 1, true)
	and w:find("HUD visible due to: Not enough time idling (2/5s)", 1, true))
step(5)
w = why()
check("why: hidden by idle", w:find("HUD hidden due to: Idle for", 1, true) and not w:find("Pointer", 1, true))
HUDFadeDB.showTarget = true
setTarget(true)
step(0.5)
w = why()
check("why: several causes on their own lines",
	w:find("HUD visible due to:\n   - Target\n   - Not enough time idling", 1, true))
setTarget(false)
HUDFadeDB.idleSeconds = 0
step(0.2)
w = why()
check("why: idle set to Never", w:find("HUD visible due to: Hide when idle is set to Never", 1, true))
HUDFadeDB.idleSeconds = 5
HUDFade.SetEnabled(false)
w = why()
check("why: disabled", w:find("Disabled", 1, true) and not w:find("visible due to", 1, true))
HUDFade.SetEnabled(true)

-- Hiding without a hitch: names go at the end of the fade, frames are scanned in the background
local function newModel(parent)
	local m = CreateFrame("PlayerModel", nil, parent)
	m.malpha = 1
	function m:SetModelAlpha(a) self.malpha = a end
	function m:GetModelAlpha() return self.malpha end
	return m
end

HUDFade.Show()
step(0.5)
local late = newModel(UIParent)
HUDFade.Hide()
step(0.3)
check("names stay on during the fade", cvars.UnitNameNPC == "1")
step(1.0)
check("names off once the fade ends", cvars.UnitNameNPC == "0")
step(0.2)
check("nameplates off a moment after", cvars.nameplateShowEnemies == "0")
check("hiding does not scan every frame at once (new model not seen yet)", late.malpha == 1)
HUDFade.Show()
step(20)
HUDFade.Hide()
step(1.5)
check("background scan finds frames made later", late.malpha == 0)

-- A portrait an addon creates on first use while the HUD is hidden (EllesmereUI's target portrait)
HUDFade.Hide()
step(1.5)
local lazy = newModel(UIParent)
fire("PLAYER_TARGET_CHANGED")
step(2)
check("a portrait made while hidden is found and faded within seconds", lazy.malpha == 0)
HUDFade.Show()
step(0.5)
check("and restored when the HUD comes back", lazy.malpha == 1)

-- Faded the moment it is given a unit, without waiting for a scan
HUDFade.Hide()
step(1.5)
local given = newModel(UIParent)
given:SetUnit("target")
check("a portrait given a unit while hidden is faded at once", given.malpha == 0)
local loose = newModel(nil)
loose:SetUnit("target")
check("a model outside the UI is left alone", loose.malpha == 1)
HUDFade.Show()
step(0.5)
check("and restored when the HUD comes back", given.malpha == 1)

-- A portrait whose addon sets its alpha while the HUD is hidden (ElvUI, whenever its unit frame's alpha changes)
HUDFade.Hide()
step(1.5)
local elvPortrait = CreateFrame("PlayerModel", nil, UIParent)
elvPortrait:SetUnit("player")
elvPortrait:SetModelAlpha(0.8)
check("a portrait its addon resets while hidden is faded again at once, without a blink", elvPortrait.malpha == 0)
HUDFade.Show()
step(0.5)
check("and comes back at the alpha its addon gave it", elvPortrait.malpha == 0.8)

-- Textures and text that ignore the UI's opacity (Everchat's chat tabs) fade too, from the moment their addon says so
local function seen(o) -- how opaque it looks: its own alpha (or its animation's) times its parents'
	local a = rawget(o, "animAlpha") or o.alpha
	local p = rawget(o, "ignoring") ~= true and o.parent
	while p do
		a = a * p.alpha
		if rawget(p, "ignoring") == true or p == UIParent then break end
		p = p.parent
	end
	return a
end
local tabButton = CreateFrame("Button", nil, UIParent)
tabButton.alpha = 0.4 -- the game fades chat tabs, so Everchat lifts the tab's text and art out of that
local tabText = tabButton:CreateFontString()
tabText:SetIgnoreParentAlpha(true)
local unreadGlow = tabButton:CreateTexture()
unreadGlow:SetIgnoreParentAlpha(true)
unreadGlow.animAlpha = 0.6 -- an alpha animation playing, which overrides any alpha set on it
local floating = CreateFrame("Frame") -- not part of the UI
local floatingText = floating:CreateFontString()
floatingText:SetIgnoreParentAlpha(true)
local laterPanel = CreateFrame("Frame")
local laterText = laterPanel:CreateFontString()
laterText:SetIgnoreParentAlpha(true)
laterPanel.parent = UIParent -- its addon places it in the UI right after
local guarded = tabButton:CreateTexture()
guarded:SetIgnoreParentAlpha(true)
-- Like DynamicCam's guard on the minimap: puts the setting straight back
hooksecurefunc(guarded, "SetIgnoreParentAlpha", function(self, on)
	if not on then self:SetIgnoreParentAlpha(true) end
end)
step(0.1)
check("text that ignores the UI's opacity shows as usual while the HUD is up", seen(tabText) == 1)
HUDFade.Hide()
step(0.5)
check("it fades with the HUD", seen(tabText) > 0 and seen(tabText) < 1)
step(1)
check("and is gone once the HUD is hidden", seen(tabText) == 0)
check("so is a texture whose alpha animation plays on", seen(unreadGlow) == 0)
check("and one its addon placed in the UI right after", seen(laterText) == 0)
check("one outside the UI is left alone", floatingText.alpha == 1 and floatingText.ignoring == true)
check("one whose addon keeps it apart is still faded, without a tug of war",
	guarded.alpha == 0 and guarded.ignoring == true)
tabText:SetAlpha(0.9) -- its addon lights the tab while the HUD is hidden
check("its addon changing its opacity while hidden doesn't bring it back", seen(tabText) == 0)
HUDFade.Show()
step(0.5)
check("back with the HUD, at the opacity its addon gave it and apart from the tab's again",
	seen(tabText) == 0.9 and tabText.ignoring == true)
check("the animated one too", seen(unreadGlow) == 0.6 and unreadGlow.ignoring == true and unreadGlow.alpha == 1)
check("and the one its addon keeps apart", guarded.alpha == 1 and seen(laterText) == 1)
local secureGlow = tabButton:CreateTexture()
function secureGlow:IsProtected() return true end
secureGlow:SetIgnoreParentAlpha(true)
HUDFade.Hide()
step(1.5)
lockdown = true
HUDFade.Show()
step(0.5)
check("a protected one can't get its setting back in combat, so it shows with the UI",
	secureGlow.ignoring == false and seen(secureGlow) == 0.4)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
check("it gets it back once combat ends", secureGlow.ignoring == true and seen(secureGlow) == 1)
HUDFadeDB.hiddenAlpha = 0.5
HUDFade.Hide()
step(1.5)
check("with the HUD dimmed rather than hidden, it dims with it", near(tabText.alpha, 0.45) and tabText.ignoring == true)
tabText:SetAlpha(0.8)
check("and its addon's changes are dimmed at once, without a blink", near(tabText.alpha, 0.4))
HUDFade.Show()
step(0.5)
check("back to its addon's opacity", tabText.alpha == 0.8)
HUDFadeDB.hiddenAlpha = 0
tabText:SetIgnoreParentAlpha(false) -- its addon lets it follow the tab again
HUDFade.Hide()
step(1.5)
check("once its addon puts it back under the UI's opacity, it is left alone",
	tabText.alpha == 0.8 and tabText.ignoring == false)
HUDFade.Show()
step(0.5)

-- Pixel shift
local function atRest() return select(1, uiOffset()) == 0 and select(2, uiOffset()) == 0 end
local function shiftUntil(done) repeat HUDFade.ShiftNow() until done() end
local function shifted() return select(1, uiOffset()) ~= 0 end
local DEFAULT_POINTS = { { "TOPLEFT", nil, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", nil, "BOTTOMRIGHT", 0, 0 } }
local function exactlyBack()
	local p = UIParent.points
	return #p == 2 and p[1][4] == 0 and p[1][5] == 0 and p[2][4] == 0 and p[2][5] == 0
end

check("pixel shift off by default", atRest())
SlashCmdList.HUDFADE("shift on")
step(1.1)
local visited, nonzero = {}, false
for _ = 1, 9 do
	HUDFade.ShiftNow()
	local x, y = uiOffset()
	visited[x .. "," .. y] = true
	if x ~= 0 or y ~= 0 then nonzero = true end
end
local spots = 0
for _ in pairs(visited) do spots = spots + 1 end
check("shift walks the 9 spots of the circle", spots == 9 and nonzero and visited["2,0"] and visited["-2,-2"])
check("kept the distance in from every edge",
	select(1, uiInset()) == 2 and select(2, uiInset()) == 2 and #UIParent.points == 2)
local inside = true
for _ = 1, 9 do
	HUDFade.ShiftNow()
	local a, b = UIParent.points[1], UIParent.points[2]
	if a[4] < 0 or a[5] > 0 or b[4] > 0 or b[5] < 0 then inside = false end
end
check("never past a screen edge on any spot", inside)

shiftUntil(function() return select(1, uiOffset()) == 2 end)
lockdown = true
HUDFade.ShiftNow()
step(1.1)
check("no move during combat", select(1, uiOffset()) == 2)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
step(0.1)
check("moves on after combat", select(1, uiOffset()) ~= 2 or select(2, uiOffset()) ~= 0)
HUDFadeDB.shiftPixels = 1
step(1.1)
local x1, y1 = uiOffset()
check("distance follows the setting", math.abs(x1) <= 1 and math.abs(y1) <= 1)

EditModeManagerFrame = CreateFrame("Frame", "EditModeManagerFrame")
step(1.1)
check("back in place while Edit Mode is open", atRest())
EditModeManagerFrame:Hide()
HUDFade.ShiftNow()
shiftUntil(shifted)
EllesmereUI = { _unlockModeSessionActive = true }
function EllesmereUI:IsUnlockModeActive() return self._unlockModeSessionActive == true end
step(1.1)
check("back in place while EllesmereUI's unlock mode is open", select(1, uiOffset()) == 0 and select(1, uiInset()) == 0)
EllesmereUI._unlockModeSessionActive = false
shiftUntil(shifted)
ElvUI = { { ConfigurationMode = true } }
step(1.1)
check("back in place while ElvUI's movers are out", select(1, uiOffset()) == 0 and select(1, uiInset()) == 0)
check("/hudfade why names ElvUI's movers", table.concat(HUDFade.Explain(), " "):find("ElvUI movers", 1, true) ~= nil)
ElvUI[1].ConfigurationMode = false
shiftUntil(shifted)
Bartender4 = { Locked = false }
step(1.1)
check("back in place while Bartender4's bars are unlocked", select(1, uiOffset()) == 0 and select(1, uiInset()) == 0)
Bartender4.Locked = true
shiftUntil(shifted)
Dominos = { locked = false }
function Dominos:Locked() return self.locked end
step(1.1)
check("back in place while Dominos' bars are unlocked", select(1, uiOffset()) == 0 and select(1, uiInset()) == 0)
Dominos.locked = true
shiftUntil(shifted)

-- EllesmereUI places an anchored element (its cast bar under the player frame) counting from the screen corner
local placed, listeners = {}, {}
EllesmereUI.SetFramePoint = function(f, p, rel, rp, x, y) placed[f] = { p, rel, rp, x, y } end
function EllesmereUI:RegisterUnlockModeListener(owner, fn) listeners[owner] = fn end
local castbar, freeBar, playerFrame = CreateFrame("Frame"), CreateFrame("Frame"), CreateFrame("Frame")
function castbar:GetEffectiveScale() return 0.5 end
EllesmereUI._unlockRegisteredElements = {
	playerCastbar = { getFrame = function() return castbar end },
	freeBar = { getFrame = function() return freeBar end },
}
EllesmereUIDB = { unlockAnchors = { playerCastbar = { target = "player", side = "BOTTOM" } } }
shiftUntil(function() return select(1, uiOffset()) == 1 and select(2, uiOffset()) == 1 end)
EllesmereUI.SetFramePoint(castbar, "CENTER", UIParent, "CENTER", 100, -50)
EllesmereUI.SetFramePoint(freeBar, "CENTER", UIParent, "CENTER", 100, -50)
check("an anchored EllesmereUI element doesn't get the shift twice",
	placed[castbar][4] == 96 and placed[castbar][5] == -54)
check("other EllesmereUI placements are left as asked", placed[freeBar][4] == 100 and placed[freeBar][5] == -50)
EllesmereUI.SetFramePoint(castbar, "TOP", playerFrame, "BOTTOM", 3, 4)
check("an element hung off another frame is left as asked", placed[castbar][4] == 3 and placed[castbar][5] == 4)
EllesmereUI._unlockModeSessionActive = true
if listeners.HUDFade then listeners.HUDFade(true) end
check("EllesmereUI's unlock mode gets the interface back the moment it opens",
	select(1, uiOffset()) == 0 and select(1, uiInset()) == 0)
EllesmereUI.SetFramePoint(castbar, "CENTER", UIParent, "CENTER", 100, -50)
check("nothing taken out while the interface is in its place",
	placed[castbar][4] == 100 and placed[castbar][5] == -50)
EllesmereUI._unlockModeSessionActive = false
shiftUntil(shifted)
SlashCmdList.HUDFADE("off")
check("addon off puts the interface back", atRest())
SlashCmdList.HUDFADE("on")
shiftUntil(shifted)

-- Another addon keeps putting it back: step aside
for _ = 1, 3 do
	UIParent.points = { DEFAULT_POINTS[1], DEFAULT_POINTS[2] }
	HUDFade.ShiftNow()
end
UIParent.points = { DEFAULT_POINTS[1], DEFAULT_POINTS[2] }
step(1.1)
check("gives up after another addon fights it 3 times",
	select(1, uiOffset()) == 0 and HUDFade.ShiftStatus():find("stopped", 1, true))
SlashCmdList.HUDFADE("shift on")
shiftUntil(shifted)
check("/hudfade shift on tries again", shifted())

-- Arranging frames counts as an open window: only the away time hides the HUD then
step(7)
check("idle-hidden before arranging frames", UIParent.alpha == 0)
EllesmereUI._unlockModeSessionActive = true
step(0.5)
check("EllesmereUI's unlock mode brings the HUD back like a window", UIParent.alpha == 1)
step(30)
check("and keeps it visible while you arrange frames", UIParent.alpha == 1)
check("/hudfade why names unlock mode",
	table.concat(HUDFade.Explain(), " "):find("EllesmereUI unlock mode", 1, true) ~= nil)
HUDFadeDB.awayMinutes = 2
step(91)
check("until the away time", UIParent.alpha == 0)
EllesmereUI._unlockModeSessionActive = false
HUDFadeDB.awayMinutes = 10

-- Logout and turning pixel shift off put everything back
HUDFade.Hide()
moveMouse()
step(3)
fire("PLAYER_LOGOUT")
check("logout puts the interface back exactly", exactlyBack())
step(1.1)
shiftUntil(shifted)
SlashCmdList.HUDFADE("shift off")
check("turning it off puts the interface back exactly", exactlyBack())
fire("PLAYER_LOGOUT")
check("logout restores cvars",
	cvars.UnitNameNPC == "1" and cvars.nameplateShowEnemies == "1" and next(HUDFadeDB.restore) == nil)
SlashCmdList.HUDFADE("reset")

-- Presets
check("defaults are the Everything preset", HUDFade.CurrentPreset() == 1 and HUDFade.PRESETS[1].name == "Everything")
HUDFade.ApplyPreset(2)
check("Blizzard: names and the circle stay, nameplates go",
	HUDFadeDB.hideNames == false and HUDFadeDB.hideOutline == false and HUDFadeDB.hideNameplates == true
	and HUDFade.CurrentPreset() == 2)
HUDFade.Show()
step(0.5)
HUDFade.Hide()
step(2)
check("with it, hiding leaves names, the circle and damage numbers but takes nameplates", UIParent.alpha == 0
	and cvars.UnitNameNPC == "1" and cvars.Outline == "2" and cvars.floatingCombatTextCombatDamage_v2 == "1"
	and cvars.nameplateShowEnemies == "0")
HUDFade.Show()
step(0.5)
HUDFadeDB.hideNameplates = false
check("changing a box by hand makes it Custom", HUDFade.CurrentPreset() == nil)
SlashCmdList.HUDFADE("reset")
check("reset is the Everything preset again", HUDFade.CurrentPreset() == 1)

-- The settings pages build (font strings and templates are stubs here)
local function stubObject() return setmetatable({}, { __index = stubMethod }) end
for _, f in ipairs(frames) do rawset(f, "CreateFontString", stubObject) end
local realCreate = CreateFrame
local templates = {}
local presetMenu
local dropdowns = {}
local copyBoxes = {}
CreateFrame = function(kind, name, parent, template)
	if template then templates[#templates + 1] = template end
	if template == "ScrollFrameTemplate" then error("no such template") end -- the fallback must cope
	local f = realCreate(kind, name, parent)
	rawset(f, "CreateFontString", stubObject)
	if template == "WowStyle1DropdownTemplate" then
		presetMenu = presetMenu or f -- the main page's comes first
		dropdowns[#dropdowns + 1] = f
		rawset(f, "SetupMenu", function(self, gen) self.gen = gen end)
	end
	if template == "InputBoxTemplate" then
		copyBoxes[#copyBoxes + 1] = f
		rawset(f, "SetText", function(self, text) self.text = text end)
	end
	return f
end
local pages = {}
for _, f in ipairs(frames) do
	if f.scripts.OnShow and f ~= GameTooltip then pages[#pages + 1] = f end
end
local ok, err = pcall(function()
	for _, f in ipairs(pages) do f.scripts.OnShow(f) end
end)
check("settings pages build without errors (" .. tostring(err) .. ")", ok and #pages == 3)
check("the main page scrolls (falls back to the older scroll template)",
	table.concat(templates, " "):find("UIPanelScrollFrameTemplate") ~= nil)

local radios = {}
if presetMenu and presetMenu.gen then
	presetMenu.gen(presetMenu, {
		CreateRadio = function(_, text, isSel, setSel)
			radios[#radios + 1] = { text = text, isSel = isSel, setSel = setSel }
		end,
	})
end
check("the preset menu lists both presets",
	#radios == 2 and radios[1].text == "Everything" and radios[1].isSel() == true)
if #radios == 2 then radios[2].setSel() end
check("choosing one in the menu applies it",
	HUDFade.CurrentPreset() == 2 and HUDFadeDB.hideNames == false and radios[2].isSel() == true)
SlashCmdList.HUDFADE("reset")

-- The Elements page: a menu per element
local function radiosOf(dd)
	local list = {}
	dd.gen(dd, {
		CreateRadio = function(_, text, isSel, setSel) list[#list + 1] = { text = text, isSel = isSel, setSel = setSel } end,
	})
	return list
end
local barMenu, noticeMenu
for _, dd in ipairs(dropdowns) do
	local r = dd.gen and radiosOf(dd) or {}
	if not barMenu and #r == 3 and r[2].text == "Shown on mouseover" then barMenu = r end
	if not noticeMenu and #r == 2 and r[2].text == "Always visible" then noticeMenu = r end
end
check("element menus offer Hidden, Shown on mouseover and Always visible",
	barMenu and barMenu[1].text == "Hidden" and barMenu[1].isSel() == true and barMenu[3].text == "Always visible")
check("notifications offer only Hidden and Always visible", noticeMenu ~= nil)
if barMenu then barMenu[2].setSel() end
check("choosing one saves it for that element", HUDFadeDB.elements.bars == "hover" and barMenu[2].isSel() == true)
SlashCmdList.HUDFADE("reset")
check("reset puts every element back to Hidden", next(HUDFadeDB.elements) == nil)

-- Help and feedback addresses
local pageBox = copyBoxes[1]
check("the settings show the addon page and issues addresses",
	pageBox.text:find("curseforge") ~= nil and copyBoxes[2].text:find("/issues") ~= nil)
local nameBox = copyBoxes[3] -- the Elements page's box for adding a frame by name
pageBox:SetText("typed over")
pageBox.scripts.OnTextChanged(pageBox, true)
check("typing in an address box puts the address back", pageBox.text:find("curseforge") ~= nil)
CreateFrame = realCreate

-- Sliders: the idle timer moves a second at a time, the AFK timer a minute at a time
do
	local sliders = {}
	for _, f in ipairs(frames) do
		if f.scripts.OnValueChanged then sliders[#sliders + 1] = f end
	end
	local sliderFor = {} -- setting -> the first slider that saves it
	for _, f in ipairs(sliders) do
		local before = {}
		for k, v in pairs(HUDFadeDB) do before[k] = v end
		f.scripts.OnValueChanged(f, 7)
		for k, v in pairs(HUDFadeDB) do
			if v ~= before[k] and not sliderFor[k] then sliderFor[k] = f end
		end
	end
	check("the idle and AFK sliders move in steps of one", HUDFadeDB.idleSeconds == 7 and HUDFadeDB.awayMinutes == 7)

	-- Typing a value: click it, type, press Enter
	for _, f in ipairs(sliders) do
		f.SetValue = function(self, v) self.scripts.OnValueChanged(self, v) end -- the game runs it for code too
	end
	local function typeInto(s, text, key)
		s.valueButton.scripts.OnClick(s.valueButton)
		local box
		for _, f in ipairs(frames) do
			if f.owner == s then box = f end
		end
		box.GetText = function() return text end
		box.ClearFocus = function(self) self.scripts.OnEditFocusLost(self) end
		box.scripts[key or "OnEnterPressed"](box)
	end
	typeInto(sliderFor.idleSeconds, "7,5")
	check("typing 7,5 sets 7.5 s, between the slider's steps", HUDFadeDB.idleSeconds == 7.5)
	typeInto(sliderFor.idleSeconds, "45", "OnEscapePressed")
	check("Escape keeps the old value", HUDFadeDB.idleSeconds == 7.5)
	typeInto(sliderFor.idleSeconds, "soon")
	check("so does something that isn't a number", HUDFadeDB.idleSeconds == 7.5)
	typeInto(sliderFor.idleSeconds, "2.25 s")
	check("a unit after the number is fine, and seconds keep one decimal", HUDFadeDB.idleSeconds == 2.3)
	typeInto(sliderFor.awayMinutes, "90")
	check("a typed value can go past the slider's end", HUDFadeDB.awayMinutes == 90)
	typeInto(sliderFor.awayMinutes, "99999")
	check("up to a limit", HUDFadeDB.awayMinutes == 1440)
	typeInto(sliderFor.hiddenAlpha, "12")
	check("a typed percentage is saved as a share", HUDFadeDB.hiddenAlpha == 0.12)
	typeInto(sliderFor.panSeconds, "150")
	check("the pan speed can sit between the slider's stops", HUDFadeDB.panSeconds == 150)
	for _, f in ipairs(sliders) do
		f.SetValue = nil
		f.scripts.OnValueChanged(f, 3)
	end
	HUDFadeDB.awayMinutes = 10
end

-- Minimap button and addon compartment
check("the minimap button is registered and shown",
	icon.name == "HUDFade" and icon.shown and icon.db == HUDFadeDB.minimap)
local tipLines = {}
local fakeTip = {}
function fakeTip:AddDoubleLine(left, right) tipLines[#tipLines + 1] = left .. ": " .. right end
icon.obj.OnTooltipShow(fakeTip)
check("its tooltip lists the clicks", table.concat(tipLines, ", "):find("Right-click: Turn off", 1, true) ~= nil)
local opened = 0
local realOpen = HUDFade.OpenOptions
HUDFade.OpenOptions = function() opened = opened + 1 end
icon.obj.OnClick(nil, "LeftButton")
check("left-click opens the settings", opened == 1)
tipLines = {}
local minimapButton = newFrame()
function minimapButton:IsMouseOver() return true end
function minimapButton:GetScript() return function() icon.obj.OnTooltipShow(fakeTip) end end
icon.obj.OnClick(minimapButton, "RightButton")
check("right-click turns HUD Fade off", HUDFadeDB.enabled == false)
check("and the tooltip under the mouse shows it", table.concat(tipLines, ", "):find("HUD Fade: Off", 1, true) ~= nil)
HUDFade_OnCompartmentClick("HUDFade", { buttonName = "RightButton" })
check("right-click in the addon compartment turns it back on", HUDFadeDB.enabled == true)
HUDFade_OnCompartmentClick("HUDFade", "LeftButton")
check("the addon compartment opens the settings too", opened == 2)
HUDFade.OpenOptions = realOpen
local shotsBefore = shots
shiftDown = true
icon.obj.OnClick(nil, "LeftButton")
shiftDown = false
step(0.3)
check("shift-click takes a screenshot without the HUD", shots == shotsBefore + 1)
fire("SCREENSHOT_SUCCEEDED")
step(0.5)
SlashCmdList.HUDFADE("minimap")
check("/hudfade minimap hides the button", not icon.shown and HUDFadeDB.minimap.hide == true)
SlashCmdList.HUDFADE("reset")
check("reset shows it again", icon.shown and HUDFadeDB.minimap.hide == false)

-- Nameplates (EllesmereUI's names among them) follow the fade, then the nameplate CVars take them away.
-- The game owns each nameplate's own opacity (distance fade), so the frames inside it are faded.
HUDFade.Show()
step(1)
local plate = newFrame()
plate.alpha = 0.6 -- set by the game for distance
local name, dimmed = newFrame(), newFrame() -- e.g. Blizzard's name-only frame, an addon plate at 50%
dimmed.alpha = 0.5
plate.kids = { name, dimmed }
function plate:GetChildren() return unpack(self.kids) end
namePlates.nameplate1 = plate
fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check("a nameplate starts at full opacity", name.alpha == 1 and dimmed.alpha == 0.5)
HUDFade.Hide()
step(0.5)
check("halfway through the fade its frames are half faded", name.alpha > 0.2 and name.alpha < 0.8
	and math.abs(dimmed.alpha - name.alpha * 0.5) < 0.001)
check("the nameplate's own opacity is left to the game", plate.alpha == 0.6)
local latePart = newFrame() -- an addon builds its plate after we first saw the unit
plate.kids[3] = latePart
step(0.05)
check("a frame added mid-fade fades too", latePart.alpha > 0 and latePart.alpha < 0.8)
step(1)
check("it fades out with the HUD before the CVars take it away",
	name.alpha == 0 and dimmed.alpha == 0 and latePart.alpha == 0 and cvars.nameplateShowEnemies == "0")
fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
check("the game reuses it at its own opacity", name.alpha == 1 and dimmed.alpha == 0.5 and latePart.alpha == 1)
plate.kids[3] = nil
HUDFadeDB.showCombat = false
fire("PLAYER_REGEN_DISABLED")
lockdown = true
fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check("in combat the nameplate CVars come back, but with the HUD hidden the plates stay faded out",
	cvars.nameplateShowEnemies == "1" and name.alpha == 0 and dimmed.alpha == 0)
local castBar = newFrame() -- e.g. a cast bar an addon parents to the plate mid-fight
plate.kids[3] = castBar
step(0.2)
check("parts added to a plate while hidden are faded out too", castBar.alpha == 0)
name.alpha = 1 -- its addon resets it
step(0.2)
check("and a part its addon resets goes back to faded", name.alpha == 0)
HUDFade.Show()
step(0.1)
check("showing the HUD in combat fades the plates in with it", name.alpha > 0 and name.alpha < 1)
step(0.5)
check("and ends at full opacity", name.alpha == 1 and dimmed.alpha == 0.5 and castBar.alpha == 1)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
plate.kids[3] = nil
fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
HUDFadeDB.showCombat = true
HUDFade.Hide()
step(2)
HUDFade.Show()
fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
step(0.1)
check("a nameplate coming back fades in with the HUD", name.alpha > 0 and name.alpha < 1)
step(0.5)
check("and ends at full opacity", name.alpha == 1 and dimmed.alpha == 0.5)
local forbidden = newFrame()
function forbidden:IsForbidden() return true end
plate.kids[3] = forbidden
HUDFadeDB.hideNameplates = false
HUDFade.Hide()
step(0.5)
check("with nameplates not hidden, they don't fade", name.alpha == 1)
HUDFadeDB.hideNameplates = true
HUDFade.Show()
step(1)
HUDFade.Hide()
step(0.5)
check("a frame the game forbids is left alone", forbidden.alpha == 1 and name.alpha < 1)

-- Elements: parts of the HUD lifted out of its fade, always or while the mouse is over them or in a fight
plate.kids[3] = nil
HUDFade.Show()
step(1)
local E = HUDFade.Elements
local function elementFrame(frameName, parent)
	local f = CreateFrame("Frame", frameName, parent or UIParent)
	f.ignoring = false
	function f:IsIgnoringParentAlpha() return self.ignoring end
	function f:SetIgnoreParentAlpha(on) self.ignoring = on end
	function f:IsMouseOver() return self.over == true end
	return f
end
local chat = elementFrame("ChatFrame1")
local chatTab = elementFrame("ChatFrame1Tab", chat) -- inside the chat frame, so it goes with it
local chatLabel = chatTab:CreateFontString()
chatLabel:SetIgnoreParentAlpha(true)
local bar = elementFrame("MultiBarBottomLeft")
local barModel = newFrame("PlayerModel") -- a 3D model inside the bar
barModel.parent = bar
barModel.malpha = 1
barModel:SetUnit("player")
local euiBar, euiChat = elementFrame("EABBar_Bar2"), elementFrame()
local euiElements = EllesmereUI._unlockRegisteredElements
euiElements.Bar2 = { group = "Action Bars", getFrame = function() return euiBar end }
euiElements.ECHAT_MainChat = { group = "Chat", getFrame = function() return euiChat end }
-- EllesmereUI draws chat on a panel beside the chat frame, and places its tabs and border by other frames
local chatPanel, dock = elementFrame(), elementFrame("GeneralDockManager")
local tabStrip, panelBorder, barGlow = elementFrame(), elementFrame(), elementFrame()
local function placeBy(f, rel)
	function f:GetNumPoints() return 1 end
	function f:GetPoint() return "TOPLEFT", rel, "TOPLEFT", 0, 0 end
end
placeBy(tabStrip, dock)
placeBy(panelBorder, chatPanel)
placeBy(barGlow, bar)
EllesmereUI._chatCFD = function(cf) return cf == chat and { bg = chatPanel } or {} end
function UIParent:GetChildren() return chat, bar, euiBar, euiChat, chatPanel, dock, tabStrip, panelBorder, barGlow end
E.Refresh()

E.SetMode("chat", "show")
HUDFade.Hide()
check("an always visible element is lifted out before the fade starts",
	chat.ignoring == true and chat.alpha == 1 and euiChat.ignoring == true)
check("a frame inside it is left to follow it", chatTab.ignoring == false)
check("EllesmereUI's chat panel stays too", chatPanel.ignoring == true)
check("and so do its tabs and border, placed beside it", tabStrip.ignoring == true and panelBorder.ignoring == true)
check("but not a frame placed by another element", barGlow.ignoring == false)
check("other elements fade with the HUD", bar.ignoring == false and euiBar.ignoring == false)
step(1.5)
check("it stays while the rest of the HUD is hidden", UIParent.alpha == 0 and chat.ignoring == true and chat.alpha == 1)
check("text in it that ignores the UI's opacity stays too", chatLabel.alpha == 1 and chatLabel.ignoring == true)
local apart = table.concat(HUDFade.Explain(), " ")
check("/hudfade why lists it", apart:find("Chat (always visible)", 1, true) ~= nil)
HUDFade.Show()
step(0.1)
check("while the HUD fades back in it stays lifted",
	chat.ignoring == true and UIParent.alpha > 0 and UIParent.alpha < 1)
step(0.3)
check("once the HUD is back it follows the HUD again",
	chat.ignoring == false and chat.alpha == 1 and UIParent.alpha == 1)

E.SetMode("chat", "hide")
E.SetMode("bars", "hover")
HUDFade.Hide()
step(1.5)
check("a mouseover element is hidden until the mouse is over it",
	bar.ignoring == false and UIParent.alpha == 0 and barModel.malpha == 0)
check("a hidden element's text that ignores the UI's opacity is hidden too", seen(chatLabel) == 0)
bar.over = true
step(0.1)
check("with the mouse over its spot it fades in", bar.ignoring == true and bar.alpha > 0 and bar.alpha < 1)
check("only the bar under the mouse comes back", euiBar.ignoring == false)
step(0.2)
check("to its own look, 3D models inside it too", bar.alpha == 1 and barModel.malpha == 1)
local button = newFrame()
button.parent = bar
GameTooltip.owner = button
function GameTooltip:GetOwner() return self.owner end
function GameTooltip:SetIgnoreParentAlpha(on) self.ignoring = on end
GameTooltip:Show()
step(0.2)
check("a tooltip for a button in it shows too", GameTooltip.shown == true and GameTooltip.ignoring == true)
GameTooltip:Hide()
GameTooltip.scripts.OnHide(GameTooltip)
check("and goes back to normal when it closes", GameTooltip.ignoring == false)
GameTooltip.ignoring = true -- DynamicCam's Keep Tooltip
GameTooltip:Show()
check("a tooltip that already ignores the UI's opacity stays open over it too", GameTooltip.shown == true)
GameTooltip:Hide()
GameTooltip.ignoring = false
GameTooltip.owner = nil
bar.over = false
euiBar.over = true
step(0.5)
check("moving to another bar brings that one back", euiBar.ignoring == true and euiBar.alpha == 1)
check("while the first stays a moment after the mouse leaves", bar.ignoring == true and bar.alpha == 1)
step(1.0)
check("then fades out", bar.ignoring == true and bar.alpha < 1)
step(1.0)
check("and goes back to following the HUD, at its own opacity",
	bar.ignoring == false and bar.alpha == 1 and UIParent.alpha == 0 and barModel.malpha == 0)
check("the bar under the mouse stays", euiBar.ignoring == true and euiBar.alpha == 1)
euiBar.over = false
step(3)
check("until the mouse leaves it too", euiBar.ignoring == false and euiBar.alpha == 1)
HUDFadeDB.oneBarAtATime = false
bar.over = true
step(0.5)
check("with One bar at a time unticked, every bar comes back together",
	bar.ignoring == true and euiBar.ignoring == true)
bar.over = false
step(3)
check("and goes together", bar.ignoring == false and euiBar.ignoring == false)
HUDFadeDB.oneBarAtATime = true

-- Bartender4's bars are 1 px anchors: the overlay it shows while unlocked covers the buttons
local bt4Bar = elementFrame("BT4Bar1")
local bt4Overlay = elementFrame("BT4Bar1Overlay", bt4Bar)
bt4Overlay.bar = bt4Bar
bt4Bar.overlay = bt4Overlay
bt4Overlay:Hide()
local bt4Button = elementFrame("BT4Button1", bt4Bar)
local flyout = elementFrame(nil, bt4Button)
E.Refresh()
bt4Overlay.over = true
step(0.5)
check("a Bartender4 bar comes back with the mouse over its locked overlay",
	bt4Bar.ignoring == true and bt4Bar.alpha == 1)
check("and only that bar", bar.ignoring == false and euiBar.ignoring == false)
bt4Overlay.over = false
step(3)
check("and goes once the mouse leaves", bt4Bar.ignoring == false)
function GetMouseFoci() return { flyout } end
step(0.5)
check("a flyout opened from one of its buttons, beyond its spot, keeps it too", bt4Bar.ignoring == true)
function GetMouseFoci() return {} end -- the game world
step(3)
check("then over the game world it goes", bt4Bar.ignoring == false)
GetMouseFoci = nil

-- Mouseover tooltips: one for something in the game world opens over the hidden HUD while that row is Shown
local tipRow = E.SECTIONS[3].rows[#E.SECTIONS[3].rows]
check("Mouseover tooltips is an element with Hidden and Shown", tipRow.id == "tooltips" and #tipRow.modes == 2)
GameTooltip.owner = UIParent
GameTooltip:Show()
check("by default a tooltip for something in the world stays hidden with the HUD", GameTooltip.ignoring == false)
GameTooltip:Hide()
GameTooltip.scripts.OnHide(GameTooltip)
E.SetMode("tooltips", "show")
GameTooltip:Show()
check("shown, it opens over the hidden HUD", GameTooltip.ignoring == true and UIParent.alpha == 0)
step(0.5)
check("and stays open", GameTooltip.shown == true and GameTooltip.ignoring == true)
apart = table.concat(HUDFade.Explain(), " ")
check("/hudfade why says one is open", apart:find("Mouseover tooltips (one is open)", 1, true) ~= nil)
-- The game answers with a secret once an addon has changed the setting
local tipIgnoring = GameTooltip.IsIgnoringParentAlpha
function GameTooltip:IsIgnoringParentAlpha() return SECRET end
GameTooltip.owner = button
GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
check("taken over by a button on a hidden bar, it follows the HUD again", GameTooltip.ignoring == false)
step(0.2)
check("and stays open, hidden with the bar", GameTooltip.shown == true and GameTooltip.ignoring == false)
GameTooltip.owner = UIParent
GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
check("even with a secret answer, the next one for the world opens again", GameTooltip.ignoring == true)
GameTooltip:Hide()
GameTooltip.scripts.OnHide(GameTooltip)
check("closing it puts it back", GameTooltip.ignoring == false)
HUDFade.Show()
step(0.5)
GameTooltip:Show()
check("while the HUD is up, it is part of the HUD as usual", GameTooltip.ignoring == false)
HUDFade.Hide()
check("hiding the HUD with one open keeps it open", GameTooltip.ignoring == true)
HUDFade.CleanScreenshot()
check("a HUD-free screenshot leaves it out", GameTooltip.ignoring == false)
step(0.3)
fire("SCREENSHOT_SUCCEEDED")
step(0.5)
check("and it is back after", GameTooltip.ignoring == true)
E.SetMode("tooltips", "hide")
check("set back to Hidden, it goes with the HUD at once", GameTooltip.ignoring == false)
GameTooltip:Hide()
GameTooltip.scripts.OnHide(GameTooltip)
GameTooltip.IsIgnoringParentAlpha = tipIgnoring
GameTooltip.owner = nil

-- Loot rolls, countdowns and the game's score and power bars are elements too
local lootRolls, scores = elementFrame("GroupLootContainer"), elementFrame("UIWidgetTopCenterContainerFrame")
local countdown = elementFrame()
TimerTracker = elementFrame("TimerTracker")
TimerTracker.timerList = { countdown }
local euiEncounter = elementFrame()
euiElements.EncounterBar = { group = "Action Bars", getFrame = function() return euiEncounter end }
E.SetMode("loot", "show")
E.SetMode("countdowns", "show")
E.SetMode("widgets", "show")
E.Refresh()
step(0.2)
check("an always visible loot roll stays", lootRolls.ignoring == true and lootRolls.alpha == 1)
check("so does a countdown beside its tracker", countdown.ignoring == true and TimerTracker.ignoring == true)
check("and the score bars, EllesmereUI's encounter bar among them",
	scores.ignoring == true and euiEncounter.ignoring == true)
E.SetMode("loot", "hide")
E.SetMode("countdowns", "hide")
E.SetMode("widgets", "hide")
step(2)
check("hidden again, they fade with the HUD", lootRolls.ignoring == false and euiEncounter.ignoring == false)
euiElements.EncounterBar = nil

-- In combat: untick an element and a fight brings back only the ticked ones
E.SetMode("bars", "hide")
E.SetInCombat("chat", false)
check("unticking one makes fights bring back only some elements", E.PartialCombat() == true)
fire("PLAYER_REGEN_DISABLED")
lockdown = true
check("the HUD stays hidden but the ticked elements come back at once",
	UIParent.alpha == 0 and bar.ignoring == true and bar.alpha == 1 and chat.ignoring == false)
check("nameplates come back too while ticked", cvars.nameplateShowEnemies == "1" and name.alpha == 1)
apart = table.concat(HUDFade.Explain(), " ")
check("/hudfade why says why", apart:find("only the elements ticked under In combat", 1, true) ~= nil)
E.SetInCombat("nameplates", false)
check("unticked, they stay hidden", name.alpha == 0)
GameTooltip.owner = UIParent
GameTooltip:Show()
check("tooltips for the game world open in that fight while ticked", GameTooltip.ignoring == true)
E.SetInCombat("tooltips", false)
check("unticked, they stay hidden", GameTooltip.ignoring == false)
E.SetInCombat("tooltips", true)
GameTooltip:Hide()
GameTooltip.scripts.OnHide(GameTooltip)
GameTooltip.owner = nil
lockdown = false
fire("PLAYER_REGEN_ENABLED")
step(0.5)
check("a moment after the fight it is still like that", bar.ignoring == true and UIParent.alpha == 0)
step(2.5)
check("then the elements fade out again", bar.ignoring == false and bar.alpha == 1 and UIParent.alpha == 0)
E.SetInCombat("chat", true)
check("with every element ticked, fights bring back the entire HUD again", E.PartialCombat() == false)
fire("PLAYER_REGEN_DISABLED")
lockdown = true
check("the HUD comes back, but unticked nameplates stay hidden", UIParent.alpha == 1 and name.alpha == 0)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
HUDFade.Show()
step(0.5)
check("after the fight the nameplates follow the HUD again", name.alpha == 1)
E.SetInCombat("nameplates", true)

-- The minimap is switched off while hidden, so its row shows and hides it
Minimap.ignoring = false
function Minimap:IsIgnoringParentAlpha() return self.ignoring end
function Minimap:SetIgnoreParentAlpha(on) self.ignoring = on end
function Minimap:IsMouseOver() return self.over == true end
E.SetMode("minimap", "show")
E.Refresh()
HUDFade.Hide()
step(1.5)
check("an always visible minimap stays on and lifted", Minimap.shown == true and Minimap.ignoring == true)
HUDFade.Show()
step(0.5)
E.SetMode("minimap", "hover")
HUDFade.Hide()
step(1.5)
check("on mouseover it is switched off while hidden", Minimap.shown == false)
Minimap.over = true
step(0.1)
check("and comes back with the mouse over its spot", Minimap.shown == true and Minimap.ignoring == true)
Minimap.over = false
step(1.5)
check("and goes again once the mouse leaves", Minimap.shown == false and Minimap.ignoring == false)
E.SetMode("minimap", "hide")

-- RareScanner clears its minimap icons and rare areas while the minimap is hidden and only draws them again on a
-- zone change, so they are redrawn as the minimap comes back
do
	local icons, redraws = { rare = true }, 0
	local rareScanner = {}
	function rareScanner.SetCameraAway() end
	function rareScanner.RefreshAllData(forced)
		if forced and Minimap.shown then
			redraws = redraws + 1
			icons.rare = true
		end
	end
	hbdPins.minimapPinRegistry = { TomTom = {}, [rareScanner] = icons }
	wipe(icons) -- its check every 2 s found the minimap hidden
	HUDFade.Show()
	step(0.5)
	check("RareScanner's minimap icons and areas are redrawn when the minimap comes back",
		redraws == 1 and icons.rare == true)
	HUDFade.Hide()
	step(1.5)
	HUDFade.Show()
	step(0.5)
	check("but not when they outlived a short hide", redraws == 1)
	hbdPins.minimapPinRegistry = nil
	HUDFade.Hide()
	step(1.5)
end

-- A HUD-free screenshot leaves everything out
E.SetMode("chat", "show")
step(0.5)
check("chat kept while hidden", chat.ignoring == true)
HUDFade.CleanScreenshot()
check("a HUD-free screenshot takes it too", chat.ignoring == false)
step(0.3)
fire("SCREENSHOT_SUCCEEDED")
step(0.5)
check("and it comes back after", chat.ignoring == true and chat.alpha == 1)
E.SetMode("chat", "hide")
HUDFade.Show()
step(1)

-- Other frames: TomTom's arrow has a row, and any named part of the UI can be added by name or picked on screen
do
	C_AddOns = { IsAddOnLoaded = function(addon) return addon == "TomTom" end }
	local arrow = elementFrame("TomTomCrazyArrow")
	E.Refresh()
	E.SetMode("tomtom", "hover")
	HUDFade.Hide()
	step(1.5)
	check("TomTom's arrow hides with the HUD", arrow.ignoring == false and UIParent.alpha == 0)
	arrow.over = true
	step(0.2)
	check("and comes back under the mouse with its row on mouseover", arrow.ignoring == true and arrow.alpha == 1)
	arrow.over = false
	step(3)
	check("then goes again", arrow.ignoring == false)
	local listedRows = E.AddedRows()
	check("with TomTom loaded, its rows come first under Other frames",
		listedRows[1].id == "tomtom" and listedRows[2].id == "tomtomCoords")
	E.SetMode("tomtom", "show")
	E.Remove(listedRows[1])
	step(0.2)
	check("removing TomTom's arrow row takes it off the page, and the arrow hides with the HUD again",
		E.AddedRows()[1].id == "tomtomCoords" and arrow.ignoring == false and E.Mode("tomtom") == "hide")
	local restored, restoredMsg = E.AddFrame("TomTomCrazyArrow")
	check("adding the arrow again brings back its row by name, on mouseover",
		restored and restoredMsg:find("added TomTom arrow", 1, true) == 1 and E.AddedRows()[1].id == "tomtom"
		and E.Mode("tomtom") == "hover" and #HUDFadeDB.addedFrames == 0)
	E.SetMode("tomtom", "hide")

	local meter = elementFrame("MyMeterFrame")
	local meterRow = elementFrame("MyMeterFrameRow1", meter)
	local addedOk, msg = E.AddFrame(" MyMeterFrame ")
	check("a frame added by name gets a row of its own, shown on mouseover",
		addedOk and HUDFadeDB.addedFrames[1] == "MyMeterFrame" and E.Mode("frame:MyMeterFrame") == "hover"
		and E.AddedRows()[3].label == "MyMeterFrame" and msg:find("added MyMeterFrame", 1, true) == 1)
	check("it hides with the HUD until the mouse is over it", meter.ignoring == false)
	meterRow.over = true
	step(0.2)
	check("a part inside it doesn't count as its spot", meter.ignoring == false)
	meter.over = true
	step(0.2)
	check("its own spot does", meter.ignoring == true and meter.alpha == 1 and meterRow.ignoring == false)
	meter.over, meterRow.over = false, false
	step(3)
	check("and it goes again", meter.ignoring == false)
	E.SetMode("frame:MyMeterFrame", "show")
	step(0.2)
	check("set to Always visible it stays", meter.ignoring == true)
	local whyText = table.concat(HUDFade.Explain(), " ")
	check("/hudfade why lists it by name", whyText:find("MyMeterFrame (always visible)", 1, true) ~= nil)
	check("adding it again says it is there", select(2, E.AddFrame("MyMeterFrame")):find("already") ~= nil)
	check("so does a part inside it",
		select(2, E.AddFrame("MyMeterFrameRow1")):find("part of MyMeterFrame on the Elements page") ~= nil)
	check("and a part of a listed row", select(2, E.AddFrame("TomTomCrazyArrow")):find("part of TomTom arrow") ~= nil)
	local worldThing = elementFrame("WorldThing", newFrame())
	check("a frame outside the HUD is refused", select(2, E.AddFrame("WorldThing")):find("not part of the HUD") ~= nil)
	check("so is a name with spaces", E.AddFrame("Two Words") == false and E.AddFrame("") == false)
	addedOk, msg = E.AddFrame("NotMadeYet")
	check("a name no frame has yet is kept, with a warning", addedOk and msg:find("nothing has that name") ~= nil)
	local lateFrame = elementFrame("NotMadeYet")
	E.SetMode("frame:NotMadeYet", "show")
	step(0.2)
	check("and used once the frame exists", lateFrame.ignoring == true)
	E.RemoveFrame("NotMadeYet")
	E.RemoveFrame("MyMeterFrame")
	step(1.5)
	check("removed, it hides with the HUD again and its settings go",
		meter.ignoring == false and lateFrame.ignoring == false and #HUDFadeDB.addedFrames == 0
		and HUDFadeDB.elements["frame:MyMeterFrame"] == nil)
	worldThing.parent = nil
	HUDFade.Show()
	step(1)

	-- The page: the name box adds one, and its row has a Remove button
	local made = {}
	CreateFrame = function(...)
		local f = realCreate(...)
		rawset(f, "CreateFontString", stubObject)
		rawset(f, "SetText", function(self, text) self.label = text end)
		made[#made + 1] = f
		return f
	end
	nameBox.text = "MyMeterFrame"
	function nameBox:GetText() return self.text end
	nameBox.scripts.OnEnterPressed(nameBox)
	check("typing a name in the box adds that frame", HUDFadeDB.addedFrames[1] == "MyMeterFrame")
	check("and empties the box", nameBox.text == "")
	local removes = {}
	for _, f in ipairs(made) do
		if f.label == "Remove" then removes[#removes + 1] = f end
	end
	check("its row on the page has a Remove button, like TomTom's two rows above it", #removes == 3)
	if #removes == 3 then
		removes[3].scripts.OnClick(removes[3])
		removes[1].scripts.OnClick(removes[1])
	end
	check("which takes it off", #HUDFadeDB.addedFrames == 0 and HUDFadeDB.removedRows.tomtom == true)
	CreateFrame = realCreate

	-- Typing in the name box lists the frames whose names have that text in them, to click
	nameBox.scripts.OnEditFocusGained(nameBox)
	nameBox.text = "meter"
	nameBox.scripts.OnTextChanged(nameBox, true)
	local listed = {}
	for _, f in ipairs(frames) do
		if f.shown and rawget(f, "value") then listed[#listed + 1] = f end
	end
	check("typing part of a name lists the frames that have it",
		#listed == 2 and listed[1].value == "MyMeterFrame" and listed[2].value == "MyMeterFrameRow1")
	if listed[1] then listed[1].scripts.OnClick(listed[1]) end
	check("clicking one adds it", HUDFadeDB.addedFrames[1] == "MyMeterFrame" and nameBox.text == "")
	nameBox.text = "meter"
	nameBox.scripts.OnTextChanged(nameBox, true)
	local stillListed = 0
	for _, f in ipairs(frames) do
		if f.shown and rawget(f, "value") then stillListed = stillListed + 1 end
	end
	check("frames already on the page, or inside one there, aren't listed", stillListed == 0)
	nameBox.scripts.OnEscapePressed(nameBox)
	E.RemoveFrame("MyMeterFrame")

	-- Picking on screen: the biggest named part under the mouse, the wheel for a smaller one, a click adds it
	function UIParent:GetWidth() return 1000 end
	function UIParent:GetHeight() return 600 end
	local addonPanel = elementFrame("SomeAddonPanel")
	local panelButton = elementFrame("SomeAddonPanelButton", addonPanel)
	function addonPanel:GetFrameLevel() return 1 end
	function panelButton:GetFrameLevel() return 2 end -- drawn over its parent, as in the game
	local holder = elementFrame("SomeFullScreenHolder")
	function holder:GetWidth() return 1000 end
	function holder:GetHeight() return 600 end
	local lines = {}
	local tipSetText, tipAddLine = GameTooltip.SetText, GameTooltip.AddLine
	function GameTooltip:SetText(text)
		lines = { text }
	end
	function GameTooltip:AddLine(text) lines[#lines + 1] = text end
	local reopened, told
	local open = HUDFade.OpenOptions
	HUDFade.OpenOptions = function(page) reopened = page end
	local picker = HUDFadeFramePicker
	function picker:Hide() -- the game runs OnHide
		if not self.shown then return end
		self.shown = false
		self.scripts.OnHide(self)
	end
	addonPanel.over, panelButton.over, holder.over = true, true, true
	HUDFade.PickFrame(function(m) told = m end)
	step(0.2)
	check("picking covers the screen and names the part under the mouse",
		picker.shown == true and lines[1] == "SomeAddonPanel")
	check("the whole panel rather than one button in it, and never a full-screen holder",
		table.concat(lines, " "):find("1 of 2", 1, true) == nil and table.concat(lines, " "):find("2 of 2") ~= nil)
	check("the HUD stays up while picking", UIParent.alpha == 1)
	picker.scripts.OnMouseWheel(picker, -1)
	check("the mouse wheel picks a smaller part", lines[1] == "SomeAddonPanelButton")
	picker.scripts.OnMouseWheel(picker, 1)
	picker.scripts.OnMouseUp(picker, "LeftButton")
	check("a click adds it", picker.shown == false and HUDFadeDB.addedFrames[1] == "SomeAddonPanel"
		and E.Mode("frame:SomeAddonPanel") == "hover")
	check("says so and goes back to the Elements page",
		reopened == "elements" and told:find("added SomeAddonPanel", 1, true) == 1)
	reopened = nil
	HUDFade.PickFrame()
	step(0.2)
	check("a frame already on the page says so", table.concat(lines, " "):find("already", 1, true) ~= nil)
	picker.scripts.OnMouseUp(picker, "LeftButton")
	check("and a click doesn't take it twice", picker.shown == true and #HUDFadeDB.addedFrames == 1)
	addonPanel.over, panelButton.over = false, false
	moveMouse()
	step(0.2)
	check("over nothing but a full-screen holder, it asks for a part of the UI",
		lines[1] == "Move your mouse over a part of your UI")
	picker.scripts.OnMouseUp(picker, "RightButton")
	check("right-click cancels", picker.shown == false and reopened == "elements" and #HUDFadeDB.addedFrames == 1)
	reopened = nil

	-- From the settings, they stay open but invisible, so the Elements page is as it was after
	local settings = elementFrame("SettingsPanel")
	local settingsButton = elementFrame("SettingsPanelCloseButton", settings)
	settings.over, settingsButton.over = true, true
	HUDFade.PickFrame()
	step(0.2)
	check("the settings window turns invisible but stays open", settings.alpha == 0 and settings.shown == true)
	check("and its parts are never offered", lines[1] == "Move your mouse over a part of your UI")
	local propagated
	rawset(picker, "SetPropagateKeyboardInput", function(_, on) propagated = on end)
	picker.scripts.OnKeyDown(picker, "W")
	check("other keys still reach the game while selecting", propagated == true and picker.shown == true)
	picker.scripts.OnKeyDown(picker, "ESCAPE")
	check("Escape cancels without reaching the settings window", propagated == false and picker.shown == false)
	check("which shows again as it was, without being reopened", settings.alpha == 1 and reopened == nil)
	settings:Hide()
	settings.parent = nil
	HUDFade.PickFrame()
	fire("PLAYER_REGEN_DISABLED")
	lockdown = true
	check("a fight stops it and leaves the settings closed", picker.shown == false and reopened == nil)
	told = nil
	HUDFade.PickFrame(function(m) told = m end)
	check("it can't start in combat", picker.shown == false and told:find("leave combat") ~= nil)
	lockdown = false
	fire("PLAYER_REGEN_ENABLED")
	SlashCmdList.HUDFADE("reset")
	check("reset takes added frames off and puts TomTom's rows back",
		#HUDFadeDB.addedFrames == 0 and next(HUDFadeDB.removedRows) == nil and E.AddedRows()[1].id == "tomtom")
	C_AddOns = nil
	HUDFade.OpenOptions = open
	GameTooltip.SetText, GameTooltip.AddLine = tipSetText, tipAddLine
	UIParent.GetWidth, UIParent.GetHeight = nil, nil
	addonPanel.parent, holder.parent, arrow.parent, meter.parent = nil, nil, nil, nil
	HUDFade.Show()
	step(1)
end

-- 1.3.0 turned the Minimap box under "also hide" into the Minimap element
local saved = HUDFadeDB
HUDFadeDB = { hideMinimap = false }
fire("ADDON_LOADED", "HUDFade")
check("an unticked Minimap box becomes an always visible minimap",
	HUDFadeDB.elements.minimap == "show" and HUDFadeDB.hideMinimap == nil)
HUDFadeDB = saved
fire("ADDON_LOADED", "HUDFade")

-- A change the game refuses in combat is made once combat ends
HUDFade.Show()
step(1)
HUDFadeDB.showCombat = false
fire("PLAYER_REGEN_DISABLED")
lockdown = true
refuseDamage = true
HUDFade.Hide()
step(2)
check("hidden in combat: damage numbers the game won't change yet are not marked as off",
	cvars.floatingCombatTextCombatDamage_v2 == "1" and HUDFadeDB.restore.floatingCombatTextCombatDamage_v2 == nil)
refuseDamage = false
lockdown = false
fire("PLAYER_REGEN_ENABLED")
check("they go off when combat ends", cvars.floatingCombatTextCombatDamage_v2 == "0")
fire("PLAYER_REGEN_DISABLED")
lockdown = true
refuseDamage = true
HUDFade.Show()
step(1)
check("shown in combat: a refused change back is kept to try again",
	cvars.floatingCombatTextCombatDamage_v2 == "0" and HUDFadeDB.restore.floatingCombatTextCombatDamage_v2 == "1")
refuseDamage = false
lockdown = false
fire("PLAYER_REGEN_ENABLED")
check("and they come back when combat ends", cvars.floatingCombatTextCombatDamage_v2 == "1"
	and HUDFadeDB.restore.floatingCombatTextCombatDamage_v2 == nil)
HUDFadeDB.showCombat = true

-- Welcome window: once, after the first loading screen; it shows the keys but leaves setting them to the game
HUDFadeDB.idleSeconds = 5
HUDFade.Show()
step(7)
check("idle-hidden before the welcome window", UIParent.alpha == 0 and HUDFadeDB.welcomeShown == false)
local welcomeTexts = {}
local function recordText(self, text) self.text = text end
CreateFrame = function(kind, frameName, parent)
	local f = realCreate(kind, frameName, parent)
	rawset(f, "CreateFontString", function()
		local fs = stubObject()
		rawset(fs, "SetText", recordText)
		welcomeTexts[#welcomeTexts + 1] = fs
		return fs
	end)
	return f
end
fire("PLAYER_ENTERING_WORLD")
step(2.5)
CreateFrame = realCreate
local welcome = HUDFadeWelcome
check("the welcome window opens after the first loading screen", welcome ~= nil and welcome.shown == true)
check("and keeps the HUD up like any window", UIParent.alpha == 1)
local function shown(text)
	for _, fs in ipairs(welcomeTexts) do
		if type(fs.text) == "string" and fs.text:find(text, 1, true) then return true end
	end
	return false
end
check("hide / show lists the Hide UI key", shown("ALT-Z"))
check("a key that isn't bound says Not set", shown("Not set"))
check("the screenshot key isn't listed while it takes plain screenshots", not shown("PRINTSCREEN"))
BINDINGS.PRINTSCREEN, HUDFadeDB.cleanPrintScreen = "SCREENSHOT", true
BINDINGS["SHIFT-P"] = "HUDFADE_PEEK"
SlashCmdList.HUDFADE("welcome")
check("it is once HUD-free screenshots is ticked", shown("PRINTSCREEN"))
check("keys bound in Key Bindings show up", shown("SHIFT-P"))
BINDINGS.PRINTSCREEN, BINDINGS["SHIFT-P"], HUDFadeDB.cleanPrintScreen = nil, nil, false
check("the idle line says the mouse brings it back", shown("Moving the mouse brings it back."))
check("both idle timers are there", shown("Hide when idle:") and shown("Always hide when AFK:"))
check("so are the camera pan and its speed", shown("Camera pan") and shown("Pan speed:")
	and shown("one turn every 3 min"))
do
	local away = HUDFadeDB.awayMinutes
	HUDFadeDB.idleSeconds, HUDFadeDB.awayMinutes = 7.5, 90
	SlashCmdList.HUDFADE("welcome")
	check("typed times show as typed", shown("after 7.5 s") and shown("after 90 min"))
	HUDFadeDB.awayMinutes = 120
	SlashCmdList.HUDFADE("welcome")
	check("and whole hours in hours", shown("after 2 hours"))
	HUDFadeDB.idleSeconds, HUDFadeDB.awayMinutes = 5, away
	SlashCmdList.HUDFADE("welcome")
end
check("the idle line says the camera turns once you're AFK",
	shown("chat, and the camera turns slowly around your character until you're back."))
check("and the Camera pan key is listed", shown("Camera pan (start / stop)"))
HUDFadeDB.panWhen = "idle"
SlashCmdList.HUDFADE("welcome")
check("with When idle, it says the camera turns while the HUD is hidden",
	shown("While it is hidden, the camera turns slowly around your character"))
HUDFadeDB.panWhen = "away"
HUDFadeDB.mouseWakes = false
SlashCmdList.HUDFADE("welcome")
check("with mouse moving off, it says a click does", shown("A click or a movement key brings it back."))
HUDFadeDB.mouseWakes = true

check("the window takes no keys, so you can still move",
	welcome.scripts.OnKeyDown == nil and not rawget(welcome, "keyboard"))
check("it stays out of the game's Escape handlers, which would taint Escape", #escHandlers == 0)
closeSpecialWindows()
check("Escape closes it like other windows", welcome.shown == false)
welcome.scripts.OnHide(welcome)
check("closing it marks it seen", HUDFadeDB.welcomeShown == true)
fire("PLAYER_ENTERING_WORLD")
step(2.5)
check("later loading screens don't open it again", welcome.shown == false)
SlashCmdList.HUDFADE("welcome")
check("/hudfade welcome opens it again", welcome.shown == true)
welcome:Hide()
SlashCmdList.HUDFADE("reset")
check("reset doesn't bring it back at the next login", HUDFadeDB.welcomeShown == true)

-- Camera pan: once idle or away, the camera turns slowly while the HUD is hidden, until any input at all
lockdown, target, dead, typingIn, mouselook, inVehicle = false, false, false, nil, false, false
buttons.LeftButton, buttons.RightButton = nil, nil
check("When AFK is the default", HUDFadeDB.panWhen == "away")
HUDFadeDB.panWhen = "off"
HUDFade.Show()
HUDFadeDB.awayMinutes = 2
step(130)
check("Off leaves the camera alone", UIParent.alpha == 0 and turning.right == nil)
HUDFadeDB.panWhen = "away"
moveMouse()
step(119)
check("When AFK waits for the away time, not the idle time", UIParent.alpha == 0 and turning.right == nil)
step(2)
local panSpeed = 360 / 180 / 180 -- one turn in 3 min, as a share of cameraYawMoveSpeed
check("then the camera turns, one turn every 3 minutes", turning.right ~= nil
	and math.abs(turning.right - panSpeed) < 1e-9 and turning.left == nil)
HUDFadeDB.panSeconds = 60
step(0.1)
check("a new speed applies at once", turning.right ~= nil and math.abs(turning.right - 360 / 60 / 180) < 1e-9)
HUDFadeDB.panSeconds = 180
moveMouse()
step(0.1)
check("moving the mouse stops it at once", turning.right == nil)
step(0.2)
check("and brings the HUD back", UIParent.alpha == 1)

HUDFadeDB.mouseWakes = false
step(121)
check("turning again after the next away time", turning.right ~= nil and UIParent.alpha == 0)
moveMouse()
step(0.1)
check("with Mouse moving off, the mouse still stops the camera, and the HUD stays hidden",
	turning.right == nil and UIParent.alpha == 0)
step(60)
check("it waits a full away time from that touch before turning again", turning.right == nil)
step(61)
check("then turns again", turning.right ~= nil)
keyDown("F")
keyUp("F")
check("any key stops it at once, not just movement keys", turning.right == nil and UIParent.alpha == 0)
step(121)
fire("GLOBAL_MOUSE_DOWN", "RightButton")
check("so does pressing a mouse button", turning.right == nil)
fire("GLOBAL_MOUSE_UP", "RightButton")
step(121)
padButtons[2] = true
step(0.1)
padButtons[2] = false
check("and any controller button", turning.right == nil)
HUDFadeDB.mouseWakes = true

mouselook = true
step(125)
check("no turning while mouselook is on (an always-mouselook addon)", turning.right == nil)
mouselook = false
step(121)
check("turning", turning.right ~= nil)
lockdown = true
fire("PLAYER_REGEN_DISABLED")
check("a fight stops it at once", turning.right == nil)
step(1)
check("and it stays still during the fight, even with the HUD hidden", turning.right == nil)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
step(0.2)
check("after the fight, still away: it turns again", turning.right ~= nil)
inVehicle = true
step(0.1)
check("not in a vehicle", turning.right == nil)
inVehicle = false
step(0.1)

-- Others turning the camera: DynamicCam's rotation, a key bound to turning the view, an AFK screen
MoveViewLeftStart(0.05)
check("another addon turning the other way: ours stops and theirs keeps going",
	turning.right == nil and turning.left == 0.05)
step(1)
check("and ours waits while theirs turns", turning.right == nil)
MoveViewLeftStop()
step(0.1)
check("ours comes back once they stop", turning.right ~= nil)
MoveViewRightStart(0.05)
step(1)
check("another addon turning our way: theirs is kept", turning.right == 0.05)
MoveViewRightStop()
step(0.1)
check("ours comes back once they stop", turning.right ~= nil and math.abs(turning.right - panSpeed) < 1e-9)
MoveViewLeftStart(0.05)
MoveViewLeftStart(0)
step(0.1)
check("a start at speed 0 counts as their stop", turning.right ~= nil)
local elvAFK = { isAFK = true }
ElvUI = { { GetModule = function(_, module) return module == "AFK" and elvAFK or nil end } }
step(0.1)
check("ElvUI's AFK screen, which turns the camera itself, takes over", turning.right == nil)
elvAFK.isAFK = false
step(0.1)
check("ours comes back when it closes", turning.right ~= nil)
ElvUI = nil

HUDFadeDB.panWhen = "off"
step(0.1)
check("Off stops the camera", turning.right == nil)
HUDFadeDB.panWhen = "away"
step(0.1)
SlashCmdList.HUDFADE("off")
check("turning HUD Fade off stops it", turning.right == nil)
SlashCmdList.HUDFADE("on")
step(0.1)
check("turning it on counts as input, so it waits for the next away time", turning.right == nil)
step(121)
fire("PLAYER_LEAVING_WORLD")
check("a loading screen stops it", turning.right == nil)
step(0.1)
moveMouse()
step(0.3)
check("the HUD is back", UIParent.alpha == 1 and turning.right == nil)

-- When idle: the same after the idle time
HUDFadeDB.panWhen = "idle"
step(29)
check("When idle waits for the idle time", turning.right == nil)
step(2)
check("then turns while the HUD is hidden", turning.right ~= nil and UIParent.alpha == 0)
moveMouse()
step(0.1)
check("and the mouse stops it", turning.right == nil)
HUDFadeDB.idleSeconds = 0
HUDFadeDB.mouseWakes = false
step(35)
check("with Hide when idle set to Never, it waits for the away time instead", turning.right == nil)
step(90)
check("and turns then", turning.right ~= nil)
HUDFadeDB.idleSeconds, HUDFadeDB.mouseWakes = 30, true
moveMouse()
step(0.3)
HUDFadeDB.panWhen = "off"

-- A pan started by hand, with the Camera pan key or /hudfade pan, keeps turning while you play
check("the key has a name in Key Bindings", BINDING_NAME_HUDFADE_PAN ~= nil)
check("the HUD is visible and the camera still", UIParent.alpha == 1 and turning.right == nil)
keyDown("K")
HUDFade.TogglePan()
keyUp("K")
check("the Camera pan key turns the camera right away, with the HUD up", turning.right ~= nil and UIParent.alpha == 1)
moveMouse()
step(0.1)
keyDown("W")
step(1)
keyUp("W")
fire("GLOBAL_MOUSE_DOWN", "LeftButton")
fire("GLOBAL_MOUSE_UP", "LeftButton")
check("and it keeps turning while you move, click and use keys", turning.right ~= nil)
lockdown = true
fire("PLAYER_REGEN_DISABLED")
step(1)
check("in a fight too", turning.right ~= nil)
lockdown = false
fire("PLAYER_REGEN_ENABLED")
MoveViewRightStart(0.05)
MoveViewRightStop()
step(0.1)
check("after another addon turned the camera for a moment, it picks up again", turning.right ~= nil)
keyDown("K")
HUDFade.TogglePan()
keyUp("K")
step(0.1)
check("the key again stops it", turning.right == nil)
step(5)
check("and it stays stopped", turning.right == nil)
HUDFade.TogglePan()
keyDown("K")
keyUp("K")
check("it works when the binding runs before our key listener sees the press", turning.right ~= nil)
HUDFade.TogglePan()
keyDown("K")
keyUp("K")
check("both ways round", turning.right == nil)

HUDFadeDB.panWhen = "away"
moveMouse()
step(121)
check("the automatic pan is turning", turning.right ~= nil)
keyDown("K")
HUDFade.TogglePan()
keyUp("K")
step(0.1)
check("the Camera pan key stops it instead of starting one", turning.right == nil)
step(121)
HUDFade.TogglePan()
keyDown("K")
keyUp("K")
step(0.1)
check("also when the binding runs first", turning.right == nil)
HUDFadeDB.panWhen = "off"
moveMouse()
step(0.3)

SlashCmdList.HUDFADE("pan")
check("/hudfade pan starts it", turning.right ~= nil)
step(10)
check("and it keeps going", turning.right ~= nil)
SlashCmdList.HUDFADE("pan")
check("/hudfade pan again stops it", turning.right == nil)
SlashCmdList.HUDFADE("pan")
fire("PLAYER_LEAVING_WORLD")
step(1)
check("a loading screen ends one started by hand", turning.right == nil)
HUDFade.TogglePan()
SlashCmdList.HUDFADE("off")
step(0.1)
SlashCmdList.HUDFADE("on")
step(1)
check("so does turning HUD Fade off", turning.right == nil)
SlashCmdList.HUDFADE("off")
check("while off, the key does nothing", HUDFade.TogglePan() == nil and turning.right == nil)
SlashCmdList.HUDFADE("on")
SlashCmdList.HUDFADE("reset")
check("reset puts the camera pan back to When AFK", HUDFadeDB.panWhen == "away" and HUDFadeDB.panSeconds == 180)

-- 1.5.0 made When AFK the camera pan's default: Off saved by 1.4 moves over once, with a line in chat
HUDFadeDB = {}
fire("ADDON_LOADED", "HUDFade")
check("a new install gets When AFK, and the welcome window rather than a chat line",
	HUDFadeDB.panWhen == "away" and HUDFadeDB.panNews == nil)
HUDFadeDB = { welcomeShown = true, panWhen = "idle" }
fire("ADDON_LOADED", "HUDFade")
check("When idle picked in 1.4 stays", HUDFadeDB.panWhen == "idle" and HUDFadeDB.panNews == nil)
HUDFadeDB = { welcomeShown = true }
fire("ADDON_LOADED", "HUDFade")
check("updating from 1.3 gets When AFK, and the news", HUDFadeDB.panWhen == "away" and HUDFadeDB.panNews == true)
HUDFadeDB = { welcomeShown = true, panWhen = "off" }
fire("ADDON_LOADED", "HUDFade")
check("Off saved by 1.4 becomes When AFK, and the news", HUDFadeDB.panWhen == "away" and HUDFadeDB.panNews == true)

load("Options.lua") -- the next session, so the welcome check runs again
local news = {}
print = function(s) news[#news + 1] = s end
fire("PLAYER_ENTERING_WORLD")
step(2.5)
fire("PLAYER_ENTERING_WORLD")
step(2.5)
print = realPrint
check("the next login says so in chat, once", #news == 1 and news[1]:find("Camera pan in /hudfade.", 1, true)
	and HUDFadeDB.panNews == nil)
check("instead of the welcome window", welcome.shown == false)
HUDFadeDB.panWhen = "off"
fire("ADDON_LOADED", "HUDFade")
check("Off picked after that stays Off", HUDFadeDB.panWhen == "off")

os.exit(failed and 1 or 0)
