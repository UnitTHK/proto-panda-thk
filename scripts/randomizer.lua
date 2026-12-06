-- Lucky Box: Multi-mode Randomizer for Proto Panda
-- Start menu selects between Dice (d1-d100), Coin Flip, Magic 8-Ball,
-- European Roulette (0-36), and Proto Wheel.

local _M = {
	VERSION_REQUIRED = "3.2.1",
	shouldStop = false,
}

local input = require("input")

local PANEL_WIDTH = 64
local PANEL_HEIGHT = 32

local DICE_PRESETS = {1, 4, 6, 8, 10, 12, 20, 100}

local MENU_ITEMS = {
	{id = "dice", title = "DICE", oled = "1. Dice (d1-d100)"},
	{id = "coin", title = "COIN", oled = "2. Coin Flip"},
	{id = "eightball", title = "8-BALL", oled = "3. Magic 8-Ball"},
	{id = "roulette", title = "ROULETTE", oled = "4. Roulette (0-36)"},
	{id = "proto", title = "PROTO", oled = "5. Proto Wheel"},
}

local EIGHT_BALL_ANSWERS = {
	{panel1 = "IT IS", panel2 = "CERTAIN", oled1 = "It is certain.", oled2 = "", mood = "pos"},
	{panel1 = "WITHOUT", panel2 = "A DOUBT", oled1 = "Without a doubt.", oled2 = "", mood = "pos"},
	{panel1 = "YES", panel2 = "FOR SURE", oled1 = "Yes, definitely!", oled2 = "", mood = "pos"},
	{panel1 = "MOST", panel2 = "LIKELY", oled1 = "Most likely.", oled2 = "", mood = "pos"},
	{panel1 = "OUTLOOK", panel2 = "GOOD", oled1 = "Outlook good.", oled2 = "", mood = "pos"},
	{panel1 = "SIGNS", panel2 = "YES", oled1 = "Signs point to yes.", oled2 = "", mood = "pos"},
	{panel1 = "YES!", panel2 = "", oled1 = "Yes!", oled2 = "", mood = "pos"},
	{panel1 = "ASK", panel2 = "AGAIN", oled1 = "Reply hazy,", oled2 = "try again.", mood = "mid"},
	{panel1 = "TELL YOU", panel2 = "LATER", oled1 = "Better not tell", oled2 = "you now.", mood = "mid"},
	{panel1 = "CANNOT", panel2 = "PREDICT", oled1 = "Cannot predict now.", oled2 = "", mood = "mid"},
	{panel1 = "CONCEN-", panel2 = "TRATE", oled1 = "Concentrate and", oled2 = "ask again.", mood = "mid"},
	{panel1 = "NOPE", panel2 = "", oled1 = "Don't count on it.", oled2 = "", mood = "neg"},
	{panel1 = "MY REPLY", panel2 = "IS NO", oled1 = "My reply is no.", oled2 = "", mood = "neg"},
	{panel1 = "SOURCES", panel2 = "SAY NO", oled1 = "My sources say no.", oled2 = "", mood = "neg"},
	{panel1 = "OUTLOOK", panel2 = "NOT GOOD", oled1 = "Outlook not so good.", oled2 = "", mood = "neg"},
	{panel1 = "VERY", panel2 = "DOUBTFUL", oled1 = "Very doubtful.", oled2 = "", mood = "neg"},
}

local ROULETTE_WHEEL = {
	0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10,
	5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26,
}

local ROULETTE_RED_NUMS = {
	[1] = true, [3] = true, [5] = true, [7] = true, [9] = true,
	[12] = true, [14] = true, [16] = true, [18] = true, [19] = true,
	[21] = true, [23] = true, [25] = true, [27] = true, [30] = true,
	[32] = true, [34] = true, [36] = true,
}

local ROULETTE_BETS = {"NONE", "RED", "BLK", "EVEN", "ODD", "GRN"}

local PROTO_SLICES = {
	{label = "BOOP!", color = "cyan"},
	{label = "HUG!", color = "pink"},
	{label = "RAM!", color = "gold"},
	{label = "NAP", color = "blue"},
	{label = "SNACK", color = "green"},
	{label = "DANCE", color = "purple"},
	{label = "BEEP!", color = "orange"},
	{label = "ZOOM!", color = "red"},
}

local function clamp(val, lo, hi)
	if val < lo then return lo end
	if val > hi then return hi end
	return val
end

local function drawText(panelOffset, x, y, str, color, size)
	local s = size or 1
	local step = 6 * s
	for i = 1, #str do
		drawPanelChar(panelOffset + x + (i - 1) * step, y, string.byte(str, i), color, 0, s)
	end
end

local function drawCenteredText(panelOffset, y, str, color, size)
	local s = size or 1
	local w = #str * 6 * s
	local x = math.floor((PANEL_WIDTH - w) / 2)
	drawText(panelOffset, x, y, str, color, s)
end

