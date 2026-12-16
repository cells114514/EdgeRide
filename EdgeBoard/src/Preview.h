#pragma once
#include "nav/Course.h"
#include "ride/RideComputer.h"
#include "sensors/CscWheel.h"

// Synthetic fixes and notifications are private to this object. No Recorder.
struct Preview {
  RideComputer stats;
  CscWheel wheel;
  GpsFix fix;
  uint32_t last=0,turns=0,epoch=0;
  double startAt=0;

  bool begin(uint32_t now) {
    // East/north in metres. Course::buildFromTrack consumes newest first.
    const int xy[][2]={{0,0},{70,0},{110,40},{110,125},{205,125},{245,165},
      {245,255},{195,305},{195,360},{250,415},{390,415},{440,365},
      {440,275},{510,205},{580,205},{635,260},{635,395},{705,465},{780,465}};
    constexpr int count=sizeof(xy)/sizeof(xy[0]);
    TrackPoint tp[count];
    for(int i=0;i<count;i++) tp[count-1-i]={float(31.224+xy[i][1]/110870.),
                                           float(121.46+xy[i][0]/95280.)};
    if(!g_course.buildFromTrack(tp,count,"PREVIEW")) return false;
    stats.begin();
    stats.start();
    wheel=CscWheel{};
    last=epoch=now; turns=0; startAt=290;
    uint8_t baseline[7]={1};
    wheel.notify(baseline,7,now,2100);
    locate();
    return true;
  }
  void locate() {
    float d=fmod(startAt+stats.state().distance,g_course.totalDistance());
    auto p=g_course.points();
    int i=1;
    while(i+1<g_course.pointCount() && p[i].dist<d) i++;
    float f=(d-p[i-1].dist)/(p[i].dist-p[i-1].dist);
    auto a=p[i-1].latLon(), b=p[i].latLon();
    fix.valid=true; fix.numSV=12; fix.fixType=3; fix.hAcc=2.8;
    fix.lat=a.lat+f*(b.lat-a.lat); fix.lon=a.lon+f*(b.lon-a.lon);
    fix.altMSL=22+8*sin(d/120);
    fix.heading=fmod(360+atan2(p[i].xy.x-p[i-1].xy.x,p[i].xy.y-p[i-1].xy.y)*180/PI,360);
    g_course.update(fix.latLon(),1000,fix.heading);
  }
  void tick(uint32_t now) {
    if(now-last<1000) return;
    uint32_t dt=now-last;
    turns+=2+((now-epoch)/6000)%3;
    uint16_t ticks=uint64_t(now-epoch)*1024/1000;
    uint8_t data[]={1,uint8_t(turns),uint8_t(turns>>8),uint8_t(turns>>16),
      uint8_t(turns>>24),uint8_t(ticks),uint8_t(ticks>>8)};
    wheel.notify(data,7,now,2100);
    auto s=wheel.take(now);
    locate();
    stats.update(fix,NAN,NAN,dt,s.speed,s.metres,s.movingMs);
    last=now;
  }
};
