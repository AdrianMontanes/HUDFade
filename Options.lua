-- HUD Fade options: a page in the game's AddOns settings, the welcome window, and the /hudfade command.

local _, ns = ...
local HUDFade = ns.core
local say = HUDFade.Print

local panel = CreateFrame("Frame")
panel.name = "HUD Fade"
panel:Hide()

-- More pages, listed under HUD Fade in the game's settings.
local elementsPanel = CreateFrame("Frame")
elementsPanel.name = "Elements"
elementsPanel:Hide()

local shiftPanel = CreateFrame("Frame")
shiftPanel.name = "Burn-in protection"
shiftPanel:Hide()

local canvas = panel -- the page the helpers below draw on

local widgets = {}  -- every setting below the on/off switch
local dimmable = {} -- headers, greyed out with them while the addon is off

local function db() return HUDFade.db end

local function header(text, y, alwaysOn)
	local fs = canvas:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	fs:SetPoint("TOPLEFT", 16, y)
	fs:SetText(text)
	if not alwaysOn then dimmable[#dimmable + 1] = fs end
	return fs
end

local function note(text, y, x, width)
	local fs = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", x or 16, y)
	fs:SetWidth(width or 560)
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	return fs
end

-- Addons can't open web pages, so an address goes in a read-only box that selects itself for Ctrl+C.
local function copyBox(label, url, y)
	local fs = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	fs:SetPoint("TOPLEFT", 20, y - 3)
	fs:SetText(label)
	local box = CreateFrame("EditBox", nil, canvas, "InputBoxTemplate")
	box:SetPoint("TOPLEFT", 150, y)
	box:SetSize(360, 20)
	box:SetAutoFocus(false)
	local function reset(self)
		self:SetText(url)
		self:SetCursorPosition(0)
	end
	reset(box)
	box:SetScript("OnTextChanged", function(self, typed)
		if typed then
			reset(self)
			self:HighlightText()
		end
	end)
	box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	box:SetScript("OnMouseUp", function(self) self:HighlightText() end)
	box:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0) end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	return box
end