local function drawClippedFillRect(panelOffset, x, y, w, h, color)
	local x0 = math.floor(x)
	local x1 = math.floor(x + w)
	if x0 < 0 then x0 = 0 end
	if x1 > PANEL_WIDTH then x1 = PANEL_WIDTH end
	if x1 <= x0 or h <= 0 then
		return
	end
	drawPanelFillRect(panelOffset + x0, y, x1 - x0, h, color)
end

local function getPocketColorName(num)
	if num == 0 then return "GRN" end
	if ROULETTE_RED_NUMS[num] then return "RED" end
	return "BLK"
end

-- Buzzer engine (never passes 0 to tone())
function _M.stopBuzzer()
	noTone()
	_M.buzzerQueue = nil
	_M.buzzerIdx = 1
	_M.buzzerOnMs = 0
	_M.buzzerGapMs = 0
	_M.buzzerPlaying = false
end

function _M.playTick(freq, durationMs)
	if _M.muted then
		return
	end
	_M.buzzerQueue = nil
	_M.buzzerIdx = 1
	_M.buzzerGapMs = 0
	_M.buzzerOnMs = durationMs
	_M.buzzerPlaying = true
	tone(freq)
end

function _M.queueNotes(notes)
	if _M.muted or not notes or #notes == 0 then
		_M.stopBuzzer()
		return
	end
	_M.buzzerQueue = notes
	_M.buzzerIdx = 1
	local first = notes[1]
	_M.buzzerOnMs = first[2]
	_M.buzzerGapMs = first[3] or 0
	_M.buzzerPlaying = true
	tone(first[1])
end

function _M.updateBuzzer(dt)
	if _M.muted then
		if _M.buzzerPlaying or _M.buzzerQueue then
			_M.stopBuzzer()
		end
		return
	end

	if _M.buzzerPlaying then
		_M.buzzerOnMs = _M.buzzerOnMs - dt
		if _M.buzzerOnMs <= 0 then
			noTone()
			_M.buzzerPlaying = false
			if not _M.buzzerQueue then
				return
			end
			if _M.buzzerGapMs <= 0 then
				_M.buzzerIdx = _M.buzzerIdx + 1
				local nxt = _M.buzzerQueue[_M.buzzerIdx]
				if nxt then
					_M.buzzerOnMs = nxt[2]
					_M.buzzerGapMs = nxt[3] or 0
					_M.buzzerPlaying = true
					tone(nxt[1])
				else
					_M.buzzerQueue = nil
				end
			end
		end
	elseif _M.buzzerQueue then
		_M.buzzerGapMs = _M.buzzerGapMs - dt
		if _M.buzzerGapMs <= 0 then
			_M.buzzerIdx = _M.buzzerIdx + 1
			local nxt = _M.buzzerQueue[_M.buzzerIdx]
			if nxt then
				_M.buzzerOnMs = nxt[2]
				_M.buzzerGapMs = nxt[3] or 0
				_M.buzzerPlaying = true
				tone(nxt[1])
			else
				_M.buzzerQueue = nil
			end
		end
	end
end

-- Menu icons
local function drawMenuIcon(ox, modeId, c)
	if modeId == "dice" then
		drawPanelRect(ox + 25, 2, 14, 14, c.cyan)
		drawPanelFillRect(ox + 28, 5, 2, 2, c.white)
		drawPanelFillRect(ox + 31, 8, 2, 2, c.white)
		drawPanelFillRect(ox + 34, 11, 2, 2, c.white)
	elseif modeId == "coin" then
		drawPanelFillCircle(ox + 32, 9, 7, c.gold)
		drawPanelCircle(ox + 32, 9, 7, c.white)
		drawPanelChar(ox + 30, 5, string.byte("H"), c.black, c.gold, 1)
	elseif modeId == "eightball" then
		drawPanelFillCircle(ox + 32, 9, 7, c.indigo)
		drawPanelCircle(ox + 32, 9, 7, c.purple)
		drawPanelFillCircle(ox + 32, 9, 4, c.white)
		drawPanelChar(ox + 30, 5, string.byte("8"), c.black, c.white, 1)
	elseif modeId == "roulette" then
		drawPanelFillRect(ox + 21, 5, 7, 8, c.red)
		drawPanelFillRect(ox + 28, 5, 8, 8, c.green)
		drawPanelFillRect(ox + 36, 5, 7, 8, c.darkGray)
		drawPanelRect(ox + 21, 5, 22, 8, c.gold)
		drawPanelChar(ox + 30, 5, string.byte("0"), c.white, c.green, 1)
	elseif modeId == "proto" then
		drawPanelFillTriangle(ox + 32, 2, ox + 24, 15, ox + 40, 15, c.pink)
		drawPanelFillCircle(ox + 32, 10, 2, c.gold)
	end
end

