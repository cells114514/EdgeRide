#pragma once
#include <stdint.h>
#include <stddef.h>

struct PhoneClock {
  uint32_t utc, received;
  uint16_t ms;
  int16_t offset;
  bool decode(const uint8_t* d,size_t n,uint32_t now){
    if(n!=10 || d[0]!='T' || d[1]!='1')return false;
    auto readLE16=[](const uint8_t* p){return uint16_t(p[0]|(p[1]<<8));};
    utc=readLE16(d+2)|(uint32_t(readLE16(d+4))<<16);
    ms=readLE16(d+6);
    offset=int16_t(readLE16(d+8));
    received=now;
    return utc>=1700000000 && utc<2147483647 && ms<1000 && offset>=-720 && offset<=840;
  }
};
