#pragma once
#include <stdint.h>
#include <stddef.h>

// CSC Measurement (1816/2A5B). Only a new wheel event advances the clock.
struct WheelSample {
  float speed;
  double metres;
  uint32_t movingMs;
};
class CscWheel {
  uint32_t rev = 0, lastMs = 0;
  uint16_t ticks = 0;
  bool seen = false;
  float speed = 0;
  double pending = 0;
  uint32_t movingTicks = 0;
public:
  bool hasBaseline() const {return seen;}
  void disconnect() { seen = false; speed = 0; }
  void notify(const uint8_t* d, size_t n, uint32_t now, uint16_t mm) {
    if (!n || !(d[0]&1) || (d[0]&~3) || n != ((d[0]&2) ? 11u : 7u)) return;
    uint32_t r = d[1] | (d[2]<<8) | (uint32_t(d[3])<<16) | (uint32_t(d[4])<<24);
    uint16_t t = d[5] | (d[6]<<8);
    if (seen && r == rev) return;
    uint16_t dt = t - ticks;
    uint32_t dr = r - rev;
    // A slightly older buffered sample must not rewind the baseline and
    // cause its successor to be counted twice. A full reset resyncs below.
    if (seen && rev-r <= 8 && uint16_t(ticks-t) <= 3072 && now-lastMs < 3000) return;
    speed = 0;
    if (seen && dt && now-lastMs < 60000 && dt <= (now-lastMs+1500)*1024/1000) {
      double m = double(dr)*mm/1000;
      double v = m*1024/dt;
      if (v <= 40 && dr <= 128) {
        pending += m;
        if (now-lastMs < 3000 && dt < 3072) {
          speed = v;
          movingTicks += dt;
        }
      }
    }
    rev = r; ticks = t; lastMs = now; seen = true;
  }
  WheelSample take(uint32_t now) {
    if (now-lastMs >= 3000) speed = 0;
    WheelSample s{speed,pending,(movingTicks*1000+512)/1024};
    movingTicks = 0;
    pending = 0;
    return s;
  }
};
