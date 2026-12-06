-- Bad Apple!! video + synchronized buzzer melody player for Proto Panda.
-- Reads pre-encoded PBA1 rectangle frames and buzzer notes from /scripts/badapple.bin.

local _M = {
	VERSION_REQUIRED = "3.2.1",
	shouldStop = false,
}

local input = require("input")

local DATA_PATH = "/scripts/badapple.bin"
local PANEL_WIDTH = 64
local PANEL_HEIGHT = 32
local READ_CHUNK = 4096

local function u16le(s, pos)
	local b1, b2 = string.byte(s, pos, pos + 1)
	return b1 + b2 * 256
end

local function u32le(s, pos)
	local b1, b2, b3, b4 = string.byte(s, pos, pos + 3)
	return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

local function formatTime(ms)
	local totalSec = math.floor(math.max(0, ms) / 1000)
	local mins = math.floor(totalSec / 60)
	local secs = totalSec % 60
	return string.format("%02d:%02d", mins, secs)
end

function _M.readBytes(n)
	if n == 0 then
		return ""
	end
	if not _M.file then
		return nil
	end

	local avail = #_M.buf - _M.bufPos + 1
	if avail >= n then
		local out = string.sub(_M.buf, _M.bufPos, _M.bufPos + n - 1)
		_M.bufPos = _M.bufPos + n
		return out
	end

	local parts = {}
	local remaining = n
	if avail > 0 then
		parts[1] = string.sub(_M.buf, _M.bufPos)
		remaining = remaining - avail
	end
	_M.buf = ""
	_M.bufPos = 1

	while remaining > 0 do
		local toRead = remaining > READ_CHUNK and remaining or READ_CHUNK
		local chunk = _M.file:read(toRead)
		if not chunk or #chunk == 0 then
			return nil
		end
		if #chunk >= remaining then
			parts[#parts + 1] = string.sub(chunk, 1, remaining)
			if #chunk > remaining then
				_M.buf = chunk
				_M.bufPos = remaining + 1
			end
			remaining = 0
		else
			parts[#parts + 1] = chunk
			remaining = remaining - #chunk
		end
	end

	return table.concat(parts)
end

function _M.rewindVideo()
	_M.buf = ""
	_M.bufPos = 1
	if _M.file then
		local ok, pos = pcall(function()
			return _M.file:seek("set", _M.videoOffset)
		end)
		if ok and pos then
			return true
		end
		pcall(function()
			_M.file:close()
		end)
		_M.file = nil
	end

	_M.file = io.open(DATA_PATH, "r")
	if not _M.file then
		return false
	end
	if _M.videoOffset > 0 then
		local skipped = _M.readBytes(_M.videoOffset)
		if not skipped or #skipped < _M.videoOffset then
			return false
		end
	end
	return true
end

function _M.readNextFrame()
	local hdr = _M.readBytes(3)
	if not hdr or #hdr < 3 then
		return false
	end
	local bg, r1, r2 = string.byte(hdr, 1, 3)
	local rectCount = r1 + r2 * 256
	local rectBytes = rectCount * 4
	local rects = ""
	if rectBytes > 0 then
		rects = _M.readBytes(rectBytes)
		if not rects or #rects < rectBytes then
			return false
		end
	end
	_M.curBg = bg
	_M.curRectCount = rectCount
	_M.curRects = rects
	_M.currentFrame = _M.currentFrame + 1
	return true
end

function _M.renderCurrentFrame()
	if not _M.curRects then
		return
	end

	local ox = _M.offsetX
	local w = _M.width
	local h = _M.height
	local bgWhite = (_M.curBg == 1) ~= _M.inverted
	local fgColor = bgWhite and _M.black or _M.white

	clearPanelBuffer()
	if bgWhite then
		drawPanelFillRect(ox, 0, w, h, _M.white)
		drawPanelFillRect(PANEL_WIDTH + ox, 0, w, h, _M.white)
	end

	local rects = _M.curRects
	local rectCount = _M.curRectCount
	local mirrored = _M.mirrored
	local pos = 1

	for _ = 1, rectCount do
		local x, y, rw, rh = string.byte(rects, pos, pos + 3)
		pos = pos + 4
		drawPanelFillRect(ox + x, y, rw, rh, fgColor)
		if mirrored then
			drawPanelFillRect(PANEL_WIDTH + ox + (w - x - rw), y, rw, rh, fgColor)
		else
			drawPanelFillRect(PANEL_WIDTH + ox + x, y, rw, rh, fgColor)
		end
	end

	flipPanelBuffer()
end

function _M.updateOled()
	oledClearScreen()
	oledSetFontSize(1)

	if _M.errorMsg then
		oledSetCursor(0, 0)
		oledDrawText("BAD APPLE ERROR")
		oledSetCursor(0, 16)
		oledDrawText(_M.errorMsg)
		oledSetCursor(0, 54)
		oledDrawText("BACK: Exit")
		oledDisplay()
		return
	end

	oledSetCursor(0, 0)
	if _M.paused then
		oledDrawText("BAD APPLE!! [PAUSE]")
	else
		oledDrawText("BAD APPLE!!")
	end

	oledSetCursor(0, 12)
	oledDrawText(formatTime(_M.elapsedMs) .. " / " .. formatTime(_M.totalDurationMs))

	oledDrawRect(0, 24, 128, 8, 1)
	if _M.totalDurationMs > 0 then
		local ratio = math.max(0, math.min(1, _M.elapsedMs / _M.totalDurationMs))
		local barW = math.floor(ratio * 124)
		if barW > 0 then
			oledDrawFilledRect(2, 26, barW, 4, 1)
		end
	end

	local sfx = _M.muted and "OFF" or "ON "
	local mir = _M.mirrored and "Y" or "N"
	local inv = _M.inverted and "Y" or "N"
	oledSetCursor(0, 36)
	oledDrawText("SFX:" .. sfx .. " MIR:" .. mir .. " INV:" .. inv)

	oledSetCursor(0, 46)
	oledDrawText("OK:Play UP:Sfx DN:Rst")
	oledSetCursor(0, 56)
	oledDrawText("L:Mir R:Inv BK:Exit")
	oledDisplay()
end

function _M.drawErrorPanel()
	clearPanelBuffer()
	local red = color565(255, 50, 50)
	local msg = "NO BIN"
	for i = 1, #msg do
		local c = string.byte(msg, i)
		drawPanelChar(14 + (i - 1) * 6, 12, c, red, 0, 1)
		drawPanelChar(78 + (i - 1) * 6, 12, c, red, 0, 1)
	end
	flipPanelBuffer()
end

function _M.stopBuzzer()
	if _M.playingFreq ~= 0 then
		noTone()
		_M.playingFreq = 0
	end
	_M.activeNoteEndMs = 0
end

function _M.updateAudio()
	if _M.paused or _M.muted or _M.noteCount == 0 or not _M.audioData then
		_M.stopBuzzer()
		return
	end

	local newFreq = nil
	local newEndMs = 0
	local elapsed = _M.elapsedMs
	local audioData = _M.audioData
	local noteCount = _M.noteCount

	while _M.noteIndex <= noteCount do
		local pos = (_M.noteIndex - 1) * 6 + 1
		local startMs = u16le(audioData, pos) * 10
		if startMs > elapsed then
			break
		end
		local durMs = u16le(audioData, pos + 2)
		local freqHz = u16le(audioData, pos + 4)
		_M.noteIndex = _M.noteIndex + 1

		if freqHz > 0 and elapsed < startMs + durMs then
			newFreq = freqHz
			newEndMs = startMs + durMs
		end
	end

	if newFreq then
		tone(newFreq)
		_M.playingFreq = newFreq
		_M.activeNoteEndMs = newEndMs
	elseif _M.playingFreq ~= 0 and elapsed >= _M.activeNoteEndMs then
		noTone()
		_M.playingFreq = 0
	end
end

function _M.restartPlayback()
	_M.stopBuzzer()
	_M.elapsedMs = 0
	_M.currentFrame = -1
	_M.noteIndex = 1
	_M.lastOledSec = -1
	if not _M.rewindVideo() or not _M.readNextFrame() then
		_M.errorMsg = "Read failed"
		_M.drawErrorPanel()
		_M.updateOled()
		return false
	end
	_M.renderCurrentFrame()
	_M.updateOled()
	return true
end

function _M.onSetup()
	setPanelManaged(false)
	noTone()

	_M.white = color565(255, 255, 255)
	_M.black = 0
	_M.paused = false
	_M.muted = false
	_M.mirrored = false
	_M.inverted = false
	_M.playingFreq = 0
	_M.activeNoteEndMs = 0
	_M.errorMsg = nil
	_M.buf = ""
	_M.bufPos = 1

	_M.file = io.open(DATA_PATH, "r")
	if not _M.file then
		_M.errorMsg = "Missing badapple.bin"
		_M.drawErrorPanel()
		_M.updateOled()
		return
	end

	local hdr = _M.readBytes(16)
	if not hdr or #hdr < 16 or string.sub(hdr, 1, 4) ~= "PBA1" then
		_M.errorMsg = "Bad PBA1 header"
		_M.drawErrorPanel()
		_M.updateOled()
		return
	end

	_M.width, _M.height, _M.fps = string.byte(hdr, 5, 7)
	_M.frameCount = u32le(hdr, 9)
	_M.noteCount = u16le(hdr, 13)
	_M.offsetX = math.floor((PANEL_WIDTH - _M.width) / 2)
	_M.totalDurationMs = (_M.frameCount / _M.fps) * 1000
	_M.videoOffset = 16 + _M.noteCount * 6

	if _M.noteCount > 0 then
		local audioBytes = _M.noteCount * 6
		_M.audioData = _M.readBytes(audioBytes)
		if not _M.audioData or #_M.audioData < audioBytes then
			_M.errorMsg = "Truncated audio"
			_M.drawErrorPanel()
			_M.updateOled()
			return
		end
	else
		_M.audioData = ""
	end

	_M.elapsedMs = 0
	_M.currentFrame = -1
	_M.noteIndex = 1
	_M.lastOledSec = 0

	if not _M.readNextFrame() then
		_M.errorMsg = "Truncated video"
		_M.drawErrorPanel()
		_M.updateOled()
		return
	end

	_M.renderCurrentFrame()
	_M.updateOled()
end

function _M.onLoop(dt)
	if input.readButtonStatus(BUTTON_BACK) == BUTTON_JUST_PRESSED then
		_M.shouldStop = true
		return true
	end

	if _M.errorMsg then
		return
	end

	local oledDirty = false
	local frameDirty = false

	if input.readButtonStatus(BUTTON_CONFIRM) == BUTTON_JUST_PRESSED then
		_M.paused = not _M.paused
		if _M.paused then
			_M.stopBuzzer()
		end
		oledDirty = true
	end

	if input.readButtonStatus(BUTTON_UP) == BUTTON_JUST_PRESSED then
		_M.muted = not _M.muted
		if _M.muted then
			_M.stopBuzzer()
		end
		oledDirty = true
	end

	if input.readButtonStatus(BUTTON_DOWN) == BUTTON_JUST_PRESSED then
		_M.restartPlayback()
		return
	end

	if input.readButtonStatus(BUTTON_LEFT) == BUTTON_JUST_PRESSED then
		_M.mirrored = not _M.mirrored
		frameDirty = true
		oledDirty = true
	end

	if input.readButtonStatus(BUTTON_RIGHT) == BUTTON_JUST_PRESSED then
		_M.inverted = not _M.inverted
		frameDirty = true
		oledDirty = true
	end

	if not _M.paused then
		_M.elapsedMs = _M.elapsedMs + math.min(dt, 100)
		local targetFrame = math.floor(_M.elapsedMs * _M.fps / 1000)

		if targetFrame >= _M.frameCount then
			_M.restartPlayback()
			return
		end

		while _M.currentFrame < targetFrame do
			if not _M.readNextFrame() then
				_M.restartPlayback()
				return
			end
			frameDirty = true
		end
	end

	if frameDirty then
		_M.renderCurrentFrame()
	end

	_M.updateAudio()

	local sec = math.floor(_M.elapsedMs / 1000)
	if oledDirty or sec ~= _M.lastOledSec then
		_M.lastOledSec = sec
		_M.updateOled()
	end
end

function _M.onClose()
	noTone()
	if _M.file then
		pcall(function()
			_M.file:close()
		end)
		_M.file = nil
	end
	_M.buf = nil
	_M.audioData = nil
	_M.curRects = nil
	collectgarbage()
end

return _M
