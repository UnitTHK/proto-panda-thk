package.path = "lualib/?.lua;" .. package.path

-- Constants matching firmware LuaInterface::RegisterConstants()
BUTTON_LEFT = 1
BUTTON_RIGHT = 2
BUTTON_UP = 3
BUTTON_DOWN = 4
BUTTON_CONFIRM = 5
BUTTON_BACK = 6

BUTTON_RELEASED = 0
BUTTON_JUST_PRESSED = 1
BUTTON_PRESSED = 2
BUTTON_JUST_RELEASED = 3

EDIT_MODE_PIN = 39
OLED_SCREEN_WIDTH = 128
OLED_SCREEN_HEIGHT = 64
CANVAS_WIDTH = 64
CANVAS_HEIGHT = 32
BLACK = 1
WHITE = 0
SHADER_NONE = 0
SHADER_LAST = 5
MAX_BLE_CLIENTS = 2
PANDA_VERSION = "3.4.0"
USE_PIN_BATTERY_IN = 0

WIFI_FTP_OFF = 0
WIFI_FTP_WIFI = 1
WIFI_FTP_AP = 2
WIFI_FTP_STATE_OFF = 0
WIFI_FTP_STATE_CONNECTING = 1
WIFI_FTP_STATE_READY = 2
WIFI_FTP_STATE_ERROR = 3

local now = 1000
local dictStore = {}
local dictWrites = {}
local drawnTexts = {}
local buttonStates = {}
local wifiState = {
    mode = WIFI_FTP_OFF,
    state = WIFI_FTP_STATE_OFF,
    ip = "",
    ssid = "",
    user = "",
    port = 21,
    err = "",
    stopCalls = 0,
}

function millis() return now end
function digitalRead() return 1 end
function toneDuration() end
function log() end
function dictGet(key) return dictStore[key] or "" end
function dictSet(key, val)
    dictStore[key] = val
    table.insert(dictWrites, key)
end
function dictSave() end
function dictFormat() dictStore = {} end
function setFFTOverlay() end
function setAnimationShader() end
function ledsGentlySeBrightness() end
function gentlySetPanelBrightness() end
function oledCreateIcon() return 0 end
function oledClearScreen() drawnTexts = {} end
function oledDrawRect() end
function oledDrawFilledRect() end
function oledDrawLine() end
function oledDrawFastHLine() end
function oledDrawFastVLine() end
function oledDrawCircle() end
function oledDrawFilledCircle() end
function oledDrawIcon() end
function oledFaceToScreen() end
function oledSetCursor() end
function oledSetFontSize() end
function oledSetTextColor() end
function oledDrawText(text) table.insert(drawnTexts, text) end
function oledDisplay() end
function getFreeHeap() return 200000 end
function getTotalHeap() return 320000 end
function getFreePsram() return 7000000 end
function getTotalPsram() return 8000000 end
function getFps() return 60 end
function totalFFATBytes() return 9000000 end
function totalFFATUsedBytes() return 1000000 end
function getResetReason() return 1 end
function hasServo() return false end
function hasLidar() return false end
function getInternalButtonStatus() return 0 end
function hasIRStarted() return false end
function isElementIdConnected() return false end
function getConnectedClientsCount() return 0 end

function getWifiFtpMode() return wifiState.mode end
function getWifiFtpState() return wifiState.state end
function getWifiFtpIp() return wifiState.ip end
function getWifiFtpSsid() return wifiState.ssid end
function getWifiFtpUser() return wifiState.user end
function getWifiFtpPort() return wifiState.port end
function getWifiFtpError() return wifiState.err end
function stopWifiFtp()
    wifiState.stopCalls = wifiState.stopCalls + 1
    wifiState.mode = WIFI_FTP_OFF
    wifiState.state = WIFI_FTP_STATE_OFF
    wifiState.ip = ""
    wifiState.ssid = ""
    wifiState.user = ""
    wifiState.err = ""