local function checkbox(key, label, tip, y, x, onChange, master)
	local cb = CreateFrame("CheckButton", nil, canvas, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", x or 16, y)
	cb:SetSize(26, 26)
	local fs = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	fs:SetPoint("LEFT", cb, "RIGHT", 4, 0)
	local function text() return type(label) == "function" and label() or label end
	fs:SetText(text())
	cb:SetScript("OnClick", function(self)
		db()[key] = self:GetChecked() and true or false
		if onChange then onChange() end
		HUDFade.Update()
	end)
	if tip then
		cb:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(text(), 1, 1, 1)
			GameTooltip:AddLine(tip, nil, nil, nil, true)
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	cb.refresh = function()
		cb:SetChecked(db()[key] and true or false)
		fs:SetText(text())
	end
	cb.setActive = function(on)
		if on then cb:Enable() else cb:Disable() end
		fs:SetTextColor(on and 1 or 0.5, on and 1 or 0.5, on and 1 or 0.5)
	end
	if not master then widgets[#widgets + 1] = cb end
	return cb
end

-- A number with at most two decimals and no trailing zeros: 2.5, 30, 0.25.
local function num(v)
	return (string.format("%.2f", v):gsub("%.?0+$", ""))
end

local function withUnit(v, unit)
	return num(v) .. (unit == "%" and "%" or " " .. unit)
end

-- Clicking a slider's value opens a box to type it in. A typed value can go past the slider's ends, within these
-- limits (in the units shown), and keeps this many decimals.
local TYPED = {
	idleSeconds = { unit = "s", min = 0, max = 3600, decimals = 1 },
	awayMinutes = { unit = "min", min = 1, max = 1440, decimals = 1 },
	panSeconds = { unit = "s per turn", min = 10, max = 3600, decimals = 0 },
	fadeOut = { unit = "s", min = 0, max = 10, decimals = 2 },
	fadeIn = { unit = "s", min = 0, max = 10, decimals = 2 },
	hiddenAlpha = { unit = "%", min = 0, max = 90, decimals = 0 },
	shiftPixels = { unit = "px", min = 1, max = 10, decimals = 0 },
	shiftMinutes = { unit = "min", min = 0.5, max = 60, decimals = 1 },
}

-- One box for typing, moved to whichever slider's value was clicked.
local typeBox
local function openTypeBox(s, text, unit)
	if not typeBox then
		typeBox = CreateFrame("EditBox", nil, s:GetParent(), "InputBoxTemplate")
		typeBox:SetSize(44, 18)
		typeBox:SetAutoFocus(false)
		typeBox:SetMaxLetters(7)
		typeBox.owner, typeBox.cancel = false, false
		typeBox.unit = typeBox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		typeBox.unit:SetPoint("LEFT", typeBox, "RIGHT", 4, 0)
		typeBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		typeBox:SetScript("OnEscapePressed", function(self)
			self.cancel = true
			self:ClearFocus()
		end)
		-- Enter, another value clicked or the page closing keeps what was typed; Escape puts the old value back.
		typeBox:SetScript("OnEditFocusLost", function(self)
			local owner = self.owner
			self.owner = false
			self:Hide()
			if owner then owner.typed(not self.cancel and self:GetText()) end
		end)
		typeBox:SetScript("OnHide", function(self) self:ClearFocus() end)
	end
	if typeBox.owner then typeBox:ClearFocus() end
	typeBox:SetParent(s:GetParent())
	typeBox:ClearAllPoints()
	typeBox:SetPoint("LEFT", s.valueButton, "LEFT", 7, 0) -- its border reaches 5 px past its left edge
	typeBox.owner, typeBox.cancel = s, false
	typeBox.unit:SetText(unit)
	typeBox:SetText(text)
	typeBox:Show()
	typeBox:SetFocus()
	typeBox:HighlightText()
end

-- scale: the setting is the slider's value divided by this. Or a list of the values the slider stops at, in order
-- (then minV, maxV and step are ignored). fmt: a function that words the value; without one it shows the unit.
local function slider(key, label, minV, maxV, step, y, x, fmt, scale, tip)
	local stops = type(scale) == "table" and scale or nil
	if stops then minV, maxV, step, scale = 1, #stops, 1, 1 end
	scale = scale or 1
	local spec = TYPED[key]
	local s = CreateFrame("Slider", nil, canvas, BackdropTemplateMixin and "BackdropTemplate" or nil)
	s.placing = false
	s:SetPoint("TOPLEFT", (x or 16) + 4, y - 18)
	s:SetSize(220, 16)
	s:SetOrientation("HORIZONTAL")
	s:SetMinMaxValues(minV, maxV)
	s:SetValueStep(step)
	if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
	s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
	if s.SetBackdrop then
		s:SetBackdrop({
			bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
			edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
			tile = true, tileSize = 8, edgeSize = 8,
			insets = { left = 3, right = 3, top = 6, bottom = 6 },
		})
	end
	local title = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	title:SetPoint("BOTTOMLEFT", s, "TOPLEFT", -4, 4)
	title:SetText(label .. ":")
	local valueText = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	valueText:SetPoint("LEFT", title, "RIGHT", 4, 0)
	local function show(v)
		valueText:SetText(fmt and fmt(v) or withUnit(v, spec.unit))
	end
	s:SetScript("OnValueChanged", function(self, v)
		if self.placing then return end -- refresh moving the thumb to the saved value, which may sit between steps
		v = math.floor(v / step + 0.5) * step
		if stops then v = stops[math.max(1, math.min(#stops, v))] end
		db()[key] = v / scale
		show(v)
		HUDFade.Update()
	end)
	s.refresh = function()
		local v = (db()[key] or 0) * scale
		s.placing = true
		if stops then
			local best = 1
			for i, stop in ipairs(stops) do
				if math.abs(stop - v) < math.abs(stops[best] - v) then best = i end
			end
			s:SetValue(best)
		else
			s:SetValue(v)
		end
		s.placing = false
		show(v)
	end

	local button = CreateFrame("Button", nil, canvas)
	button:SetPoint("TOPLEFT", valueText, -2, 3)
	button:SetPoint("BOTTOMRIGHT", valueText, 2, -3)
	button:SetScript("OnEnter", function(self)
		valueText:SetTextColor(1, 0.82, 0)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(label, 1, 1, 1)
		GameTooltip:AddLine("Click to type your own value, from " .. num(spec.min) .. " to "
			.. withUnit(spec.max, spec.unit) .. ".", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function()
		valueText:SetTextColor(1, 1, 1)
		GameTooltip:Hide()
	end)
	button:SetScript("OnClick", function()
		GameTooltip:Hide()
		valueText:Hide()
		button:Hide()
		openTypeBox(s, num((db()[key] or 0) * scale), spec.unit)
	end)
	s.valueButton = button
	s.typed = function(text)
		local v = text and tonumber((text:gsub(",", "."):match("%-?%d*%.?%d+")))
		if v then
			local m = 10 ^ spec.decimals
			db()[key] = math.max(spec.min, math.min(spec.max, math.floor(v * m + 0.5) / m)) / scale
			HUDFade.Update()
		end
		valueText:SetTextColor(1, 1, 1)
		valueText:Show()
		button:Show()
		s.refresh()
	end
	if tip then
		s:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(label, 1, 1, 1)
			GameTooltip:AddLine(tip, nil, nil, nil, true)
			GameTooltip:Show()
		end)
		s:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	s.setActive = function(on)
		if s.SetEnabled then s:SetEnabled(on) end
		s:EnableMouse(on)
		s:SetAlpha(on and 1 or 0.5)
		title:SetAlpha(on and 1 or 0.5)
		valueText:SetAlpha(on and 1 or 0.5)
		button:EnableMouse(on)
	end
	widgets[#widgets + 1] = s
	return s
end

local function keyText(key)
	return GetBindingText and GetBindingText(key) or key
end

-- The key bound to a game or HUD Fade action, read each time a page opens.
local function keyName(action, none)
	local key = GetBindingKey(action)
	return key and keyText(key) or none or "not bound"
end

local function pageTitle(text)
	local title = canvas:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText(text)
end

local function shiftChanged()
	HUDFade.UpdateShift()
	if HUDFade.RefreshOptions then HUDFade.RefreshOptions() end -- the switch is on both pages
end

local PRINT_TIP = "Your screenshot key hides the HUD for a moment, takes the picture, and brings it back. "
	.. "There is also a separate key for this under Key Bindings > AddOns.\n\nScreenshots taken by other "
	.. "apps, like NVIDIA's Alt+F1, can't hide the HUD: hide it first with your Hide UI key."

local function idleText(v) return v == 0 and "Never" or "after " .. num(v) .. " s" end
local IDLE_TIP = "After this long with no input, the HUD fades out. Moving, typing and using the mouse count as input"
local function awayText(v)
	if v % 60 == 0 then return v == 60 and "after 1 hour" or string.format("after %d hours", v / 60) end
	return "after " .. num(v) .. " min"
end
local AWAY_TIP = "After this long with no input, the HUD hides even over an open window or chat box, and even with "
	.. "Hide when idle set to Never. Combat still brings it back."

local PAN_TIP = "When idle: after Hide when idle. When AFK: after Always hide when AFK. Then, while the HUD is hidden, "
	.. "the camera turns slowly around your character, so the game world doesn't sit still on your screen either. "
	.. "Any key, click or mouse movement stops it at once, and it waits for that time again before turning.\n\n"
	.. "A Camera pan key (Key Bindings > AddOns) or /hudfade pan turns it any time, and that keeps turning while you "
	.. "play until you press the key again."
local PAN_CHOICES = { "off", "idle", "away" }
local PAN_TEXT = { off = "Off", idle = "When idle", away = "When AFK" }
local PAN_SPEED_TIP = "How fast the camera turns, both on its own and when you start it with your Camera pan key."
local PAN_STOPS = { 600, 360, 240, 180, 120, 90, 60 } -- seconds for one turn, slow to fast
local function panText(v)
	return v % 60 == 0 and string.format("one turn every %d min", v / 60) or string.format("one turn every %d s", v)
end

local SHIFT_TIP = "Moves the entire interface a pixel or two every few minutes, so nothing sits on the same pixels "
	.. "for hours. Everything moves together, so your layout stays as it is. Distance and timing are on the "
	.. "Burn-in protection page under HUD Fade."

-- A scrolling page, so the last settings don't spill past the bottom of a short settings window.
local function scrollPage(page, height)
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, page, "ScrollFrameTemplate")
	if not ok then ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, page, "UIPanelScrollFrameTemplate") end
	if not ok then scroll = CreateFrame("ScrollFrame", nil, page) end
	scroll:SetPoint("TOPLEFT", 0, -4)
	scroll:SetPoint("BOTTOMRIGHT", -28, 4) -- room for the scroll bar
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(600, height)
	scroll:SetScrollChild(content)
	scroll:HookScript("OnSizeChanged", function(_, w)
		if type(w) == "number" and w > 0 then content:SetWidth(w) end
	end)
	if not scroll:GetScript("OnMouseWheel") then -- the templates handle the wheel themselves
		scroll:EnableMouseWheel(true)
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = self:GetVerticalScrollRange() or 0
			self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40)))
		end)
	end
	return content
end

-- Preset menus above the "also hide" checkboxes (the settings page and the welcome window).
local presetWidgets = {}
local function presetName()
	local i = HUDFade.CurrentPreset()
	return i and HUDFade.PRESETS[i].name or "Custom"
end
local function presetChanged()
	for _, w in ipairs(presetWidgets) do w.refresh() end
end
local refreshAll -- defined below
local function choosePreset(i)
	HUDFade.ApplyPreset(i)
	refreshAll()
end

local PRESET_TIP = "Everything: names, nameplates, the target circle and damage numbers all go with the HUD. "
	.. "Blizzard: as with the game's own Hide UI (Alt+Z), names, chat bubbles, the target circle and damage "
	.. "numbers stay; nameplates go. Either way you keep the fade, idle hiding and the rest. "
	.. "Change one on the Elements page and it shows as Custom."

