#include "tools/wififtp.hpp"
#include "config.hpp"
#include "tools/psrammap.hpp"
#include "tools/logger.hpp"
#include "editmode/ftp/FtpServer.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <WiFi.h>

#if PANDA_SD_MODE == 1
#include <SD.h>
#elif PANDA_SD_MODE == 2
#include <SD_MMC.h>
#else
#error "NO SD_MODE Mode defined (set PANDA_SD_MODE to 1 for SD or 2 for SD_MMC)"
#endif

namespace {

constexpr uint32_t WIFI_CONNECT_TIMEOUT_MS = 20000;
constexpr uint32_t FTP_PUMP_TIME_BUDGET_MS = 8;
constexpr int FTP_PUMP_MAX_STEPS = 16;
constexpr int DEFAULT_FTP_PORT = 21;

FtpServer* s_ftpSrv = nullptr;
int s_mode = WIFI_FTP_MODE_OFF;
int s_state = WIFI_FTP_STATE_OFF;
bool s_wifiActive = false;
bool s_configValid = false;
uint32_t s_connectStartMs = 0;

std::string s_ip;
std::string s_ssid;
std::string s_pass;
std::string s_ftpUser;
std::string s_ftpPass;
int s_ftpPort = DEFAULT_FTP_PORT;
std::string s_error;

void ftpOperationCallback(FtpOperation ftpOperation, unsigned int freeSpace, unsigned int totalSpace) {
    switch (ftpOperation) {
    case FTP_CONNECT:
        Serial.println(F("[WifiFtp] FTP client connected"));
        break;
    case FTP_DISCONNECT:
        Serial.println(F("[WifiFtp] FTP client disconnected"));
        break;
    case FTP_FREE_SPACE_CHANGE:
        Serial.printf("[WifiFtp] FTP free space change: %u / %u\n", freeSpace, totalSpace);
        break;
    default:
        break;
    }
}

void ftpTransferCallback(FtpTransferOperation ftpOperation, const char* name, unsigned int transferredSize) {
    switch (ftpOperation) {
    case FTP_UPLOAD_START:
        Serial.println(F("[WifiFtp] FTP upload start"));
        break;
    case FTP_UPLOAD:
        Serial.printf("[WifiFtp] FTP upload %s (%u bytes)\n", name ? name : "", transferredSize);
        break;
    case FTP_DOWNLOAD_START:
        Serial.println(F("[WifiFtp] FTP download start"));
        break;
    case FTP_DOWNLOAD:
        Serial.printf("[WifiFtp] FTP download %s (%u bytes)\n", name ? name : "", transferredSize);
        break;
    case FTP_TRANSFER_STOP:
        Serial.println(F("[WifiFtp] FTP transfer finished"));
        break;
    case FTP_TRANSFER_ERROR:
        Serial.println(F("[WifiFtp] FTP transfer error"));
        break;
    default:
        break;
    }
}

void stopFtpServer() {
    if (s_ftpSrv != nullptr) {
        s_ftpSrv->end();
        delete s_ftpSrv;
        s_ftpSrv = nullptr;
    }
}

void stopWifi() {
    if (s_wifiActive) {
        WiFi.softAPdisconnect(true);
        WiFi.disconnect(true, false);
        WiFi.mode(WIFI_OFF);
        s_wifiActive = false;
    }
}

void startFtpServer(const IPAddress& ip) {
    stopFtpServer();
    s_ftpSrv = new FtpServer(static_cast<uint16_t>(s_ftpPort));
    s_ftpSrv->setCallback(ftpOperationCallback);
    s_ftpSrv->setTransferCallback(ftpTransferCallback);
    s_ftpSrv->begin(s_ftpUser.c_str(), s_ftpPass.c_str());
    s_ftpSrv->setLocalIp(ip);
}

void failWithError(const std::string& message) {
    s_state = WIFI_FTP_STATE_ERROR;
    s_error = message;
    s_ip.clear();
    Logger::Error("[WifiFtp] %s", message.c_str());
}

bool loadWifiConfig(int targetMode) {
    File file = PANDA_SD.open("/wifi.json", "r");
    if (!file) {
        failWithError("Missing /wifi.json");
        return false;
    }

    SpiRamAllocator allocator;
    JsonDocument json_doc(&allocator);
    auto err = deserializeJson(json_doc, file);
    file.close();
    if (err) {
        failWithError("Bad /wifi.json");
        return false;
    }

    if (!json_doc.containsKey("ftp")) {
        failWithError("Missing ftp config");
        return false;
    }
    JsonObject ftpConf = json_doc["ftp"].as<JsonObject>();
    if (!ftpConf.containsKey("user") || !ftpConf["user"].is<const char*>()) {
        failWithError("Missing ftp.user");
        return false;
    }
    const char* user = ftpConf["user"];
    if (user == nullptr || user[0] == '\0') {
        failWithError("Empty ftp.user");
        return false;
    }
    const char* ftpPass = "";
    if (ftpConf.containsKey("password")) {
        if (!ftpConf["password"].is<const char*>()) {
            failWithError("Bad ftp.password");
            return false;
        }
        ftpPass = ftpConf["password"];
    }
    int port = DEFAULT_FTP_PORT;
    if (ftpConf.containsKey("port")) {
        if (!ftpConf["port"].is<int>()) {
            failWithError("Bad ftp.port");
            return false;
        }
        port = ftpConf["port"].as<int>();
    }
    if (port < 1 || port > 65535) {
        failWithError("Invalid ftp.port");
        return false;
    }

    const char* sectionKey = (targetMode == WIFI_FTP_MODE_WIFI) ? "wifi_ssid" : "access_point";
    if (!json_doc.containsKey(sectionKey)) {
        failWithError(targetMode == WIFI_FTP_MODE_WIFI ? "Missing wifi_ssid" : "Missing access_point");
        return false;
    }
    JsonObject netConf = json_doc[sectionKey].as<JsonObject>();
    if (!netConf.containsKey("name") || !netConf["name"].is<const char*>()) {
        failWithError(targetMode == WIFI_FTP_MODE_WIFI ? "Missing wifi name" : "Missing AP name");
        return false;
    }
    const char* ssid = netConf["name"];
    if (ssid == nullptr || ssid[0] == '\0') {
        failWithError(targetMode == WIFI_FTP_MODE_WIFI ? "Empty wifi name" : "Empty AP name");
        return false;
    }
    const char* pass = "";
    if (netConf.containsKey("password")) {
        if (!netConf["password"].is<const char*>()) {
            failWithError(targetMode == WIFI_FTP_MODE_WIFI ? "Bad wifi pass" : "Bad AP pass");
            return false;
        }
        pass = netConf["password"];
    }

    if (targetMode == WIFI_FTP_MODE_AP) {
        size_t passLen = strlen(pass);
        if (passLen > 0 && passLen < 8) {
            failWithError("AP pass < 8 chars");
            return false;
        }
    }

    s_ssid = ssid;
    s_pass = pass;
    s_ftpUser = user;
    s_ftpPass = ftpPass;
    s_ftpPort = port;
    return true;
}

} // namespace