end
function cycleWifiFtpMode()
    if wifiState.mode == WIFI_FTP_OFF then
        wifiState.mode = WIFI_FTP_WIFI
        wifiState.state = WIFI_FTP_STATE_CONNECTING
        wifiState.ip = ""
        wifiState.ssid = "TestNet"
        wifiState.user = "wah"
        wifiState.port = 2121
        wifiState.err = ""
    elseif wifiState.mode == WIFI_FTP_WIFI then
        wifiState.mode = WIFI_FTP_AP
        wifiState.state = WIFI_FTP_STATE_READY
        wifiState.ip = "192.168.4.1"
        wifiState.ssid = "protopanda"
        wifiState.user = "wah"
        wifiState.port = 2121
        wifiState.err = ""
    else
        stopWifiFtp()
    end
    return wifiState.mode
end

-- Module mocks required by menu.lua
package.loaded.scripts = { GetScripts = function() return {} end }
package.loaded.generic = { displayWarning = function() end }
package.loaded.boop = { config = {}, reset = function() end, manageBoop = function() end }
package.loaded.input = {
    mode = "BLE",
    readButtonStatus = function(btn)
        return buttonStates[btn] or BUTTON_RELEASED
    end,
}
package.loaded.drivers = { maxClients = 2, beginPairing = function() end, stopPairing = function() end }
package.loaded.configloader = {
    Get = function()
        return { showDate = false, showTime = false, fft = { enabled = false }, boop = { enabled = false } }
    end,
}
package.loaded.overlays = {
    enabled = true,
    setEnabled = function(v) package.loaded.overlays.enabled = v end,
    setMicrophoneEnabled = function() end,
}
fft = { ResetDefaults = function() end }

local menu = require("menu")
menu.setup()

-- 1. Starts OFF and writes no Wi-Fi FTP dict keys
assert(menu.getWifiFtpLabel() == "WiFi FTP [OFF]", "Expected initial label WiFi FTP [OFF]")
for _, key in ipairs(dictWrites) do
    assert(not key:lower():find("wifi") and not key:lower():find("ftp"),
        "Wi-Fi FTP mode must not be persisted in dict: " .. tostring(key))
end

local function findSettingsIndex(predicate)
    for i, el in ipairs(menu.settings.elements) do
        if predicate(el.nameFunction()) then
            return i
        end
    end
    return nil
end

local function hasDrawn(text)
    for _, t in ipairs(drawnTexts) do
        if t == text then return true end
    end
    return false
end

local function hasLine(lines, expected)
    for _, line in ipairs(lines) do
        if line == expected then return true end
    end
    return false
end

-- Enter Settings and select the Wi-Fi FTP entry
menu.enterSettingMenu()
local wifiIdx = findSettingsIndex(function(name) return name == "WiFi FTP [OFF]" end)
assert(wifiIdx, "WiFi FTP toggle missing from Settings menu")
menu.settings.selected = wifiIdx

-- 2. Cycle OFF -> WIFI (connecting) -> live update to READY without extra press -> AP -> OFF
buttonStates = { [BUTTON_CONFIRM] = BUTTON_JUST_PRESSED }
menu.handleMenu(16)
buttonStates = {}
assert(wifiState.mode == WIFI_FTP_WIFI, "Expected WIFI mode after first press")
assert(menu.getWifiFtpLabel() == "WiFi FTP [WIFI...]", "Expected WIFI connecting label")
menu.handleMenu(16)
assert(hasDrawn("WiFi FTP [WIFI...]"), "Expected WIFI connecting label rendered on OLED")

-- Async transition to READY must live-update without another button press
wifiState.state = WIFI_FTP_STATE_READY
wifiState.ip = "192.168.1.42"
menu.handleMenu(16)
assert(menu.settings.elements[wifiIdx].name == "FTP [192.168.1.42]",
    "Expected live-updated element title, got: " .. tostring(menu.settings.elements[wifiIdx].name))
assert(hasDrawn("FTP [192.168.1.42]"), "Expected FTP IP rendered live on OLED")

-- 4. System Info includes NETWORK section when active
local infoLines = menu.buildSystemInfoLines()
assert(hasLine(infoLines, "== NETWORK =="), "Missing == NETWORK == header")
assert(hasLine(infoLines, "WiFi FTP: WIFI"), "Missing WiFi FTP: WIFI line")
assert(hasLine(infoLines, "State: READY"), "Missing State: READY line")
assert(hasLine(infoLines, "SSID: TestNet"), "Missing SSID line")
assert(hasLine(infoLines, "FTP: 192.168.1.42:2121"), "Missing FTP IP:port line")
assert(hasLine(infoLines, "User: wah"), "Missing FTP user line")

