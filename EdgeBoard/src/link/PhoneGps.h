#pragma once
#include "gps/UbloxGps.h"
#include "sensors/CscWheel.h"
#include <stdint.h>

// G1: 20 bytes, little endian. One fix per write; no split MTU packets.
// Only for the LCD. Never substitute a retained point for a live GpsFix.
struct PhonePosition {
  GpsFix point{};
  bool updating(uint32_t now) const {
    return point.valid && now-point.lastUpdateMs>=20000U;
  }
};
class PhoneGps {
  PhonePosition display{};
  GpsFix current{};
  static constexpr uint32_t motionWindow=5000U,positionWindow=15000U;
  uint32_t stamp=0,received=0;
  bool anchored=false;
  double pending=0;
  uint32_t motion=0;
  static uint32_t le(const uint8_t* p) {
    return p[0]|uint32_t(p[1])<<8|uint32_t(p[2])<<16|uint32_t(p[3])<<24;
  }
  static uint16_t word(const uint8_t* p){return p[0]|(p[1]<<8);}
public:
  // Session counters: format, timestamp, fields, jump.
  uint32_t frames=0,rejected[4]={},lastReason=0;
  bool reject(int reason){++rejected[reason-1];lastReason=reason;return false;}
  int32_t age(uint32_t now) const {return display.point.valid?int32_t(now-received):-1;}
  PhonePosition position() const{return display;}
  void reset(){*this=PhoneGps{};}
  void cut(){anchored=false;pending=0;motion=0;}
  bool feed(const uint8_t* d,size_t n,uint32_t now) {
    ++frames;
    if(n!=20 || d[0]!=0x47 || !d[1] || d[1]>50)return reject(1);
    uint32_t t=le(d+2);
    if(t<1700000000UL || t>=2147483647UL || t<=stamp)return reject(2);
    GpsFix f;
    f.lat=int32_t(le(d+6))/1e7; f.lon=int32_t(le(d+10))/1e7;
    uint16_t speed=word(d+14),heading=word(d+16);
    if(fabs(f.lat)>90 || fabs(f.lon)>180 || (heading>=36000 && heading!=65535) ||
       (speed>4000 && speed!=65535))return reject(3);
    f.valid=f.timeValid=true; f.hAcc=d[1]; f.unixTime=t; f.lastUpdateMs=now;
    f.altMSL=word(d+18)==0x8000?NAN:float(int16_t(word(d+18)));
    f.heading=heading==65535?NAN:heading/100.f;
    f.speed=speed==65535 || speed<100?0:speed/100.f;
    uint32_t dt=t-stamp;
    const bool precise=f.hAcc<=25;
    if(precise && anchored && now-received<motionWindow && dt<=5){
      double m=haversine(current.latLon(),f.latLon());
      if(m>40*dt || m>f.speed*dt*2+max(10.f,f.hAcc+current.hAcc)){
        cut();current=GpsFix{};stamp=t;return reject(4);
      }
      if(f.speed>0 && m>0.35){
        pending+=min(m,double(f.speed*dt*1.5f));
        motion+=dt*1000;
      }
    }
    display.point=f;
    current=f;stamp=t;received=now;anchored=precise;
    return true;
  }
  WheelSample sample(uint32_t now,GpsFix& out,bool wheel){
    const uint32_t elapsed=now-received;
    // A retained coordinate must never extend speed or bridge a gap in distance.
    if(elapsed>=motionWindow){cut();current.speed=0;}
    if(elapsed>=positionWindow)current=GpsFix{};
    out=current;
    WheelSample s{current.speed,pending,motion};
    pending=0;motion=0;
    if(wheel){anchored=false;return {};}
    return s;
  }
};