bool WifiFtp::SetMode(int mode) {
    if (mode != WIFI_FTP_MODE_OFF && mode != WIFI_FTP_MODE_WIFI && mode != WIFI_FTP_MODE_AP) {
        return false;
    }

    bool wasActive = (s_mode != WIFI_FTP_MODE_OFF || s_wifiActive || s_ftpSrv != nullptr);
    stopFtpServer();
    stopWifi();

    s_ip.clear();
    s_ssid.clear();
    s_pass.clear();
    s_ftpUser.clear();
    s_ftpPass.clear();
    s_ftpPort = DEFAULT_FTP_PORT;
    s_error.clear();
    s_configValid = false;
    s_connectStartMs = 0;

    if (mode == WIFI_FTP_MODE_OFF) {
        s_mode = WIFI_FTP_MODE_OFF;
        s_state = WIFI_FTP_STATE_OFF;
        if (wasActive) {
            Logger::Info("[WifiFtp] Disabled");
        }
        return true;
    }

    s_mode = mode;

    if (!loadWifiConfig(mode)) {
        return false;
    }

    if (mode == WIFI_FTP_MODE_WIFI) {
        WiFi.persistent(false);
        WiFi.mode(WIFI_STA);
        WiFi.setSleep(true);
        WiFi.setAutoReconnect(true);
        WiFi.begin(s_ssid.c_str(), s_pass.c_str());
        s_wifiActive = true;
        s_configValid = true;
        s_connectStartMs = millis();
        s_state = WIFI_FTP_STATE_CONNECTING;
        Logger::Info("[WifiFtp] Connecting to %s", s_ssid.c_str());
        return true;
    }

    WiFi.persistent(false);
    WiFi.mode(WIFI_AP);
    s_wifiActive = true;
    bool ok = s_pass.empty()
        ? WiFi.softAP(s_ssid.c_str())
        : WiFi.softAP(s_ssid.c_str(), s_pass.c_str());
    if (!ok) {
        stopWifi();
        failWithError("AP start failed");
        return false;
    }

    IPAddress ip = WiFi.softAPIP();
    s_ip = ip.toString().c_str();
    s_configValid = true;
    startFtpServer(ip);
    s_state = WIFI_FTP_STATE_READY;
    Logger::Info("[WifiFtp] AP %s ready at ftp://%s:%d", s_ssid.c_str(), s_ip.c_str(), s_ftpPort);
    return true;
}

