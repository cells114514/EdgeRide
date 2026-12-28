#pragma once
#include <Arduino.h>
#include "ride/RideComputer.h"

// Local AP with a new key per session, FIT download and browser UTC sync.
class WebPortal {
 public:
  bool historyChanged=false;
  char password[13] = {};
  void begin(RideComputer* rc);
  void toggle();
  void stop();
  void handle();                    // call from the main loop while on

  bool running() const { return _running; }
  const char* ip() const { return _ip; }



 private:
  bool _running = false;
  bool _apMode = false;
  char _ip[16] = {0};
  RideComputer* _rc = nullptr;
  uint32_t _startedMs = 0;

  void startServer();
  void routes();
};

extern WebPortal g_portal;