local function presetMenu(y, x)
	x = x or 20
	local title = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	title:SetPoint("TOPLEFT", x, y - 6)
	title:SetText("Preset")
	local w
	local ok, dd = pcall(CreateFrame, "DropdownButton", nil, canvas, "WowStyle1DropdownTemplate")
	if ok and dd and dd.SetupMenu then
		dd:SetPoint("TOPLEFT", x + 60, y)
		dd:SetWidth(240)
		if dd.SetDefaultText then dd:SetDefaultText("Custom") end -- shown when the boxes match no preset
		dd:SetupMenu(function(_, root)
			for i, p in ipairs(HUDFade.PRESETS) do
				local function isSelected() return HUDFade.CurrentPreset() == i end
				root:CreateRadio(p.name, isSelected, function() choosePreset(i) end)
			end
		end)
		w = dd
		w.refresh = function() if dd.GenerateMenu then dd:GenerateMenu() end end
	else
		-- No dropdown template in this client: a button that cycles through the presets.
		w = CreateFrame("Button", nil, canvas, "UIPanelButtonTemplate")
		w:SetPoint("TOPLEFT", x + 60, y)
		w:SetSize(240, 22)
		w:SetScript("OnClick", function() choosePreset((HUDFade.CurrentPreset() or 0) % #HUDFade.PRESETS + 1) end)
		w.refresh = function() w:SetText(presetName()) end
	end
	local hook = w.HookScript or w.SetScript
	hook(w, "OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Preset: " .. presetName(), 1, 1, 1)
		GameTooltip:AddLine(PRESET_TIP, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	hook(w, "OnLeave", function() GameTooltip:Hide() end)
	w.setActive = function(on)
		if w.SetEnabled then w:SetEnabled(on) end
		title:SetAlpha(on and 1 or 0.5)
	end
	presetWidgets[#presetWidgets + 1] = w
	widgets[#widgets + 1] = w
end

-- A menu of choices: get() returns the chosen one, set(v) stores it. texts: what each choice is called.
local function choiceMenu(choices, texts, get, set, y, x, width, title, tip)
	local w
	local function choose(v)
		set(v)
		refreshAll()
	end
	local ok, dd = pcall(CreateFrame, "DropdownButton", nil, canvas, "WowStyle1DropdownTemplate")
	if ok and dd and dd.SetupMenu then
		dd:SetPoint("TOPLEFT", x, y)
		dd:SetWidth(width)
		dd:SetupMenu(function(_, root)
			for _, v in ipairs(choices) do
				root:CreateRadio(texts[v], function() return get() == v end, function() choose(v) end)
			end
		end)
		w = dd
		w.refresh = function() if dd.GenerateMenu then dd:GenerateMenu() end end
	else
		-- No dropdown template in this client: a button that steps through the choices.
		w = CreateFrame("Button", nil, canvas, "UIPanelButtonTemplate")
		w:SetPoint("TOPLEFT", x, y)
		w:SetSize(width, 22)
		w:SetScript("OnClick", function()
			local cur = get()
			for i, v in ipairs(choices) do
				if v == cur then
					choose(choices[i % #choices + 1])
					break
				end
			end
		end)
		w.refresh = function() w:SetText(texts[get()]) end
	end
	local hook = w.HookScript or w.SetScript
	hook(w, "OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(type(title) == "function" and title() or title, 1, 1, 1)
		GameTooltip:AddLine(type(tip) == "function" and tip() or tip, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	hook(w, "OnLeave", function() GameTooltip:Hide() end)
	w.setActive = function(on)
		if w.SetEnabled then w:SetEnabled(on) end
	end
	widgets[#widgets + 1] = w
	return w
end

-- The camera pan menu with its label (the main page, the Burn-in protection page and the welcome window).
local function panMenu(y, x, width)
	local title = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	title:SetPoint("TOPLEFT", x + 4, y - 6)
	title:SetText("Camera pan")
	local menu = choiceMenu(PAN_CHOICES, PAN_TEXT, function() return db().panWhen end, function(v)
		db().panWhen = v
		HUDFade.Update()
	end, y, x + 94, width or 170, "Camera pan", PAN_TIP)
	local setActive = menu.setActive
	menu.setActive = function(on)
		setActive(on)
		title:SetAlpha(on and 1 or 0.5)
	end
end

-- A box in the Elements page's In combat column. usable(): whether it means anything with the other settings.
-- id and label can be functions, for the rows of added frames.
local function combatBox(id, label, y, x, usable)
	local E = HUDFade.Elements
	local function key() return type(id) == "function" and id() or id end
	local cb = CreateFrame("CheckButton", nil, canvas, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", x, y)
	cb:SetSize(26, 26)
	cb:SetScript("OnClick", function(self)
		E.SetInCombat(key(), self:GetChecked() and true or false)
		refreshAll()
	end)
	cb:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText((type(label) == "function" and label() or label) .. ": in combat", 1, 1, 1)
		GameTooltip:AddLine("Ticked: it comes back when a fight brings the HUD back. Unticked: it stays hidden in fights, "
			.. "and a fight brings back only the ticked elements, not the entire HUD.", nil, nil, nil, true)
		if not db().showCombat then
			GameTooltip:AddLine("Needs Combat ticked under Bring it back on, on the main page.", 1, 0.5, 0.25, true)
		end
		GameTooltip:Show()
	end)
	cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
	cb.refresh = function()
		local k = key()
		cb:SetChecked(E.InCombat(k) or (k ~= "nameplates" and E.Mode(k) == "show"))
	end
	cb.setActive = function(on)
		if on and db().showCombat and usable() then cb:Enable() else cb:Disable() end
	end
	widgets[#widgets + 1] = cb
	return cb
end

local MODE_TEXT = { hide = "Hidden", hover = "Shown on mouseover", show = "Always visible" }
local MODE_TIP = "Hidden: it fades out with the rest of the HUD.\nShown on mouseover: it comes back while your mouse "
	.. "is over its spot, and goes again a moment after you move away. Moving the mouse brings back the entire HUD "
	.. "after an idle hide (unless Mouse moving is off), so this is for after your Hide UI key.\nAlways visible: it "
	.. "stays while the rest of the HUD is hidden."
local NOTIFY_TIP = "Hidden: it fades out with the rest of the HUD.\nAlways visible: it still shows while the HUD is "
	.. "hidden. It only shows for a moment, so it is safe for OLED screens."
local WORLD_TEXT = { hide = "Hidden", keep = "Always visible" }
local TOOLTIP_TEXT = { hide = "Hidden", show = "Shown" }
local TOOLTIP_TIP = "Hidden: it stays hidden with the rest of the HUD.\nShown: it opens as usual while the HUD is "
	.. "hidden and closes when your mouse moves off. Moving the mouse brings back the entire HUD after an idle hide "
	.. "(unless Mouse moving is off), so this is for after your Hide UI key."

local function hint(w, title, text)
	w:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(title, 1, 1, 1)
		GameTooltip:AddLine(text, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	w:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- The Elements page's Other elements rows (other addons' and the player's), and the controls to add more below.
local ROW_H, CONTROLS_H = 28, 56
local added = { slots = {} }

local function layoutAdded()
	if not added.box then return end
	local list = HUDFade.Elements.AddedRows()
	for i, row in ipairs(list) do
		local slot = added.slots[i] or added.newSlot(i)
		slot.row = row
		slot.name:SetText(row.label)
		slot.show(true)
	end
	for i = #list + 1, #added.slots do
		added.slots[i].row = nil
		added.slots[i].show(false)
	end
	added.controls:ClearAllPoints()
	added.controls:SetPoint("TOPLEFT", added.box, "TOPLEFT", 0, -ROW_H * #list)
	added.grown(ROW_H * #list + CONTROLS_H)
end

local function tellAdded(msg)
	if added.status then added.status:SetText((msg:gsub("^%l", string.upper))) end
end

local PICK_TIP = "The settings hide. Move your mouse over the part of your UI you want: a box shows what would be "
	.. "added, with its name. The mouse wheel picks a bigger or smaller part. Left-click adds it, right-click or "
	.. "Escape cancels.\nOnly parts with a name can be added, and ones that cover the whole screen are skipped."
local NAME_TIP = "Type an element's name and pick it from the list, or press Enter. Names are case-sensitive. "
	.. "/hudfade what names the element under your mouse. Use this for one that isn't on screen right now, like "
	.. "DurabilityFrame, the armor figure that shows when your gear is damaged."
local SUGGESTIONS = 8 -- names listed under the name box

-- Suggestions for the name box: frames whose name has the text in it, those starting with it first, leaving out
-- ones that can't be added.
local function suggest(names, lower, text)
	local q = text:lower()
	local first, rest = {}, {}
	for i, l in ipairs(lower) do
		local at = l:find(q, 1, true)
		if at == 1 then first[#first + 1] = names[i] elseif at then rest[#rest + 1] = names[i] end
	end
	local E, out, tried = HUDFade.Elements, {}, 0
	for _, list in ipairs({ first, rest }) do
		for _, name in ipairs(list) do
			if #out >= SUGGESTIONS or tried >= 300 then return out end
			tried = tried + 1
			if not E.Refusal(name, _G[name]) and E.InHUD(_G[name]) then out[#out + 1] = name end
		end
	end
	return out
end

local function addedFrames(box, MENU_X, MENU_W, BOX_X)
	local E = HUDFade.Elements
	added.box = box
	added.newSlot = function(i)
		local was = canvas
		canvas = box
		local y = -(i - 1) * ROW_H
		local slot = {}
		local function id() return slot.row and slot.row.id end
		local function label() return slot.row and slot.row.label or "" end
		local name = box:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		name:SetPoint("TOPLEFT", 24, y - 6)
		name:SetWidth(MENU_X - 32)
		name:SetJustifyH("LEFT")
		if name.SetWordWrap then name:SetWordWrap(false) end
		slot.name = name
		local menu = choiceMenu({ "hide", "hover", "show" }, MODE_TEXT, function() return E.Mode(id()) end,
			function(v) E.SetMode(id(), v) end, y, MENU_X, MENU_W, label,
			function() return (slot.row and slot.row.tip or "") .. "\n\n" .. MODE_TIP end)
		local cb = combatBox(id, label, y + 2, BOX_X, function() return E.Mode(id()) ~= "show" end)
		local remove = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
		remove:SetPoint("TOPLEFT", BOX_X + 36, y)
		remove:SetSize(70, 22)
		remove:SetText("Remove")
		remove:SetScript("OnClick", function()
			local row = slot.row
			if not row then return end
			E.Remove(row)
			tellAdded(row.label .. " removed: it hides with the HUD again. Add it back with Select an element or "
				.. "by its name, " .. row.names[1] .. ".")
			refreshAll()
		end)
		hint(remove, "Remove", "Takes this element off the page. It hides with the rest of the HUD again, and you "
			.. "can add it back any time.")
		slot.show = function(on)
			for _, w in ipairs({ name, menu, cb, remove }) do
				if on then w:Show() else w:Hide() end
			end
		end
		widgets[#widgets + 1] = {
			refresh = function() end,
			setActive = function(on)
				name:SetAlpha(on and 1 or 0.5)
				remove:SetEnabled(on)
			end,
		}
		canvas = was
		added.slots[i] = slot
		return slot
	end

	local controls = CreateFrame("Frame", nil, box)
	controls:SetSize(600, CONTROLS_H)
	added.controls = controls
	local pick = CreateFrame("Button", nil, controls, "UIPanelButtonTemplate")
	pick:SetPoint("TOPLEFT", 24, -2)
	pick:SetSize(140, 22)
	pick:SetText("Select an element")
	pick:SetScript("OnClick", function() HUDFade.PickFrame(tellAdded) end)
	hint(pick, "Select an element", PICK_TIP)
	local orName = controls:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	orName:SetPoint("TOPLEFT", 174, -6)
	orName:SetText("or by name")
	local nameBox = CreateFrame("EditBox", nil, controls, "InputBoxTemplate")
	nameBox:SetPoint("TOPLEFT", MENU_X + 6, -3)
	nameBox:SetSize(MENU_W - 6, 20)
	nameBox:SetAutoFocus(false)
	local addButton = CreateFrame("Button", nil, controls, "UIPanelButtonTemplate")
	addButton:SetPoint("TOPLEFT", MENU_X + MENU_W + 8, -2)
	addButton:SetSize(60, 22)
	addButton:SetText("Add")
	local function addTyped()
		local ok, msg = E.AddFrame(nameBox:GetText())
		tellAdded(msg)
		if ok then
			nameBox:SetText("")
			nameBox:ClearFocus()
		end
		refreshAll()
	end
	addButton:SetScript("OnClick", addTyped)
	hint(nameBox, "Add an element by name", NAME_TIP)
	hint(addButton, "Add an element by name", NAME_TIP)

	-- A list of matching names under the box while typing.
	local list = CreateFrame("Frame", nil, controls)
	list:SetPoint("TOPLEFT", nameBox, "BOTTOMLEFT", -6, -2)
	list:SetSize(MENU_W + 70, 4)
	list:SetFrameLevel((controls:GetFrameLevel() or 0) + 40)
	list:EnableMouse(true)
	list:Hide()
	local bg = list:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.06, 0.06, 0.08, 0.96)
	local names, lower -- every frame name, looked up once each time the box gets focus
	local buttons = {}
	for i = 1, SUGGESTIONS do
		local b = CreateFrame("Button", nil, list)
		b:SetPoint("TOPLEFT", 2, -2 - (i - 1) * 18)
		b:SetPoint("RIGHT", -2, 0)
		b:SetHeight(18)
		local text = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		text:SetPoint("LEFT", 6, 0)
		text:SetPoint("RIGHT", -6, 0)
		text:SetJustifyH("LEFT")
		b.text = text
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.15)
		b:SetScript("OnClick", function(self)
			nameBox:SetText(self.value)
			list:Hide()
			addTyped()
		end)
		buttons[i] = b
	end
	local function update(text)
		local found = names and #text >= 2 and suggest(names, lower, text) or {}
		for i, b in ipairs(buttons) do
			b.value = found[i]
			b.text:SetText(found[i] or "")
			if found[i] then b:Show() else b:Hide() end
		end
		list:SetHeight(4 + #found * 18)
		if #found > 0 then list:Show() else list:Hide() end
	end
	nameBox:SetScript("OnEditFocusGained", function()
		names = HUDFade.FrameNames()
		lower = {}
		for i, n in ipairs(names) do lower[i] = n:lower() end
	end)
	nameBox:SetScript("OnEditFocusLost", function(self)
		self:HighlightText(0, 0)
		-- A click on the list takes the focus first: leave the list for that click.
		if not list:IsMouseOver() then list:Hide() end
	end)
	nameBox:SetScript("OnTextChanged", function(self, typed)
		if typed then update(self:GetText() or "") end
	end)
	nameBox:SetScript("OnEnterPressed", function()
		list:Hide()
		addTyped()
	end)
	nameBox:SetScript("OnEscapePressed", function(self)
		list:Hide()
		self:ClearFocus()
	end)
	local status = controls:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	status:SetPoint("TOPLEFT", 24, -30)
	status:SetWidth(540)
	status:SetJustifyH("LEFT")
	added.status = status
	widgets[#widgets + 1] = {
		refresh = function() end,
		setActive = function(on)
			pick:SetEnabled(on)
			addButton:SetEnabled(on)
			orName:SetAlpha(on and 1 or 0.5)
		end,
	}
end

-- The Elements page: what each part of the HUD does while the rest is hidden.
local function buildElements()
	local E = HUDFade.Elements
	local MENU_X, MENU_W, BOX_X = 250, 190, 466
	canvas = scrollPage(elementsPanel, 1200)
	local content = canvas
	pageTitle("Elements")
	note("State: what each part of your HUD does while the HUD is hidden. Hidden with the rest, shown while your "
		.. "mouse is over it, or always visible. Works with the game's UI, EllesmereUI, ElvUI, Bartender4 and "
		.. "Dominos. Anything not listed here hides with the HUD.", -38)
	note("In combat: what a fight brings back while the HUD is hidden. Untick some to keep them hidden in fights: "
		.. "then only the ticked ones come back, and anything not listed here stays hidden too.", -80)
	local y = -122
	local function column(text, point, x)
		local fs = canvas:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		fs:SetPoint(point, canvas, "TOPLEFT", x, y)
		fs:SetText(text)
		dimmable[#dimmable + 1] = fs
	end
	column("State", "TOPLEFT", MENU_X + 4)
	column("In combat", "TOP", BOX_X + 13) -- centred over the boxes
	y = y - 18
	for _, section in ipairs(E.SECTIONS) do
		header(section.name, y)
		y = y - 22
		if section.added then
			note("Elements of other addons, and any part of your UI you add yourself: select it on your screen or "
				.. "type its name, and it gets a row here.", y - 2)
			y = y - 30
		end
		for _, row in ipairs(section.rows) do
			if not row.addon then -- other addons' rows go with the added frames, below
				local name = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
				name:SetPoint("TOPLEFT", 24, y - 6)
				name:SetText(row.label)
				local id = row.id
				local texts, modeTip = MODE_TEXT, section.notify and NOTIFY_TIP or MODE_TIP
				if row.tooltip then texts, modeTip = TOOLTIP_TEXT, TOOLTIP_TIP end
				choiceMenu(row.modes, texts, function() return E.Mode(id) end, function(v) E.SetMode(id, v) end,
					y, MENU_X, MENU_W, row.label, row.tip .. "\n\n" .. modeTip)
				combatBox(id, row.label, y + 2, BOX_X, function() return E.Mode(id) ~= "show" end)
				local dim = {}
				dim.refresh = function() end
				dim.setActive = function(on) name:SetAlpha(on and 1 or 0.5) end
				if row.each then
					local apart = checkbox("oneBarAtATime", "One at a time", "On mouseover, ticked: only the bar "
						.. "under your mouse comes back. Unticked: every bar comes back together when your mouse is "
						.. "over any of them.", y, 0)
					apart:ClearAllPoints()
					apart:SetPoint("LEFT", name, "RIGHT", 8, 0)
					local setActive = apart.setActive
					apart.setActive = function(on) setActive(on and E.Mode(id) == "hover") end
				end
				widgets[#widgets + 1] = dim
				y = y - 28
			end
		end
		if section.added then
			-- Its rows change as frames are added and removed, so they and everything below sit in frames of
			-- their own that move down as it grows.
			local box = CreateFrame("Frame", nil, content)
			box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
			box:SetSize(600, 1)
			canvas = box
			local top = y
			addedFrames(box, MENU_X, MENU_W, BOX_X)
			local tail = CreateFrame("Frame", nil, content)
			tail:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, 0)
			tail:SetSize(600, 1)
			canvas = tail
			added.grown = function(h)
				box:SetHeight(h)
				content:SetHeight(-top + h + added.tail)
			end
			y = 0
		end
		y = y - 8
	end

	header("Game world", y)
	y = y - 22
	presetMenu(y, 24)
	y = y - 32
	local WORLD = {
		{ key = "hideNames", label = "Names and chat bubbles",
			tip = "The floating names and chat bubbles above characters are part of the game world, not the UI, so "
				.. "they are switched off while the HUD is hidden and back on after. Your target's own name is the "
				.. "exception: the game always shows it." },
		{ key = "hideNameplates", label = "Nameplates", combat = "nameplates",
			tip = "Includes EllesmereUI's name-only plates over other players. They fade out and back in with the "
				.. "HUD, in combat too." },
		{ key = "hideOutline", label = "Target circle",
			tip = "The circle under your target is switched off while the HUD is hidden and back on after. So is "
				.. "the highlight around your own character, if you use one." },
		{ key = "hideDamage", label = "Damage numbers",
			tip = "The damage and healing numbers over your targets are part of the game world, not the UI, so they "
				.. "are switched off while the HUD is hidden and back on after. Your own scrolling combat text is "
				.. "part of the UI and fades with it." },
	}
	for _, w in ipairs(WORLD) do
		local name = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		name:SetPoint("TOPLEFT", 24, y - 6)
		name:SetText(w.label)
		local key = w.key
		choiceMenu({ "hide", "keep" }, WORLD_TEXT, function() return db()[key] and "hide" or "keep" end,
			function(v)
				db()[key] = (v == "hide")
				presetChanged()
				HUDFade.Update()
			end, y, MENU_X, MENU_W, w.label, w.tip)
		if w.combat then combatBox(w.combat, w.label, y + 2, BOX_X, function() return db()[key] end) end
		local dim = {}
		dim.refresh = function() end
		dim.setActive = function(on) name:SetAlpha(on and 1 or 0.5) end
		widgets[#widgets + 1] = dim
		y = y - 28
	end
	added.tail = -y + 24
	canvas = content
	layoutAdded()
end

local built = false
local function build()
	if built then return end
	built = true
	canvas = scrollPage(panel, 834)
	pageTitle("HUD Fade")
	note("Fade your entire World of Warcraft UI, including addon UIs, all at once. Made for immersion, OLED burn-in "
		.. "care and HUD-free screenshots and recordings. Bind keys under Key Bindings > AddOns > HUD Fade.", -38)

	panel.master = checkbox("enabled", "Enable HUD Fade",
		"Off: the HUD stays visible, names and minimap stay as they are, and your Hide UI key does its normal job. "
		.. "No reload needed. You can also bind a key for this under Key Bindings > AddOns.",
		-76, 16, function() HUDFade.SetEnabled(db().enabled) end, true)
	checkbox("pixelShift", "Pixel shift (burn-in protection)", SHIFT_TIP, -76, 320, shiftChanged)

	header("General", -120)
	checkbox("replaceAltZ", function() return "Use Hide UI key (" .. keyName("TOGGLEUI") .. ")" end,
		"Your Hide UI key fades the HUD out and back in instead of switching it off. While hidden this way it "
		.. "stays hidden until you press the key again, except for a moment when combat, a window, typing or "
		.. "dying needs it (if ticked below). A new target or a cast doesn't bring it back.\n\nThe NVIDIA "
		.. "overlay uses Alt+Z too. If Alt+Z opens it, change the overlay's shortcut in the NVIDIA app, or bind "
		.. "Hide UI to another key.",
		-140, 16, HUDFade.ApplyOverrides)
	checkbox("startHidden", "Start hidden", "Each session starts with the HUD hidden.", -140, 320)
	checkbox("cleanPrintScreen", function() return "HUD-free screenshots (" .. keyName("SCREENSHOT") .. ")" end,
		PRINT_TIP, -166, 16, HUDFade.ApplyOverrides)
	checkbox("minimapButton", "Minimap button",
		"Left-click it for these settings, right-click to turn HUD Fade on or off, and shift-click for a "
		.. "screenshot without the HUD. Drag it to move it around the minimap.",
		-166, 320, function() HUDFade.UpdateMinimapButton() end)

	header("While HUD is hidden, also hide", -206)
	presetMenu(-226)
	local open = CreateFrame("Button", nil, canvas, "UIPanelButtonTemplate")
	open:SetPoint("TOPLEFT", 340, -226)
	open:SetSize(150, 22)
	open:SetText("Elements...")
	open:SetScript("OnClick", function() HUDFade.OpenOptions("elements") end)
	open.refresh = function() end
	open.setActive = function(on) open:SetEnabled(on) end
	widgets[#widgets + 1] = open
	note("Keep chat or the minimap visible, show bars on mouseover and choose what comes back in a fight, part by "
		.. "part, on the Elements page.", -256)

	header("Idle", -296)
	slider("idleSeconds", "Hide when idle", 0, 120, 1, -316, 16, idleText, nil,
		IDLE_TIP .. ", and so do the boxes below if ticked.")
	slider("awayMinutes", "Always hide when AFK", 1, 60, 1, -316, 320, awayText, nil, AWAY_TIP)
	panMenu(-358, 16)
	slider("panSeconds", "Pan speed", nil, nil, nil, -354, 320, panText, PAN_STOPS, PAN_SPEED_TIP)
	note("Also counts as input:", -408)
	checkbox("mouseWakes", "Mouse moving",
		"After the HUD hides for being idle, moving the mouse brings it back. Off: a bumped mouse or coming back "
		.. "from alt-tab leaves it hidden, and keys (and clicks, if ticked) bring it back. While the HUD is "
		.. "visible, moving the mouse always keeps it visible.",
		-424)
	checkbox("mouseClicks", "Mouse clicks",
		"After the HUD hides for being idle, a mouse click brings it back, even without moving the mouse. "
		.. "Holding a button to move the camera doesn't count here, see Camera movement. While the HUD is "
		.. "visible, clicking always keeps it visible.",
		-424, 320)
	checkbox("activeCamera", "Camera movement",
		"On: moving the camera with the mouse or a controller's camera stick keeps the HUD visible and brings "
		.. "it back. Off: you can look around and the HUD stays hidden.",
		-450)
	checkbox("activeAutorun", "Auto-run or follow",
		"On: auto-run, follow and flight paths keep the HUD visible. Off: they count as idle, so the HUD hides "
		.. "while your character keeps moving. Holding a movement key or the controller's movement stick always "
		.. "counts as input.",
		-450, 320)

	header("While HUD is hidden, bring it back on", -490)
	checkbox("showCombat", "Combat",
		"Combat brings the HUD back at once, even while you are idle. If you hide it during a fight, "
		.. "it stays hidden until that fight ends. Off: fights stay HUD-free too, handy for recordings. "
		.. "On the Elements page you can choose which parts come back.",
		-510)
	checkbox("showTarget", "Target",
		"Picking a target brings the HUD back while you are playing. Once you have been idle for your idle time, "
		.. "it hides even with a target. After you hide it with your Hide UI key, a target leaves it hidden.",
		-510, 320)
	checkbox("showCasting", "Casting",
		"Casting or channeling brings the HUD back while you are playing. After you hide it with your Hide UI "
		.. "key, casting leaves it hidden.", -536)
	checkbox("showDead", "Death",
		"The HUD comes back the moment you die, then hides again after your idle time, even if you stay dead. "
		.. "As a ghost everything works as usual.",
		-536, 320)
	checkbox("showWindows", "Windows, popups, bags or typing",
		"Any window you open, a popup, your bags, typing in chat, or arranging your frames (Edit Mode, "
		.. "EllesmereUI unlock mode, ElvUI movers, unlocked Bartender4 or Dominos bars). Opening one and typing "
		.. "also count as input, so after you close it or send a message the HUD stays for your idle time. A "
		.. "window or chat box left open keeps the HUD only until Always hide when AFK.",
		-562)

	header("Fade", -602)
	slider("fadeOut", "Fade out", 0, 3, 0.1, -622, 16)
	slider("fadeIn", "Fade in", 0, 1, 0.05, -622, 320)
	slider("hiddenAlpha", "Hidden opacity", 0, 50, 5, -672, 16, nil, 100,
		"How much of the HUD stays visible while hidden: 0% is fully gone (true black on OLED), "
		.. "higher leaves it faintly visible.")

	header("Help and feedback", -726, true)
	note("Click an address and press Ctrl+C to copy it.", -746)
	copyBox("Addon page", "https://www.curseforge.com/wow/addons/hud-fade", -768)
	copyBox("Report a problem", "https://github.com/AdrianMontanes/HUDFade/issues", -796)

	-- Burn-in protection page
	canvas = shiftPanel
	pageTitle("Burn-in protection")
	note("Pixel shift moves the entire interface a pixel or two every few minutes, around a small circle, so the "
		.. "same pixels never show the same shapes for hours. Blizzard UI, EllesmereUI and every other addon move "
		.. "together, so your layout stays exactly as it is and nothing is saved. It never moves during combat "
		.. "and steps aside while you arrange frames in Edit Mode or a UI addon's own mover.", -40)
	header("Pixel shift", -110)
	checkbox("pixelShift", "Pixel shift (burn-in protection)", nil, -130, 16, shiftChanged)
	slider("shiftPixels", "Distance", 1, 4, 1, -170, 16)
	slider("shiftMinutes", "Move every", 1, 10, 1, -170, 320)
	note("The interface is also kept that distance in from the screen edges, so a frame you placed against an "
		.. "edge never goes past it. Nothing is saved: each login starts from your own layout. Many OLED monitors "
		.. "also shift the entire picture on their own; using both is fine. Type /hudfade shift now to see a move "
		.. "straight away.", -230)
	header("Camera pan", -300)
	panMenu(-320, 16)
	slider("panSeconds", "Speed", nil, nil, nil, -316, 320, panText, PAN_STOPS, PAN_SPEED_TIP)
	note("While the HUD is hidden for being idle or AFK (you choose which), the camera turns slowly around your "
		.. "character, so the game world doesn't sit still on the same pixels either. Any key, click or mouse movement "
		.. "stops it at once, and it waits for the idle or AFK time again before turning. It waits out combat, "
		.. "cinematics and vehicles, and leaves the camera to DynamicCam or ElvUI's AFK screen while they turn it.\n\n"
		.. "For a cinematic look, start it any time with a Camera pan key (Key Bindings > AddOns > HUD Fade) or "
		.. "/hudfade pan. Started that way, it keeps turning while you play until you press the key again.", -366)
	buildElements()
	canvas = panel
end

function refreshAll()
	if built then
		panel.master.refresh()
		layoutAdded()
	end
	local on = db().enabled and true or false
	for _, w in ipairs(widgets) do
		w.refresh()
		w.setActive(on)
	end
	for _, fs in ipairs(dimmable) do fs:SetAlpha(on and 1 or 0.5) end
end
HUDFade.RefreshOptions = refreshAll

local function onShow()
	build()
	refreshAll()
end
panel:SetScript("OnShow", onShow)
elementsPanel:SetScript("OnShow", onShow)
shiftPanel:SetScript("OnShow", onShow)

local category, elementsCategory
local function register()
	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, "HUD Fade")
		if Settings.RegisterCanvasLayoutSubcategory then
			elementsCategory = Settings.RegisterCanvasLayoutSubcategory(category, elementsPanel, "Elements")
			Settings.RegisterCanvasLayoutSubcategory(category, shiftPanel, "Burn-in protection")
		end
		Settings.RegisterAddOnCategory(category)
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
		elementsPanel.parent = panel.name
		InterfaceOptions_AddCategory(elementsPanel)
		shiftPanel.parent = panel.name
		InterfaceOptions_AddCategory(shiftPanel)
	end
end

-- page: "elements" for the Elements page, or nil for the main one.
function HUDFade.OpenOptions(page)
	local sub = page == "elements"
	if category and Settings and Settings.OpenToCategory then
		local target = sub and elementsCategory or category
		if not pcall(Settings.OpenToCategory, target:GetID()) then Settings.OpenToCategory(category:GetID()) end
	elseif InterfaceOptionsFrame_OpenToCategory then
		local target = sub and elementsPanel or panel
		InterfaceOptionsFrame_OpenToCategory(target)
		InterfaceOptionsFrame_OpenToCategory(target)
	end
end

---------------------------------------------------------------------------
-- Welcome window: the main choices and keys, shown once on the first login with HUD Fade
---------------------------------------------------------------------------
local welcome, welcomeIntro

-- Every key bound to these actions (an action can be false, to skip it).
local function keysOf(...)
	local list = {}
	for i = 1, select("#", ...) do
		local action = select(i, ...)
		if action then
			for _, key in ipairs({ GetBindingKey(action) }) do list[#list + 1] = keyText(key) end
		end
	end
	return list
end

-- An action and the keys that do it. Only shown here: keys are set in the game's Key Bindings, since an addon
-- window that takes key presses keeps every key from the game on some clients.
local function keyRow(label, keysFor, x, y, width)
	local name = canvas:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	name:SetPoint("TOPLEFT", x, y)
	name:SetText(label)
	local keys = canvas:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	keys:SetPoint("TOPRIGHT", canvas, "TOPLEFT", x + width, y)
	keys:SetJustifyH("RIGHT")
	local row = {}
	row.refresh = function()
		local list = keysFor()
		keys:SetText(#list > 0 and table.concat(list, ", ") or "|cff9d9d9dNot set|r")
	end
	row.setActive = function(on)
		name:SetAlpha(on and 1 or 0.5)
		keys:SetAlpha(on and 1 or 0.5)
	end
	widgets[#widgets + 1] = row
end

-- What brings the HUD back after idle hiding depends on the mouse choices in the settings. The end follows Camera pan.
local function wakeText()
	local d = db()
	local text = "With no mouse, movement keys or typing for this long, the HUD fades out on its own. "
		.. (d.mouseWakes and "Moving the mouse brings it back."
		or d.mouseClicks and "A click or a movement key brings it back."
		or "A movement key or typing brings it back.")
		.. " When you're AFK, it hides even over open windows and chat"
	if d.panWhen == "away" then
		return text .. ", and the camera turns slowly around your character until you're back."
	elseif d.panWhen == "idle" then
		return text .. ". While it is hidden, the camera turns slowly around your character until you're back."
	end
	return text .. "."
end

local function welcomeText()
	local key = db().replaceAltZ and GetBindingKey("TOGGLEUI")
	local how = key and ("Press " .. keyText(key) .. " (your Hide UI key) to fade the entire HUD out, and again to "
		.. "bring it back.") or "Bind a hide / show key, or use /hudfade toggle, to fade the entire HUD out and back in."
	return how .. " Here are a few choices to start with. You can change these and more at any time with /hudfade."
end

-- The keys note ends 440 px down, then a 14 px gap, the 22 px buttons and 14 px to the bottom edge.
local WELCOME_HEIGHT = 490

local function buildWelcome()
	if welcome then return end
	local ok, f = pcall(CreateFrame, "Frame", "HUDFadeWelcome", UIParent, "BasicFrameTemplateWithInset")
	if not (ok and type(f) == "table") then
		f = CreateFrame("Frame", "HUDFadeWelcome", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		if f.SetBackdrop then
			f:SetBackdrop({
				bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
				edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
				tile = true, tileSize = 32, edgeSize = 32,
				insets = { left = 11, right = 12, top = 12, bottom = 11 },
			})
		end
	end
	welcome = f
	f:Hide()
	f:SetSize(540, WELCOME_HEIGHT)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	-- As an open window it keeps the HUD visible while you read it. It takes no keys, so you can still move.
	-- Don't add it to the game's Escape handlers (RegisterGameMenuEscHandler): that taints Escape and every press
	-- after it shows a "blocked from an action" popup. Taking keys to catch Escape stopped all movement.
	table.insert(UISpecialFrames, "HUDFadeWelcome")
	f:SetScript("OnHide", function() db().welcomeShown = true end)

	local title = f.TitleText
	if type(title) ~= "table" then
		title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOP", 0, -6)
	end
	title:SetText("Welcome to HUD Fade")

	-- Two columns between 16 px margins; every section is a header, then its content 18 px below.
	local L, R, W = 16, 278, 246 -- left column, right column, column width
	canvas = f
	welcomeIntro = note("", -38, L, 508)
	header("Idle", -74)
	slider("idleSeconds", "Hide when idle", 0, 120, 1, -88, L, idleText, nil, IDLE_TIP .. ".")
	slider("awayMinutes", "Always hide when AFK", 1, 60, 1, -88, R, awayText, nil, AWAY_TIP)
	panMenu(-130, L, 150)
	slider("panSeconds", "Pan speed", nil, nil, nil, -126, R, panText, PAN_STOPS, PAN_SPEED_TIP)
	-- Three lines long while the camera pan is on.
	local idleNote = note("", -174, L, 508)
	idleNote.refresh = function() idleNote:SetText(wakeText()) end
	idleNote.setActive = function(on) idleNote:SetAlpha(on and 1 or 0.5) end
	widgets[#widgets + 1] = idleNote
	header("While the HUD is hidden, also hide", -226)
	presetMenu(-244, L)
	note("Everything also hides names and nameplates. Blizzard works like the game's own Hide UI.", -272, L, 508)
	header("Screenshots and OLED", -298)
	-- A check box's square sits 6 px in from its frame.
	checkbox("cleanPrintScreen", function() return "HUD-free screenshots (" .. keyName("SCREENSHOT") .. ")" end,
		PRINT_TIP, -316, L - 6, function()
			HUDFade.ApplyOverrides()
			refreshAll()
		end)
	checkbox("pixelShift", "Pixel shift (burn-in protection)", SHIFT_TIP, -316, R - 6, shiftChanged)
	header("Keys", -356)
	keyRow("Hide / show", function() return keysOf(db().replaceAltZ and "TOGGLEUI", "HUDFADE_TOGGLE") end,
		L, -374, W)
	keyRow("Peek (hold)", function() return keysOf("HUDFADE_PEEK") end, R, -374, W)
	keyRow("HUD-free screenshot",
		function() return keysOf(db().cleanPrintScreen and "SCREENSHOT", "HUDFADE_SCREENSHOT") end, L, -392, W)
	keyRow("HUD Fade on / off", function() return keysOf("HUDFADE_ENABLE") end, R, -392, W)
	keyRow("Camera pan (start / stop)", function() return keysOf("HUDFADE_PAN") end, L, -410, W)
	note("Set or change these in the game's Key Bindings, under AddOns > HUD Fade.", -428, L, 508)
	canvas = panel

	local done = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	done:SetSize(110, 22)
	done:SetPoint("BOTTOMRIGHT", -L, 14)
	done:SetText("Done")
	done:SetScript("OnClick", function() f:Hide() end)
	local all = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	all:SetSize(130, 22)
	all:SetPoint("RIGHT", done, "LEFT", -8, 0)
	all:SetText("All settings")
	all:SetScript("OnClick", function()
		f:Hide()
		HUDFade.OpenOptions()
	end)
	local again = f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	again:SetPoint("LEFT", f, "BOTTOMLEFT", L, 25)
	again:SetText("Open this again with /hudfade welcome.")
end

function HUDFade.ShowWelcome()
	buildWelcome()
	welcomeIntro:SetText(welcomeText())
	refreshAll()
	welcome:Show()
end

-- A moment after the first loading screen, and never in combat. Players who closed it before get news in chat.
local function welcomeWhenReady()
	local d = db()
	if not d.enabled or (d.welcomeShown and not d.panNews) then return end
	if InCombatLockdown() then
		C_Timer.After(5, welcomeWhenReady)
		return
	end
	if d.welcomeShown then
		d.panNews = nil
		say("now turns the camera slowly around your character while you're AFK and the HUD is hidden. To change "
			.. "this or turn it off, see Camera pan in /hudfade.")
		return
	end
	HUDFade.ShowWelcome()
end

local welcomeChecked = false
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		register()
	elseif not welcomeChecked then
		welcomeChecked = true
		C_Timer.After(2, welcomeWhenReady)
	end
end)

---------------------------------------------------------------------------
-- /hudfade
---------------------------------------------------------------------------
local HELP = {
	"/hudfade - open the settings",
	"/hudfade elements - the Elements page: what each part of the HUD does while it is hidden",
	"/hudfade welcome - the welcome window: the main choices and keys",
	"/hudfade toggle | show | hide - hide or show the HUD",
	"/hudfade on | off - turn the entire addon on or off",
	"/hudfade shot - screenshot without the HUD",
	"/hudfade minimap - show or hide the minimap button",
	"/hudfade shift [on | off | now] - pixel shift status, switch it, or move now to see it",
	"/hudfade pan - start or stop the camera pan (it keeps turning while you play)",
	"/hudfade why - what is keeping the HUD visible right now",
	"/hudfade what - name the UI element under the mouse (for reporting something that stays visible)",
	"/hudfade reset - back to default settings",
}

SLASH_HUDFADE1 = "/hudfade"
SLASH_HUDFADE2 = "/hfade"
SlashCmdList.HUDFADE = function(msg)
	local cmd = (msg or ""):lower():match("^%s*(%S*)")
	if cmd == "" or cmd == "options" or cmd == "config" or cmd == "settings" then
		HUDFade.OpenOptions()
	elseif cmd == "elements" then
		HUDFade.OpenOptions("elements")
	elseif cmd == "welcome" or cmd == "setup" then
		HUDFade.ShowWelcome()
	elseif cmd == "toggle" then
		HUDFade.Toggle()
	elseif cmd == "on" or cmd == "off" then
		HUDFade.SetEnabled(cmd == "on")
	elseif cmd == "show" then
		HUDFade.Show()
	elseif cmd == "hide" then
		HUDFade.Hide()
	elseif cmd == "shot" or cmd == "screenshot" then
		HUDFade.CleanScreenshot()
	elseif cmd == "minimap" then
		db().minimapButton = not db().minimapButton
		HUDFade.UpdateMinimapButton()
		refreshAll()
		say(db().minimapButton and "minimap button shown." or "minimap button hidden. /hudfade minimap brings it back.")
	elseif cmd == "why" then
		-- Wait for the chat box this was typed in to close, so it doesn't count as typing.
		C_Timer.After(0.5, function()
			local lines = HUDFade.Explain(true)
			say(lines[1])
			for i = 2, #lines do print(lines[i]) end
		end)
	elseif cmd == "shift" then
		local arg = (msg or ""):lower():match("^%s*%S+%s+(%S+)")
		if arg == "on" or arg == "off" then
			db().pixelShift = (arg == "on")
			shiftChanged()
		elseif arg == "now" then
			if not db().pixelShift then
				db().pixelShift = true
				shiftChanged()
			end
			HUDFade.ShiftNow()
		end
		say(HUDFade.ShiftStatus())
	elseif cmd == "pan" then
		local turning = HUDFade.TogglePan()
		if turning then
			say("camera pan on. It keeps turning while you play until you type /hudfade pan again or press your Camera "
				.. "pan key.")
		elseif turning == false then
			say("camera pan off.")
		end
	elseif cmd == "what" then
		say("under the mouse: " .. HUDFade.DescribeMouseFrame())
	elseif cmd == "reset" then
		local d = db()
		for k, v in pairs(HUDFade.DEFAULTS) do
			if k ~= "welcomeShown" then d[k] = v end
		end
		wipe(d.elements)
		wipe(d.elementCombat)
		wipe(d.addedFrames)
		wipe(d.removedRows)
		HUDFade.ApplyOverrides(true)
		HUDFade.UpdateMinimapButton()
		HUDFade.Elements.Refresh()
		refreshAll()
		say("settings reset.")
	else
		for _, line in ipairs(HELP) do say(line) end
	end
end
