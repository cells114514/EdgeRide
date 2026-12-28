#pragma once
#include "Backlight.h"
#include "PhoneClock.h"
#include "link/PhoneGps.h"
enum class PhoneCommand : uint8_t {None,Start,Stop,Speed,Fix,Track,Recall,Play,Overview,Follow,North,Heading,AutoZoom,CloseUp,Wide,Stats,History,Pause,Resume,DevicePage,LinkPage};
class PhoneLink {
public:
  bool mapReady=false;
  int mapSlot=-1;
  char details[120]={};
  volatile uint32_t lastBytes=0,lastDuration=0;
  uint16_t routeStamp=0;
  void begin();
  void diagnostics(char* out,size_t size);
  bool takeRoute(uint8_t*& data);
  bool takeLight(Backlight& value);
  bool takeClock(PhoneClock& value);
  PhonePosition position() const;
  bool connected() const;
  uint32_t code() const;
  void cut();
  WheelSample sample(GpsFix& f,bool wheel);
  PhoneCommand takeCommand();
  void status(bool recording,bool sd,bool fix,bool wheel,bool demo,Backlight light);
};
extern PhoneLink g_phone;