int WifiFtp::CycleMode() {
    int nextMode = WIFI_FTP_MODE_OFF;
    if (s_mode == WIFI_FTP_MODE_OFF) {
        nextMode = WIFI_FTP_MODE_WIFI;
    } else if (s_mode == WIFI_FTP_MODE_WIFI) {
        nextMode = WIFI_FTP_MODE_AP;
    } else {
        nextMode = WIFI_FTP_MODE_OFF;
    }
    SetMode(nextMode);
    return s_mode;
}

void WifiFtp::Stop() {
    SetMode(WIFI_FTP_MODE_OFF);
}

void WifiFtp::Update() {
    if (s_mode == WIFI_FTP_MODE_OFF) {
        return;
    }

    if (s_mode == WIFI_FTP_MODE_WIFI) {
        wl_status_t st = WiFi.status();
        if (s_state == WIFI_FTP_STATE_CONNECTING || (s_state == WIFI_FTP_STATE_ERROR && s_configValid)) {
            if (st == WL_CONNECTED && static_cast<uint32_t>(WiFi.localIP()) != 0) {
                IPAddress ip = WiFi.localIP();
                s_ip = ip.toString().c_str();
                s_error.clear();
                startFtpServer(ip);
                s_state = WIFI_FTP_STATE_READY;
                Logger::Info("[WifiFtp] Connected %s ready at ftp://%s:%d", s_ssid.c_str(), s_ip.c_str(), s_ftpPort);
            } else if (s_state == WIFI_FTP_STATE_CONNECTING &&
                       (st == WL_NO_SSID_AVAIL || st == WL_CONNECT_FAILED ||
                        (millis() - s_connectStartMs) > WIFI_CONNECT_TIMEOUT_MS)) {
                failWithError(st == WL_NO_SSID_AVAIL ? "SSID not found" : "Connect timeout");
            }
        } else if (s_state == WIFI_FTP_STATE_READY && st != WL_CONNECTED) {
            stopFtpServer();
            s_ip.clear();
            s_connectStartMs = millis();
            s_state = WIFI_FTP_STATE_CONNECTING;
            Logger::Info("[WifiFtp] Connection lost, reconnecting...");
        }
    }

    if (s_state == WIFI_FTP_STATE_READY && s_ftpSrv != nullptr) {
        uint32_t startMs = millis();
        for (int step = 0; step < FTP_PUMP_MAX_STEPS; ++step) {
            uint8_t ftpStatus = s_ftpSrv->handleFTP();
            uint8_t transferStage = (ftpStatus >> 3) & 0x07;
            if (transferStage == 0 || (millis() - startMs) >= FTP_PUMP_TIME_BUDGET_MS) {
                break;
            }
        }
    }
}

int WifiFtp::GetMode() {
    return s_mode;
}

int WifiFtp::GetState() {
    return s_state;
}

std::string WifiFtp::GetIP() {
    return s_ip;
}

std::string WifiFtp::GetSSID() {
    return s_ssid;
}

std::string WifiFtp::GetFtpUser() {
    return s_ftpUser;
}

int WifiFtp::GetFtpPort() {
    return s_ftpPort;
}

std::string WifiFtp::GetError() {
    return s_error;
}