function _M.drawMenuPanels()
	local c = _M.colors
	local item = MENU_ITEMS[_M.menuIdx]
	for _, ox in ipairs({0, PANEL_WIDTH}) do
		drawPanelRect(ox, 0, PANEL_WIDTH, PANEL_HEIGHT, c.dimBlue)
		drawMenuIcon(ox, item.id, c)
		drawCenteredText(ox, 20, item.title, c.white, 1)
		-- Left/Right scroll indicators
		drawPanelFillTriangle(ox + 4, 16, ox + 8, 13, ox + 8, 19, c.cyan)
		drawPanelFillTriangle(ox + 59, 16, ox + 55, 13, ox + 55, 19, c.cyan)
	end
end

-- Dice drawing
local DICE_PIPS = {
	[1] = {{0, 0}},
	[2] = {{-1, -1}, {1, 1}},
	[3] = {{-1, -1}, {0, 0}, {1, 1}},
	[4] = {{-1, -1}, {1, -1}, {-1, 1}, {1, 1}},
	[5] = {{-1, -1}, {1, -1}, {0, 0}, {-1, 1}, {1, 1}},
	[6] = {{-1, -1}, {1, -1}, {-1, 0}, {1, 0}, {-1, 1}, {1, 1}},
}

function _M.drawDicePanels()
	local c = _M.colors
	local val = _M.dice.rolling and _M.dice.animVal or _M.dice.result
	local sides = _M.dice.sides
	local border = c.cyan

	if not _M.dice.rolling and _M.dice.result then
		if sides >= 4 and _M.dice.result == sides then
			border = c.gold
		elseif sides >= 6 and _M.dice.result == 1 then
			border = c.red
		end
	end

	for _, ox in ipairs({0, PANEL_WIDTH}) do
		drawPanelRect(ox, 0, PANEL_WIDTH, PANEL_HEIGHT, border)
		drawText(ox, 3, 3, "D" .. tostring(sides), c.cyan, 1)

		if sides == 6 and val and val >= 1 and val <= 6 then
			local bx = ox + 22
			local by = 6
			drawPanelFillRect(bx, by, 20, 20, c.darkBlue)
			drawPanelRect(bx, by, 20, 20, border)
			for _, pip in ipairs(DICE_PIPS[val]) do
				local px = bx + 9 + pip[1] * 5
				local py = by + 9 + pip[2] * 5
				drawPanelFillRect(px, py, 2, 2, c.white)
			end
		else
			local txt = val and tostring(val) or "?"
			local sz = (#txt <= 2) and 2 or 1
			local ty = (sz == 2) and 11 or 15
			local boxW = math.max(24, #txt * 6 * sz + 8)
			local boxX = math.floor((PANEL_WIDTH - boxW) / 2)
			drawPanelFillRect(ox + boxX, 9, boxW, 20, c.darkBlue)
			drawPanelRect(ox + boxX, 9, boxW, 20, border)
			drawCenteredText(ox, ty, txt, c.white, sz)
		end

		if not _M.dice.rolling and _M.dice.result then
			if sides >= 4 and _M.dice.result == sides then
				drawText(ox, 37, 3, "MAX!", c.gold, 1)
			elseif sides >= 6 and _M.dice.result == 1 then
				drawText(ox, 37, 3, "MIN!", c.red, 1)
			end
		end
	end
end

-- Coin drawing
function _M.drawCoinPanels()
	local c = _M.colors
	local coin = _M.coin
	local showHeads = true
	local rx = 9
	local cy = 12

	if coin.flipping then
		local t = clamp(1 - (coin.timer / coin.duration), 0, 1)
		local phase = t * math.pi * 9
		local wScale = math.abs(math.cos(phase))
		rx = math.max(1, math.floor(9 * wScale + 0.5))
		showHeads = (math.cos(phase) >= 0)
		local hop = math.sin(t * math.pi) * 6
		cy = math.floor(14 - hop + 0.5)
	elseif coin.result then
		showHeads = (coin.result == "HEADS")
		cy = 12
	end

	local coinFill = showHeads and c.gold or c.cyan
	local coinEdge = c.white
	local letter = showHeads and "H" or "T"

	for _, ox in ipairs({0, PANEL_WIDTH}) do
		if rx >= 7 then
			drawPanelFillCircle(ox + 32, cy, 9, coinFill)
			drawPanelCircle(ox + 32, cy, 9, coinEdge)
			drawPanelChar(ox + 30, cy - 3, string.byte(letter), c.black, coinFill, 1)
		else
			drawPanelFillRect(ox + 32 - rx, cy - 9, rx * 2, 18, coinFill)
			drawPanelRect(ox + 32 - rx, cy - 9, rx * 2, 18, coinEdge)
		end

		if coin.flipping then
			drawCenteredText(ox, 23, "FLIP...", c.white, 1)
		elseif coin.result then
			drawCenteredText(ox, 23, coin.result, coinFill, 1)
		else
			drawCenteredText(ox, 23, "OK:FLIP", c.dimWhite, 1)
		end
	end
end

-- Magic 8-Ball drawing
function _M.drawEightBallPanels()
	local c = _M.colors
	local eb = _M.eightball
	local shakeX = 0
	if eb.shaking then
		local s = math.floor(eb.timer / 55) % 4
		shakeX = (s == 0 and -3) or (s == 2 and 3) or 0
	end

	for _, ox in ipairs({0, PANEL_WIDTH}) do
		if eb.shaking or not eb.answer then
			local cx = ox + 32 + shakeX
			drawPanelFillCircle(cx, 16, 13, c.indigo)
			drawPanelCircle(cx, 16, 13, c.purple)
			drawPanelFillCircle(cx, 16, 6, c.white)
			drawPanelChar(cx - 2, 12, string.byte("8"), c.black, c.white, 1)
			if eb.shaking then
				drawPanelPixel(ox + 10, 6, c.cyan)
				drawPanelPixel(ox + 53, 8, c.purple)
				drawPanelPixel(ox + 13, 25, c.purple)
				drawPanelPixel(ox + 51, 24, c.cyan)
			end
		else
			local ans = eb.answer
			local col = c.green
			if ans.mood == "mid" then
				col = c.gold
			elseif ans.mood == "neg" then
				col = c.red
			end
			drawPanelRect(ox + 1, 1, PANEL_WIDTH - 2, PANEL_HEIGHT - 2, col)
			if ans.panel2 == "" then
				drawCenteredText(ox, 12, ans.panel1, c.white, 1)
			else
				drawCenteredText(ox, 7, ans.panel1, c.white, 1)
				drawCenteredText(ox, 18, ans.panel2, col, 1)
			end
		end
	end
end

-- Roulette drawing
function _M.drawRoulettePanels()
	local c = _M.colors
	local rl = _M.roulette
	local scrollPos = rl.scrollPos
	local centerIdx = math.floor(scrollPos + 0.5)
	local frac = scrollPos - centerIdx

	for _, ox in ipairs({0, PANEL_WIDTH}) do
		-- Gold pointer triangle at top center
		drawPanelFillTriangle(ox + 32, 8, ox + 29, 3, ox + 35, 3, c.gold)

		for k = -2, 2 do
			local wheelIdx = ((centerIdx + k - 1) % #ROULETTE_WHEEL) + 1
			local num = ROULETTE_WHEEL[wheelIdx]
			local colName = getPocketColorName(num)
			local bg = c.darkGray
			if colName == "GRN" then
				bg = c.green
			elseif colName == "RED" then
				bg = c.red
			end

			local px = 24 + (k - frac) * 16
			drawClippedFillRect(ox, px, 10, 15, 16, bg)
			if px >= 1 and px + 15 <= PANEL_WIDTH - 1 then
				local txt = tostring(num)
				local tx = math.floor(px + (15 - #txt * 6) / 2)
				drawText(ox, tx, 14, txt, c.white, 1)
			end
		end

		-- Center pocket highlight frame
		drawPanelRect(ox + 23, 9, 17, 18, c.gold)

		if not rl.spinning and rl.result ~= nil then
			local statusStr = getPocketColorName(rl.result)
			local statusCol = c.white
			if rl.outcome == "WIN" then
				statusStr = "WIN!"
				statusCol = c.gold
			elseif rl.outcome == "MISS" then
				statusStr = "MISS"
				statusCol = c.red
			end
			drawText(ox, 2, 1, tostring(rl.result), c.white, 1)
			drawText(ox, 38, 1, statusStr, statusCol, 1)
		else
			local bet = ROULETTE_BETS[rl.betIdx]
			if bet ~= "NONE" then
				drawText(ox, 2, 1, bet, c.cyan, 1)
			end
		end
	end
end

-- Proto Wheel drawing
function _M.drawProtoPanels()
	local c = _M.colors
	local pw = _M.proto
	local slice = PROTO_SLICES[pw.idx]
	local col = c[slice.color] or c.cyan

	for _, ox in ipairs({0, PANEL_WIDTH}) do
		drawPanelFillRect(ox + 2, 2, PANEL_WIDTH - 4, PANEL_HEIGHT - 4, c.darkBlue)
		drawPanelRect(ox + 2, 2, PANEL_WIDTH - 4, PANEL_HEIGHT - 4, col)
		drawPanelRect(ox + 4, 4, PANEL_WIDTH - 8, PANEL_HEIGHT - 8, pw.spinning and c.white or col)
		drawCenteredText(ox, 12, slice.label, pw.spinning and c.white or col, 1)
	end
end

function _M.drawPanels()
	clearPanelBuffer()
	if _M.state == "menu" then
		_M.drawMenuPanels()
	elseif _M.state == "dice" then
		_M.drawDicePanels()
	elseif _M.state == "coin" then
		_M.drawCoinPanels()
	elseif _M.state == "eightball" then
		_M.drawEightBallPanels()
	elseif _M.state == "roulette" then
		_M.drawRoulettePanels()
	elseif _M.state == "proto" then
		_M.drawProtoPanels()
	end
	flipPanelBuffer()
end

-- OLED UI
function _M.updateOled()
	oledClearScreen()
	oledSetFontSize(1)

	if _M.state == "menu" then
		oledSetCursor(0, 0)
		oledDrawText("LUCKY BOX  SFX:" .. (_M.muted and "OFF" or "ON"))
		for i, item in ipairs(MENU_ITEMS) do
			oledSetCursor(0, 10 + (i - 1) * 9)
			local prefix = (i == _M.menuIdx) and "> " or "  "
			oledDrawText(prefix .. item.oled)
		end
		oledSetCursor(0, 56)
		oledDrawText("OK:Go L/R:Sfx BK:Exit")
	elseif _M.state == "dice" then
		local d = _M.dice
		oledSetCursor(0, 0)
		oledDrawText("DICE ROLLER (d1-100)")

		oledSetCursor(0, 12)
		oledDrawText("DIE: d" .. tostring(d.sides) .. (d.rolling and " [ROLL]" or ""))

		oledSetCursor(0, 24)
		local resStr = d.result and tostring(d.result) or "--"
		local tag = ""
		if not d.rolling and d.result then
			if d.sides >= 4 and d.result == d.sides then
				tag = " MAX!"
			elseif d.sides >= 6 and d.result == 1 then
				tag = " MIN!"
			end
		end
		oledDrawText("RESULT: " .. resStr .. tag)

		oledSetCursor(0, 35)
		local histStr = #d.history > 0 and table.concat(d.history, ",") or "--"
		if #histStr > 15 then
			histStr = string.sub(histStr, 1, 15)
		end
		oledDrawText("HIST: " .. histStr)

		oledSetCursor(0, 46)
		oledDrawText("OK:Roll L/R:Preset")
		oledSetCursor(0, 56)
		oledDrawText("U/D:+/-1  BK:Menu")
	elseif _M.state == "coin" then
		local cn = _M.coin
		oledSetCursor(0, 0)
		oledDrawText("COIN FLIP")

		oledSetCursor(0, 13)
		local lastStr = cn.flipping and "FLIPPING..." or (cn.result or "--")
		oledDrawText("LAST: " .. lastStr)

		oledSetCursor(0, 25)
		oledDrawText("H:" .. tostring(cn.heads) .. "  T:" .. tostring(cn.tails))

		oledSetCursor(0, 36)
		if cn.streakCount > 0 and cn.streakSide then
			oledDrawText("STREAK: " .. tostring(cn.streakCount) .. "x " .. cn.streakSide)
		else
			oledDrawText("STREAK: --")
		end

		oledSetCursor(0, 47)
		oledDrawText("OK:Flip")
		oledSetCursor(0, 56)
		oledDrawText("BK:Menu")
	elseif _M.state == "eightball" then
		local eb = _M.eightball
		oledSetCursor(0, 0)
		oledDrawText("MAGIC 8-BALL")

		if eb.shaking then
			oledSetCursor(0, 15)
			oledDrawText("Shaking...")
		elseif eb.answer then
			oledSetCursor(0, 13)
			oledDrawText(eb.answer.oled1)
			if eb.answer.oled2 ~= "" then
				oledSetCursor(0, 23)
				oledDrawText(eb.answer.oled2)
			end
		else
			oledSetCursor(0, 15)
			oledDrawText("Ask a question...")
		end

		oledSetCursor(0, 36)
		oledDrawText("ASKED: " .. tostring(eb.asked))
		oledSetCursor(0, 47)
		oledDrawText("OK:Shake")
		oledSetCursor(0, 56)
		oledDrawText("BK:Menu")
	elseif _M.state == "roulette" then
		local rl = _M.roulette
		oledSetCursor(0, 0)
		oledDrawText("ROULETTE (0-36)")

		oledSetCursor(0, 12)
		oledDrawText("BET:" .. ROULETTE_BETS[rl.betIdx] .. " W:" .. tostring(rl.wins) .. "/" .. tostring(rl.spins))

		oledSetCursor(0, 24)
		if rl.spinning then
			oledDrawText("HIT: Spinning...")
		elseif rl.result ~= nil then
			oledDrawText("HIT: " .. tostring(rl.result) .. " " .. getPocketColorName(rl.result))
		else
			oledDrawText("HIT: --")
		end

		oledSetCursor(0, 35)
		oledDrawText("STATUS: " .. rl.outcome)

		oledSetCursor(0, 46)
		oledDrawText("OK:Spin L/R:Bet")
		oledSetCursor(0, 56)
		oledDrawText("BK:Menu")
	elseif _M.state == "proto" then
		local pw = _M.proto
		oledSetCursor(0, 0)
		oledDrawText("PROTO WHEEL")

		oledSetCursor(0, 13)
		if pw.spinning then
			oledDrawText("RESULT: Spinning...")
		elseif pw.result then
			oledDrawText("RESULT: " .. pw.result)
		else
			oledDrawText("RESULT: --")
		end

		oledSetCursor(0, 25)
		oledDrawText("SPINS: " .. tostring(pw.spins))

		oledSetCursor(0, 36)
		oledDrawText("LAST: " .. (pw.prevResult or "--"))

		oledSetCursor(0, 47)
		oledDrawText("OK:Spin")
		oledSetCursor(0, 56)
		oledDrawText("BK:Menu")
	end

	oledDisplay()
end

-- State actions
function _M.enterMode(modeId)
	_M.stopBuzzer()
	_M.state = modeId
	if modeId == "dice" then
		_M.dice.rolling = false
	elseif modeId == "coin" then
		_M.coin.flipping = false
	elseif modeId == "eightball" then
		_M.eightball.shaking = false
	elseif modeId == "roulette" then
		_M.roulette.spinning = false
	elseif modeId == "proto" then
		_M.proto.spinning = false
	end
	_M.playTick(740, 45)
	_M.updateOled()
end

function _M.returnToMenu()
	_M.stopBuzzer()
	_M.state = "menu"
	_M.playTick(440, 40)
	_M.updateOled()
end

function _M.startDiceRoll()
	local d = _M.dice
	d.rolling = true
	d.timer = 800
	d.duration = 800
	d.tickTimer = 0
	d.target = math.random(1, d.sides)
	d.animVal = math.random(1, d.sides)
	_M.updateOled()
end

function _M.setDicePreset(delta)
	local d = _M.dice
	local cur = d.sides
	if delta > 0 then
		for _, p in ipairs(DICE_PRESETS) do
			if p > cur then
				d.sides = p
				d.result = nil
				_M.playTick(600, 30)
				_M.updateOled()
				return
			end
		end
		d.sides = DICE_PRESETS[1]
	else
		for i = #DICE_PRESETS, 1, -1 do
			if DICE_PRESETS[i] < cur then
				d.sides = DICE_PRESETS[i]
				d.result = nil
				_M.playTick(540, 30)
				_M.updateOled()
				return
			end
		end
		d.sides = DICE_PRESETS[#DICE_PRESETS]
	end
	d.result = nil
	_M.playTick(580, 30)
	_M.updateOled()
end

function _M.adjustDiceSides(delta)
	local d = _M.dice
	d.sides = d.sides + delta
	if d.sides > 100 then
		d.sides = 1
	elseif d.sides < 1 then
		d.sides = 100
	end
	d.result = nil
	_M.playTick(500 + d.sides * 3, 25)
	_M.updateOled()
end

function _M.startCoinFlip()
	local cn = _M.coin
	cn.flipping = true
	cn.timer = 900
	cn.duration = 900
	cn.lastHalf = -1
	cn.target = (math.random(0, 1) == 0) and "HEADS" or "TAILS"
	_M.updateOled()
end

function _M.startEightBall()
	local eb = _M.eightball
	eb.shaking = true
	eb.timer = 900
	eb.tickTimer = 0
	eb.targetIdx = math.random(1, #EIGHT_BALL_ANSWERS)
	_M.updateOled()
end

function _M.startRouletteSpin()
	local rl = _M.roulette
	rl.spinning = true
	rl.timer = 0
	rl.duration = 1700
	rl.startPos = rl.scrollPos
	local extraPockets = math.random(24, 58)
	rl.targetPos = rl.startPos + extraPockets
	rl.lastPocket = math.floor(rl.startPos + 0.5)
	rl.outcome = "SPINNING"
	_M.updateOled()
end

function _M.evaluateRouletteBet(num, betName)
	if betName == "NONE" then
		return "LANDED"
	elseif betName == "RED" then
		return ROULETTE_RED_NUMS[num] and "WIN" or "MISS"
	elseif betName == "BLK" then
		return (num ~= 0 and not ROULETTE_RED_NUMS[num]) and "WIN" or "MISS"
	elseif betName == "EVEN" then
		return (num ~= 0 and num % 2 == 0) and "WIN" or "MISS"
	elseif betName == "ODD" then
		return (num ~= 0 and num % 2 == 1) and "WIN" or "MISS"
	elseif betName == "GRN" then
		return (num == 0) and "WIN" or "MISS"
	end
	return "LANDED"
end

function _M.startProtoSpin()
	local pw = _M.proto
	pw.spinning = true
	pw.timer = 0
	pw.duration = 1200
	pw.stepsRemaining = math.random(16, 28)
	pw.stepDelay = 35
	pw.stepTimer = 0
	_M.updateOled()
end

function _M.onSetup()
	setPanelManaged(false)
	math.randomseed(millis())

	_M.colors = {
		black = 0,
		white = color565(255, 255, 255),
		dimWhite = color565(140, 140, 155),
		red = color565(255, 45, 45),
		green = color565(40, 225, 70),
		blue = color565(45, 140, 255),
		cyan = color565(45, 215, 255),
		gold = color565(255, 210, 40),
		orange = color565(255, 130, 35),
		pink = color565(255, 75, 180),
		purple = color565(175, 75, 255),
		indigo = color565(25, 25, 95),
		darkBlue = color565(12, 22, 48),
		dimBlue = color565(35, 70, 135),
		darkGray = color565(38, 40, 48),
	}

	_M.muted = false
	_M.state = "menu"
	_M.menuIdx = 1

	_M.dice = {sides = 6, rolling = false, result = nil, animVal = 6, history = {}, timer = 0, duration = 800, tickTimer = 0}
	_M.coin = {flipping = false, result = nil, heads = 0, tails = 0, streakSide = nil, streakCount = 0, timer = 0, duration = 900, lastHalf = -1}
	_M.eightball = {shaking = false, answer = nil, asked = 0, timer = 0, tickTimer = 0, targetIdx = 1}
	_M.roulette = {spinning = false, scrollPos = 1, startPos = 1, targetPos = 1, lastPocket = 1, result = nil, betIdx = 1, outcome = "READY", wins = 0, spins = 0, timer = 0, duration = 1700}
	_M.proto = {spinning = false, idx = 1, result = nil, prevResult = nil, spins = 0, stepsRemaining = 0, stepDelay = 35, stepTimer = 0, timer = 0, duration = 1200}

	_M.stopBuzzer()
	_M.updateOled()
	_M.drawPanels()
end

function _M.onLoop(dt)
	local stepMs = math.min(dt, 100)
	_M.updateBuzzer(stepMs)

	if _M.state == "menu" then
		if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
			_M.shouldStop = true
			return true
		end
		if input.readButtonStatus(BUTTON_UP) == BUTTON_JUST_PRESSED then
			_M.menuIdx = _M.menuIdx - 1
			if _M.menuIdx < 1 then _M.menuIdx = #MENU_ITEMS end
			_M.playTick(520, 30)
			_M.updateOled()
		elseif input.readButtonStatus(BUTTON_DOWN) == BUTTON_JUST_PRESSED then
			_M.menuIdx = (_M.menuIdx % #MENU_ITEMS) + 1
			_M.playTick(520, 30)
			_M.updateOled()
		elseif input.readButtonStatus(BUTTON_LEFT) == BUTTON_JUST_PRESSED or input.readButtonStatus(BUTTON_RIGHT) == BUTTON_JUST_PRESSED then
			_M.muted = not _M.muted
			if _M.muted then
				_M.stopBuzzer()
			else
				_M.playTick(660, 40)
			end
			_M.updateOled()
		elseif input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
			_M.enterMode(MENU_ITEMS[_M.menuIdx].id)
		end

	elseif _M.state == "dice" then
		if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
			_M.returnToMenu()
		elseif not _M.dice.rolling then
			if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
				_M.startDiceRoll()
			elseif input.readButtonStatus(BUTTON_LEFT) == BUTTON_JUST_PRESSED then
				_M.setDicePreset(-1)
			elseif input.readButtonStatus(BUTTON_RIGHT) == BUTTON_JUST_PRESSED then
				_M.setDicePreset(1)
			elseif input.readButtonStatus(BUTTON_UP) == BUTTON_JUST_PRESSED then
				_M.adjustDiceSides(1)
			elseif input.readButtonStatus(BUTTON_DOWN) == BUTTON_JUST_PRESSED then
				_M.adjustDiceSides(-1)
			end
		else
			local d = _M.dice
			d.timer = d.timer - stepMs
			d.tickTimer = d.tickTimer - stepMs
			if d.tickTimer <= 0 then
				local prog = clamp(1 - (d.timer / d.duration), 0, 1)
				d.animVal = math.random(1, d.sides)
				d.tickTimer = 45 + prog * 110
				_M.playTick(420 + (d.animVal % 12) * 35, 22)
			end
			if d.timer <= 0 then
				d.rolling = false
				d.result = d.target
				table.insert(d.history, 1, d.result)
				if #d.history > 4 then
					table.remove(d.history)
				end
				if d.sides >= 4 and d.result == d.sides then
					_M.queueNotes({{659, 80, 15}, {784, 80, 15}, {1047, 160, 0}})
				elseif d.sides >= 6 and d.result == 1 then
					_M.queueNotes({{220, 110, 20}, {147, 200, 0}})
				else
					_M.playTick(880, 70)
				end
				_M.updateOled()
			end
		end

	elseif _M.state == "coin" then
		if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
			_M.returnToMenu()
		elseif not _M.coin.flipping then
			if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
				_M.startCoinFlip()
			end
		else
			local cn = _M.coin
			cn.timer = cn.timer - stepMs
			local t = clamp(1 - (cn.timer / cn.duration), 0, 1)
			local half = math.floor(t * 9)
			if half ~= cn.lastHalf then
				cn.lastHalf = half
				_M.playTick(760 + (half % 2) * 180, 20)
			end
			if cn.timer <= 0 then
				cn.flipping = false
				cn.result = cn.target
				if cn.result == "HEADS" then
					cn.heads = cn.heads + 1
					_M.queueNotes({{784, 70, 20}, {1047, 120, 0}})
				else
					cn.tails = cn.tails + 1
					_M.queueNotes({{659, 70, 20}, {880, 120, 0}})
				end
				local shortSide = (cn.result == "HEADS") and "H" or "T"
				if cn.streakSide == shortSide then
					cn.streakCount = cn.streakCount + 1
				else
					cn.streakSide = shortSide
					cn.streakCount = 1
				end
				_M.updateOled()
			end
		end

	elseif _M.state == "eightball" then
		if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
			_M.returnToMenu()
		elseif not _M.eightball.shaking then
			if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
				_M.startEightBall()
			end
		else
			local eb = _M.eightball
			eb.timer = eb.timer - stepMs
			eb.tickTimer = eb.tickTimer - stepMs
			if eb.tickTimer <= 0 then
				eb.tickTimer = 90
				_M.playTick(320 + math.random(0, 6) * 45, 30)
			end
			if eb.timer <= 0 then
				eb.shaking = false
				eb.answer = EIGHT_BALL_ANSWERS[eb.targetIdx]
				eb.asked = eb.asked + 1
				if eb.answer.mood == "pos" then
					_M.queueNotes({{523, 75, 15}, {659, 75, 15}, {784, 140, 0}})
				elseif eb.answer.mood == "mid" then
					_M.queueNotes({{440, 90, 25}, {494, 130, 0}})
				else
					_M.queueNotes({{330, 100, 20}, {247, 190, 0}})
				end
				_M.updateOled()
			end
		end

	elseif _M.state == "roulette" then
		if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
			_M.returnToMenu()
		elseif not _M.roulette.spinning then
			if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
				_M.startRouletteSpin()
			elseif input.readButtonStatus(BUTTON_LEFT) == BUTTON_JUST_PRESSED then
				_M.roulette.betIdx = _M.roulette.betIdx - 1
				if _M.roulette.betIdx < 1 then _M.roulette.betIdx = #ROULETTE_BETS end
				_M.playTick(540, 30)
				_M.updateOled()
			elseif input.readButtonStatus(BUTTON_RIGHT) == BUTTON_JUST_PRESSED then
				_M.roulette.betIdx = (_M.roulette.betIdx % #ROULETTE_BETS) + 1
				_M.playTick(540, 30)
				_M.updateOled()
			end
		else
			local rl = _M.roulette
			rl.timer = rl.timer + stepMs
			local t = clamp(rl.timer / rl.duration, 0, 1)
			local eased = 1 - ((1 - t) * (1 - t) * (1 - t))
			rl.scrollPos = rl.startPos + (rl.targetPos - rl.startPos) * eased

			local pocket = math.floor(rl.scrollPos + 0.5)
			if pocket ~= rl.lastPocket then
				rl.lastPocket = pocket
				_M.playTick(580 + (pocket % 3) * 90, 18)
			end

			if t >= 1 then
				rl.spinning = false
				rl.scrollPos = rl.targetPos
				local wheelIdx = ((rl.targetPos - 1) % #ROULETTE_WHEEL) + 1
				rl.result = ROULETTE_WHEEL[wheelIdx]
				rl.spins = rl.spins + 1
				rl.outcome = _M.evaluateRouletteBet(rl.result, ROULETTE_BETS[rl.betIdx])
				if rl.outcome == "WIN" then
					rl.wins = rl.wins + 1
					_M.queueNotes({{587, 80, 15}, {784, 80, 15}, {1047, 170, 0}})
				elseif rl.outcome == "MISS" then
					_M.queueNotes({{247, 120, 20}, {185, 200, 0}})
				else
					_M.playTick(880, 75)
				end
				_M.updateOled()
			end
		end

	elseif _M.state == "proto" then
		if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
			_M.returnToMenu()
		elseif not _M.proto.spinning then
			if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
				_M.startProtoSpin()
			end
		else
			local pw = _M.proto
			pw.stepTimer = pw.stepTimer - stepMs
			if pw.stepTimer <= 0 then
				pw.idx = (pw.idx % #PROTO_SLICES) + 1
				pw.stepsRemaining = pw.stepsRemaining - 1
				pw.stepDelay = pw.stepDelay * 1.12
				pw.stepTimer = pw.stepDelay
				_M.playTick(440 + pw.idx * 55, 24)
				if pw.stepsRemaining <= 0 then
					pw.spinning = false
					pw.prevResult = pw.result
					pw.result = PROTO_SLICES[pw.idx].label
					pw.spins = pw.spins + 1
					_M.queueNotes({{659, 75, 15}, {880, 140, 0}})
					_M.updateOled()
				end
			end
		end
	end

	_M.drawPanels()
end

function _M.onClose()
	_M.stopBuzzer()
	_M.colors = nil
	_M.dice = nil
	_M.coin = nil
	_M.eightball = nil
	_M.roulette = nil
	_M.proto = nil
	collectgarbage()
end

return _M
