#pragma once
#include <stdint.h>
struct Backlight {
  uint8_t pct=25;
  bool automatic=true;
  bool valid() const {return pct>=5 && pct<=100;}
  uint16_t packed() const {return (pct<<6)|(automatic?32:0);}
  uint32_t duty(uint32_t idle=0) const {
    uint32_t normal=(pct*1023U+50)/100;
    if(!automatic || idle<90000)return normal;
    if(idle>=300000)return 0;
    return normal<64?normal:64;
  }
};
