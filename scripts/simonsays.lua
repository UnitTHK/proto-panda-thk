-- Simon Says memory game for Proto Panda.
-- Maps the 4 D-pad directions to colored pads with synchronized buzzer tones.

local _M = {
	VERSION_REQUIRED = "3.2.1",
	shouldStop = false,
}

local input = require("input")

local PANEL_WIDTH = 64
local BEST_DICT_KEY = "simon_best"

local PAD_UP = 1
local PAD_RIGHT = 2
local PAD_DOWN = 3
local PAD_LEFT = 4

local BUTTON_TO_PAD = {
	{button = BUTTON_UP, pad = PAD_UP},
	{button = BUTTON_RIGHT, pad = PAD_RIGHT},
	{button = BUTTON_DOWN, pad = PAD_DOWN},
	{button = BUTTON_LEFT, pad = PAD_LEFT},
}

local function drawCenteredText(panelOffset, y, str, color)
	local x = panelOffset + math.floor((PANEL_WIDTH - #str * 6) / 2)
	for i = 1, #str do
		drawPanelChar(x + (i - 1) * 6, y, string.byte(str, i), color, 0, 1)
	end
end

local function drawPadArrow(panelOffset, padId, color)
	local ox = panelOffset
	if padId == PAD_UP then
		drawPanelFillRect(ox + 31, 3, 2, 1, color)
		drawPanelFillRect(ox + 30, 4, 4, 1, color)
		drawPanelFillRect(ox + 29, 5, 6, 1, color)
	elseif padId == PAD_RIGHT then
		drawPanelFillRect(ox + 52, 13, 1, 6, color)
		drawPanelFillRect(ox + 53, 14, 1, 4, color)
		drawPanelFillRect(ox + 54, 15, 1, 2, color)
	elseif padId == PAD_DOWN then
		drawPanelFillRect(ox + 29, 25, 6, 1, color)
		drawPanelFillRect(ox + 30, 26, 4, 1, color)
		drawPanelFillRect(ox + 31, 27, 2, 1, color)
	elseif padId == PAD_LEFT then
		drawPanelFillRect(ox + 9, 15, 1, 2, color)
		drawPanelFillRect(ox + 10, 14, 1, 4, color)
		drawPanelFillRect(ox + 11, 13, 1, 6, color)
	end
end

local function loadBestScore()
	local ok, val = pcall(dictGet, BEST_DICT_KEY)
	if ok and val then
		return tonumber(val) or 0
	end
	return 0
end

local function saveBestScore(best)
	pcall(function()
		dictSet(BEST_DICT_KEY, tostring(best))
		dictSave()
	end)
end

function _M.stopBuzzer()
	noTone()
	_M.buzzerQueue = nil
	_M.buzzerQueueIdx = 1
	_M.buzzerOnMs = 0
	_M.buzzerGapMs = 0
	_M.buzzerPlaying = false
end

function _M.playTone(freq, durationMs)
	_M.buzzerQueue = nil
	_M.buzzerQueueIdx = 1
	_M.buzzerGapMs = 0
	_M.buzzerOnMs = durationMs
	_M.buzzerPlaying = true
	tone(freq)
end

function _M.queueNotes(notes)
	if not notes or #notes == 0 then
		_M.stopBuzzer()
		return
	end
	_M.buzzerQueue = notes
	_M.buzzerQueueIdx = 1
	local first = notes[1]
	_M.buzzerOnMs = first[2]
	_M.buzzerGapMs = first[3] or 0
	_M.buzzerPlaying = true
	tone(first[1])
end

function _M.updateBuzzer(dt)
	if _M.buzzerPlaying then
		_M.buzzerOnMs = _M.buzzerOnMs - dt
		if _M.buzzerOnMs <= 0 then
			noTone()
			_M.buzzerPlaying = false
			if not _M.buzzerQueue then
				return
			end
			if _M.buzzerGapMs <= 0 then
				_M.buzzerQueueIdx = _M.buzzerQueueIdx + 1
				local nxt = _M.buzzerQueue[_M.buzzerQueueIdx]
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
			_M.buzzerQueueIdx = _M.buzzerQueueIdx + 1
			local nxt = _M.buzzerQueue[_M.buzzerQueueIdx]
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

function _M.updateOled()
	oledClearScreen()
	oledSetFontSize(1)

	oledSetCursor(0, 0)
	oledDrawText("SIMON SAYS")

	oledSetCursor(0, 14)
	if _M.state == "title" then
		oledDrawText("PRESS OK TO START")
	elseif _M.state == "watch" then
		oledDrawText("WATCH: ROUND " .. tostring(#_M.sequence))
	elseif _M.state == "input" then
		oledDrawText("YOUR TURN: " .. tostring(_M.inputIndex - 1) .. "/" .. tostring(#_M.sequence))
	elseif _M.state == "round_clear" then
		oledDrawText("ROUND " .. tostring(#_M.sequence) .. " CLEAR!")
	elseif _M.state == "fail" then
		oledDrawText("WRONG! MISS")
	elseif _M.state == "gameover" then
		if _M.newBest then
			oledDrawText("GAME OVER! NEW BEST!")
		else
			oledDrawText("GAME OVER")
		end
	end

	oledSetCursor(0, 28)
	oledDrawText("SCORE:" .. tostring(_M.score) .. " BEST:" .. tostring(_M.bestScore))

	oledSetCursor(0, 42)
	oledDrawText("U:G R:R D:Y L:B")

	oledSetCursor(0, 54)
	oledDrawText("OK:Start  BK:Exit")
	oledDisplay()
end

function _M.drawPanels()
	clearPanelBuffer()

	if _M.state == "gameover" then
		local scColor = _M.newBest and _M.colors.gold or _M.colors.white
		local scStr = "SC:" .. tostring(_M.score)
		for _, panelOffset in ipairs({0, PANEL_WIDTH}) do
			drawCenteredText(panelOffset, 3, "GAME", _M.colors.red)
			drawCenteredText(panelOffset, 12, "OVER", _M.colors.red)
			drawCenteredText(panelOffset, 22, scStr, scColor)
		end
		flipPanelBuffer()
		return
	end

	local borderColor = _M.colors.dimBorder
	if _M.state == "watch" then
		borderColor = _M.colors.cyan
	elseif _M.state == "input" then
		borderColor = _M.colors.green
	elseif _M.state == "round_clear" then
		borderColor = _M.colors.gold
	elseif _M.state == "fail" then
		borderColor = _M.colors.red
	end

	local centerLabel = tostring(#_M.sequence)
	if _M.state == "title" then
		centerLabel = "OK"
	elseif _M.state == "fail" then
		centerLabel = "!!"
	end

	for _, panelOffset in ipairs({0, PANEL_WIDTH}) do
		for padId = 1, 4 do
			local pad = _M.pads[padId]
			local isLit = _M.allLit or (_M.litPad == padId)
			local fill = isLit and pad.lit or pad.dim
			local arrowColor = isLit and _M.colors.white or pad.lit

			drawPanelFillRect(panelOffset + pad.x, pad.y, pad.w, pad.h, fill)
			if isLit then
				drawPanelRect(panelOffset + pad.x, pad.y, pad.w, pad.h, _M.colors.white)
			end
			drawPadArrow(panelOffset, padId, arrowColor)
		end

		drawPanelRect(panelOffset + 21, 11, 22, 10, borderColor)
		drawCenteredText(panelOffset, 13, centerLabel, _M.colors.white)
	end

	flipPanelBuffer()
end

function _M.enterWatchState()
	_M.state = "watch"
	_M.litPad = nil
	_M.allLit = false
	_M.watchIndex = 0
	_M.watchPhase = "pre"
	_M.stateTimer = 450
	_M.updateOled()
end

function _M.startGame()
	_M.stopBuzzer()
	_M.sequence = {math.random(1, 4)}
	_M.score = 0
	_M.newBest = false
	_M.inputIndex = 1
	_M.expectedPad = nil
	_M.enterWatchState()
end

function _M.onSetup()
	setPanelManaged(false)
	math.randomseed(millis())

	_M.colors = {
		white = color565(255, 255, 255),
		red = color565(255, 45, 45),
		green = color565(40, 255, 60),
		cyan = color565(45, 210, 255),
		gold = color565(255, 210, 40),
		dimBorder = color565(90, 90, 110),
	}

	_M.pads = {
		[PAD_UP] = {x = 20, y = 1, w = 24, h = 9, dim = color565(0, 55, 0), lit = color565(40, 255, 60), freq = 659},
		[PAD_RIGHT] = {x = 45, y = 7, w = 17, h = 18, dim = color565(65, 0, 0), lit = color565(255, 45, 45), freq = 554},
		[PAD_DOWN] = {x = 20, y = 22, w = 24, h = 9, dim = color565(60, 50, 0), lit = color565(255, 235, 40), freq = 440},
		[PAD_LEFT] = {x = 2, y = 7, w = 17, h = 18, dim = color565(0, 35, 70), lit = color565(45, 175, 255), freq = 330},
	}

	_M.stopBuzzer()
	_M.bestScore = loadBestScore()
	_M.score = 0
	_M.newBest = false
	_M.sequence = {}
	_M.inputIndex = 1
	_M.expectedPad = nil
	_M.state = "title"
	_M.litPad = 1
	_M.allLit = false
	_M.stateTimer = 350

	_M.updateOled()
	_M.drawPanels()
end

function _M.onLoop(dt)
	if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
		_M.shouldStop = true
		return true
	end

	local stepMs = math.min(dt, 100)
	_M.updateBuzzer(stepMs)

	if _M.state == "title" then
		_M.stateTimer = _M.stateTimer - stepMs
		if _M.stateTimer <= 0 then
			_M.litPad = (_M.litPad % 4) + 1
			_M.stateTimer = 350
		end
		if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
			_M.startGame()
		end
	elseif _M.state == "watch" then
		_M.stateTimer = _M.stateTimer - stepMs
		if _M.stateTimer <= 0 then
			local round = #_M.sequence
			local stepOnMs = math.max(210, 480 - round * 18)
			local stepOffMs = math.max(95, 180 - round * 6)

			if _M.watchPhase == "pre" or _M.watchPhase == "off" then
				_M.watchIndex = _M.watchIndex + 1
				if _M.watchIndex > round then
					_M.litPad = nil
					_M.state = "input"
					_M.inputIndex = 1
					_M.stateTimer = 0
					_M.updateOled()
				else
					local padId = _M.sequence[_M.watchIndex]
					_M.litPad = padId
					_M.watchPhase = "on"
					_M.stateTimer = stepOnMs
					_M.playTone(_M.pads[padId].freq, stepOnMs)
				end
			elseif _M.watchPhase == "on" then
				_M.litPad = nil
				_M.watchPhase = "off"
				_M.stateTimer = stepOffMs
			end
		end
	elseif _M.state == "input" then
		if _M.litPad ~= nil then
			_M.stateTimer = _M.stateTimer - stepMs
			if _M.stateTimer <= 0 then
				_M.litPad = nil
			end
		end

		local pressedPad = nil
		for _, mapping in ipairs(BUTTON_TO_PAD) do
			if input.readButtonStatus(mapping.button) == BUTTON_JUST_PRESSED then
				pressedPad = mapping.pad
				break
			end
		end

		if pressedPad then
			_M.litPad = pressedPad
			_M.stateTimer = 220

			if pressedPad == _M.sequence[_M.inputIndex] then
				_M.playTone(_M.pads[pressedPad].freq, 180)
				_M.inputIndex = _M.inputIndex + 1
				if _M.inputIndex > #_M.sequence then
					_M.score = #_M.sequence
					if _M.score > _M.bestScore then
						_M.bestScore = _M.score
						_M.newBest = true
						saveBestScore(_M.bestScore)
					end
					_M.state = "round_clear"
					_M.allLit = true
					_M.litPad = nil
					_M.stateTimer = 550
					_M.queueNotes({
						{523, 85, 20},
						{659, 85, 20},
						{784, 150, 0},
					})
				end
				_M.updateOled()
			else
				_M.expectedPad = _M.sequence[_M.inputIndex]
				_M.state = "fail"
				_M.allLit = false
				_M.litPad = _M.expectedPad
				_M.stateTimer = 900
				_M.queueNotes({
					{185, 180, 30},
					{130, 320, 0},
				})
				_M.updateOled()
			end
		end
	elseif _M.state == "round_clear" then
		_M.stateTimer = _M.stateTimer - stepMs
		_M.allLit = (_M.stateTimer > 220)
		if _M.stateTimer <= 0 then
			_M.allLit = false
			_M.sequence[#_M.sequence + 1] = math.random(1, 4)
			_M.inputIndex = 1
			_M.enterWatchState()
		end
	elseif _M.state == "fail" then
		_M.stateTimer = _M.stateTimer - stepMs
		if math.floor(_M.stateTimer / 150) % 2 == 0 then
			_M.litPad = _M.expectedPad
		else
			_M.litPad = nil
		end
		if _M.stateTimer <= 0 then
			_M.litPad = nil
			_M.state = "gameover"
			_M.updateOled()
		end
	elseif _M.state == "gameover" then
		if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
			_M.startGame()
		end
	end

	_M.drawPanels()
end

function _M.onClose()
	_M.stopBuzzer()
	_M.sequence = nil
	_M.pads = nil
	_M.colors = nil
	collectgarbage()
end

return _M
