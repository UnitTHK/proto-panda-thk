#pragma once

#include <string>

enum WifiFtpMode {
    WIFI_FTP_MODE_OFF = 0,
    WIFI_FTP_MODE_WIFI = 1,
    WIFI_FTP_MODE_AP = 2
};

enum WifiFtpState {
    WIFI_FTP_STATE_OFF = 0,
    WIFI_FTP_STATE_CONNECTING = 1,
    WIFI_FTP_STATE_READY = 2,
    WIFI_FTP_STATE_ERROR = 3
};

class WifiFtp {
  public:
    static bool SetMode(int mode);
    static int CycleMode();
    static void Stop();
    static void Update();

    static int GetMode();
    static int GetState();
    static std::string GetIP();
    static std::string GetSSID();
    static std::string GetFtpUser();
    static int GetFtpPort();
    static std::string GetError();
};
