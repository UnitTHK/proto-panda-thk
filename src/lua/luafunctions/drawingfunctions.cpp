#include "lua/luafunctions/drawingfunctions.hpp"
#ifdef ENABLE_LUA
#include "drawing/framerepository.hpp"
#include "drawing/animation.hpp"
#include "tools/oledscreen.hpp"
#include "tools/devices.hpp"
#include "tools/wififtp.hpp"
#include <FFat.h>


extern FrameRepository g_frameRepo;
extern Animation g_animation;

void DrawPixels(std::vector<Pixel> pixels)
{
  Devices::Display->startWrite();
  for (auto &it : pixels ){
    Devices::Display->setPixelWithFlip(it.x, it.y, it.r, it.g, it.b, FlipConfig::DefaultFlipConfig);
  }
  Devices::Display->endWrite();
}


void DrawPixel(int16_t x, int16_t y, uint16_t color)
{
  Devices::Display->drawPixel(x, y, color);
}

void DrawChar(int16_t x, int16_t y, uint8_t c, uint16_t color, uint16_t bg, uint8_t size)
{
  Devices::Display->drawChar(x, y, c, color, bg, size);
}


void DrawFillRect(int16_t x, int16_t y, int16_t w, int16_t h, uint16_t color)
{
  Devices::Display->fillRect(x, y, w, h, color);
}

void DrawRect(int16_t x, int16_t y, int16_t w, int16_t h, uint16_t color)
{
  Devices::Display->drawRect(x, y, w, h, color);
}

void DrawLine(int16_t x, int16_t y, int16_t x1, int16_t x2, uint16_t color)
{
  Devices::Display->drawLine(x, y, x1, x2, color);
}

void DrawCircle(int16_t x, int16_t y, int16_t r, uint16_t color)
{
  Devices::Display->drawCircle(x, y, r, color);
}

void DrawFillCircle(int16_t x, int16_t y, int16_t r, uint16_t color){
  Devices::Display->fillCircle(x, y, r, color);
}

void DrawFillTriangle(int16_t x0, int16_t y0, int16_t x1, int16_t y1, int16_t x2, int16_t y2, uint16_t color){
  Devices::Display->fillTriangle(x0, y0, x1, y1, x2, y2, color);
}

uint16_t color444(uint8_t r, uint8_t g, uint8_t b)
{
  return Devices::Display->color444(r, g, b);
}

uint16_t color565(uint8_t r, uint8_t g, uint8_t b)
{
  return Devices::Display->color565(r,g,b);
}

void setPanelBrightness(uint8_t bright)
{
  Devices::Display->setBrightness8(bright);
  Devices::Display->setBrightnessExt(bright);
  return;
}

uint8_t getPanelBrightness()
{
  return Devices::Display->getBrightnessExt();
}

int ClearScreen()
{
  Devices::Display->clearScreen();
  memset(OledScreen::DisplayFace, 0, sizeof(uint8_t) * CANVAS_WIDTH * CANVAS_HEIGHT);
  return 0;
}

int GetOffsetByName(std::string aliasName)
{
  return g_frameRepo.getOffsetByName(aliasName);
}

int GetFrameCountByName(std::string aliasName)
{
  return g_frameRepo.getFrameCountByName(aliasName);
}

int DrawFace(int i)
{
  g_animation.DrawFrame(i);
  g_frameRepo.freeFile();
  return 0;
}

void DrawCurrentFrame()
{
  g_animation.DrawCurrentFrame();
  g_frameRepo.freeFile();
}


void deleteBulkFile(){
  FFat.remove("/frames.bulk");
}

void composeBulkFile(){
  WifiFtp::Stop();
  g_frameRepo.composeBulkFile();
}


void DrawPanelFaceToScreen(int x, int y, int scale){
  OledScreen::DrawPanelFaceToScreen(x, y, scale);
  return;
}

void gentlySetPanelBrightness(uint8_t bright, uint8_t rate){
  Devices::SetGentlyBrightness(bright, rate);
  return;
}


#endif