-- Cycle WIFI -> AP
buttonStates = { [BUTTON_CONFIRM] = BUTTON_JUST_PRESSED }
menu.handleMenu(16)
buttonStates = {}
assert(wifiState.mode == WIFI_FTP_AP, "Expected AP mode after second press")
assert(menu.getWifiFtpLabel() == "AP [192.168.4.1]", "Expected AP ready label")
local apInfo = menu.buildSystemInfoLines()
assert(hasLine(apInfo, "WiFi FTP: HOTSPOT"), "Missing WiFi FTP: HOTSPOT line")
assert(hasLine(apInfo, "SSID: protopanda"), "Missing AP SSID line")

-- Cycle AP -> OFF
buttonStates = { [BUTTON_CONFIRM] = BUTTON_JUST_PRESSED }
menu.handleMenu(16)
buttonStates = {}
assert(wifiState.mode == WIFI_FTP_OFF, "Expected OFF mode after third press")
assert(menu.getWifiFtpLabel() == "WiFi FTP [OFF]", "Expected OFF label")
assert(hasLine(menu.buildSystemInfoLines(), "WiFi FTP: OFF"), "Missing WiFi FTP: OFF line")

-- 3. Every label variant including 15-char IPv4 stays <= 20 chars
local cases = {
    { mode = WIFI_FTP_OFF, state = WIFI_FTP_STATE_OFF, ip = "", expect = "WiFi FTP [OFF]" },
    { mode = WIFI_FTP_WIFI, state = WIFI_FTP_STATE_CONNECTING, ip = "", expect = "WiFi FTP [WIFI...]" },
    { mode = WIFI_FTP_WIFI, state = WIFI_FTP_STATE_READY, ip = "192.168.1.42", expect = "FTP [192.168.1.42]" },
    { mode = WIFI_FTP_WIFI, state = WIFI_FTP_STATE_READY, ip = "192.168.100.123", expect = "FTP:192.168.100.123" },
    { mode = WIFI_FTP_WIFI, state = WIFI_FTP_STATE_ERROR, ip = "", expect = "WiFi FTP [WIFI ERR]" },
    { mode = WIFI_FTP_AP, state = WIFI_FTP_STATE_CONNECTING, ip = "", expect = "WiFi FTP [AP...]" },
    { mode = WIFI_FTP_AP, state = WIFI_FTP_STATE_READY, ip = "192.168.4.1", expect = "AP [192.168.4.1]" },
    { mode = WIFI_FTP_AP, state = WIFI_FTP_STATE_READY, ip = "192.168.100.123", expect = "AP [192.168.100.123]" },
    { mode = WIFI_FTP_AP, state = WIFI_FTP_STATE_ERROR, ip = "", expect = "WiFi FTP [AP ERR]" },
}
for _, tc in ipairs(cases) do
    wifiState.mode = tc.mode
    wifiState.state = tc.state
    wifiState.ip = tc.ip
    local label = menu.getWifiFtpLabel()
    assert(label == tc.expect, "Label mismatch: got '" .. label .. "', expected '" .. tc.expect .. "'")
    assert(#label <= 20, "Label exceeds 20 chars (" .. #label .. "): " .. label)
end

-- Error line appears in System Info when state is ERROR
wifiState.mode = WIFI_FTP_WIFI
wifiState.state = WIFI_FTP_STATE_ERROR
wifiState.ip = ""
wifiState.err = "SSID not found"
assert(hasLine(menu.buildSystemInfoLines(), "Err: SSID not found"), "Missing Err line in System Info")

-- 5. Reset default stops Wi-Fi FTP
local stopBefore = wifiState.stopCalls
local resetIdx = findSettingsIndex(function(name) return name == "Reset default" end)
assert(resetIdx, "Reset default missing from Settings menu")
menu.settings.elements[resetIdx].action()
assert(wifiState.stopCalls == stopBefore + 1, "Reset default must call stopWifiFtp()")
assert(wifiState.mode == WIFI_FTP_OFF, "Wi-Fi FTP must be OFF after Reset default")

print("Wi-Fi FTP menu regression tests passed")
