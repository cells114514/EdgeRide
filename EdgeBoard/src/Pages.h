#pragma once
#include "Preview.h"
#include "link/WebPortal.h"
#include "power/CellCurve.h"

static LGFX_Sprite canvas(&lcd);
static Preview* preview;
#if EDGE_ENGINEERING
static bool demo;
#else
static constexpr bool demo=false;
#endif
static bool screenOK,recoverable,asleep;
static RideCheckpoint pending;
static Backlight light;
static uint32_t activity,cellMv;
static bool cellValid(){return cellMv>=3000 && cellMv<=4350;}
static String files[4],lastResult;
static int fileCount,historyOffset;
enum Page {SPEED,STATS,MAP,FIX,HISTORY,DEVICE,LINK,PAGES};
static int page;
static const uint16_t BG=0x08e4,CARD=0x1146,WHITE=0xf7df,MUTED=0x9619,
  MINT=0x4f77,GOLD=0xfe48,BLUE=0x451f,GRID=0x19c8;

static void label(int x,int y,String s,uint16_t col=WHITE,int align=0,
                  const lgfx::IFont* font=&fonts::efontCN_16,float scale=1) {
  canvas.setFont(font);canvas.setTextSize(scale);
  canvas.setTextColor(col);
  canvas.setTextDatum(align==1?middle_center:align==2?middle_right:middle_left);
  canvas.drawString(s,x,y);
}
#include "SevenSegment.h"
static String duration(uint32_t ms) {
  char b[18]; unsigned t=ms/1000;
  snprintf(b,sizeof b,"%02u:%02u:%02u",t/3600,t/60%60,t%60);
  return b;
}
static void card(int x,int y,int w,int h) {canvas.fillRoundRect(x,y,w,h,10,CARD);}
static void refreshHistory() {
  for(auto& f:files) f="";
  fileCount=0;
  if(!recorder.mounted())return;
  File dir=SD.open("/rides");
  if(!dir)return;
  for(File f=dir.openNextFile();f;f=dir.openNextFile()){
    if(f.isDirectory())continue;
    String n=f.name();
    if(!n.endsWith(".fit"))continue;
    int i=fileCount++-historyOffset;
    if(i>=0 && i<4) files[i]=n+"   "+String((f.size()+1023)/1024)+" KB";
  }
}
#include "ui/NoticePopup.h"
#include "nav/RoadView.h"
static void mapPage() {
  if(!demo && city::file && g_course.loaded()){city::draw();return;}
  if(!demo && !g_course.loaded() && streetmap::nearby())return;
  if(!g_course.loaded()){
    int n=ride.trackCount();
    if(n<2){
      label(160,103,g_phone.connected()?"等待手机定位":"连接手机查看周边地图",WHITE,1);
      label(160,141,"请在骑行页打开位置共享",MINT,1);return;
    }
    float south,north,west,east;
    ride.trackBounds(south,north,west,east);
    auto track=ride.track();
    float aspect=max(0.01f,float(cos((north+south)*PI/360)));
    float scale=min(274.f/max(1e-5f,(east-west)*aspect),142.f/max(1e-5f,north-south));
    auto X=[&](int i){return 160+int(((track[i].lon-west)-(east-west)*0.5f)*aspect*scale);};
    auto Y=[&](int i){return 123-int(((track[i].lat-south)-(north-south)*0.5f)*scale);};
    card(6,36,308,173);
    for(int x=20;x<310;x+=24)canvas.drawFastVLine(x,44,155,GRID);
    for(int y=52;y<204;y+=24)canvas.drawFastHLine(12,y,292,GRID);
    for(int i=1;i<n;i++){
      canvas.drawLine(X(i-1),Y(i-1),X(i),Y(i),MINT);
      canvas.drawLine(X(i-1)+1,Y(i-1),X(i)+1,Y(i),MINT);
    }
    canvas.fillCircle(X(0),Y(0),5,GOLD);
    canvas.fillCircle(X(n-1),Y(n-1),7,WHITE);
    canvas.fillCircle(X(n-1),Y(n-1),4,BLUE);
    label(13,224,"N",MUTED);
    label(160,224,String(ride.state().distance/1000.,2)+" km",WHITE,1);
    label(307,224,ride.state().fix.valid?"轨迹":"定位中断",GOLD,2);
    return;
  }
  auto p=g_course.points();
  int n=g_course.pointCount();
  float xmin=0,xmax=0,ymin=0,ymax=0;
  for(int i=0;i<n;i++){
    xmin=min(xmin,p[i].xy.x);xmax=max(xmax,p[i].xy.x);
    ymin=min(ymin,p[i].xy.y);ymax=max(ymax,p[i].xy.y);
  }
  float k=min(182.f/max(1.f,xmax-xmin),134.f/max(1.f,ymax-ymin));
  auto X=[&](float a){return int(108+(a-(xmin+xmax)/2)*k);};
  auto Y=[&](float a){return int(127-(a-(ymin+ymax)/2)*k);};
  card(6,36,205,174);
  for(int x=24;x<204;x+=24) canvas.drawFastVLine(x,45,156,GRID);
  for(int y=54;y<202;y+=24) canvas.drawFastHLine(12,y,193,GRID);
  label(19,51,"N",MUTED);
  canvas.fillTriangle(39,43,35,55,43,55,MUTED);
  const auto& f=demo?preview->fix:ride.state().fix;
  auto pos=g_course.toXY(f.latLon());
  int px=X(pos.x),py=Y(pos.y);
  auto path=[](int a,int b,int c,int d,uint16_t color) {
    for(int z=-2;z<=2;z++){
      canvas.drawLine(a+z,b,c+z,d,color);
      canvas.drawLine(a,b+z,c,d+z,color);
    }
    canvas.fillCircle(c,d,2,color);
  };
  for(int i=1;i<n;i++){
    int a=X(p[i-1].xy.x),b=Y(p[i-1].xy.y),c=X(p[i].xy.x),d=Y(p[i].xy.y);
    if(p[i-1].dist<=g_course.alongDistance() && p[i].dist>g_course.alongDistance()){
      path(a,b,px,py,MINT);path(px,py,c,d,BLUE);
    }else path(a,b,c,d,p[i].dist<=g_course.alongDistance()?MINT:BLUE);
  }
  canvas.fillCircle(X(p[0].xy.x),Y(p[0].xy.y),5,MINT);
  canvas.fillCircle(X(p[n-1].xy.x),Y(p[n-1].xy.y),6,GOLD);
  canvas.fillCircle(px,py,11,BG);canvas.fillCircle(px,py,9,WHITE);
  float angle=f.heading*PI/180;
  auto ax=[&](float a){return px+int(8*sin(angle+a));};
  auto ay=[&](float a){return py-int(8*cos(angle+a));};
  canvas.fillTriangle(ax(0),ay(0),ax(2.4),ay(2.4),ax(-2.4),ay(-2.4),BG);
  auto turn=g_course.nextTurn();
  bool end=!turn || turn->type==TurnType::Finish;
  card(217,36,97,84);
  label(end?265:277,55,end?"到终点":turn->angle<0?"左转":"右转",GOLD,1);
  if(!end){
    int side=turn->angle<0?-1:1;
    canvas.fillRect(239-4*side,51,3,13,GOLD);
    canvas.fillRect(235,50,11,3,GOLD);
    canvas.fillTriangle(240+10*side,51,240+3*side,45,240+3*side,57,GOLD);
  }
  segment::value(265,89,String(int(end?g_course.distanceRemaining():g_course.distanceToNextTurn())),"m",26,90);
  label(265,143,"剩余 km",MUTED,1);
  segment::draw(265,177,String(g_course.distanceRemaining()/1000,2),30,89);
  canvas.fillRoundRect(12,222,294,6,3,GRID);
  canvas.fillRoundRect(12,222,max(6,int(2.94*g_course.progressPct())),6,3,MINT);
}
static void dashboard() {
  turnPriority=popupShown=false;
  if(!screenOK || testing || asleep)return;
  canvas.fillScreen(BG);
  const auto& s=demo?preview->stats.state():ride.state();
  const auto& info=g_sensors.info(SLOT_CSC);
  const char* titles[]={"骑行","统计","路线","定位","历史","设备","无线传输"};
  bool paused=s.status==RideStatus::Paused;
  String title=page==STATS && s.status==RideStatus::Stopped?"骑行总结":titles[page];
  const bool phoneReady=g_phone.connected();
  const auto retained=phoneReady?g_phone.position():PhonePosition{};
  if(page==FIX && !demo && retained.updating(millis()))title="定位更新中";
  label(11,16,title,MINT);
  String state=demo?"模拟":paused?"已暂停":s.recording?(recorder.active()?"记录 FIT":"仅内存"):recoverable?"待恢复":wheelSource?"CSC":phoneFix.valid?"iPhone GPS":info.connected?"已连接":"待连接";
  const uint32_t pin=g_phone.code();
  const bool showPhone=!demo && !s.recording && !recoverable && !wheelSource && !phoneFix.valid && pin;
  if(showPhone && !phoneReady){
    label(120,16,"PIN",WHITE,2);
    segment::draw(125,16,String(pin),18,72,WHITE,0);
  }else{
    if(showPhone)state=retained.point.valid?"iPhone GPS":"无有效位置";
    label(144,16,state,demo||recoverable?GOLD:WHITE,1);
  }
  char wall[6]="--:--";
  const time_t utc=time(nullptr);
  if(utc>=1700000000){
    const unsigned minutes=(int64_t(utc)/60+clockOffset)%1440;
    snprintf(wall,sizeof wall,"%02u:%02u",minutes/60,minutes%60);
  }
  segment::draw(231,16,wall,20,60);
  String bat=cellValid()?String(curvePct(cellMv))+"%":"--";
  label(307,16,bat,cellValid() && cellMv<3500?GOLD:MUTED,2);
  if(page==SPEED){
    String speed=String(s.speed*3.6,1);
    segment::draw(137,90,speed,101,251);
    label(309,130,"km/h",MINT,2);
    card(7,152,148,82);card(161,152,152,82);
    label(81,172,"里程 km",MUTED,1);
    label(237,172,"骑行时间",MUTED,1);
    segment::draw(81,206,String(s.distance/1000.,3),32,134);
    segment::draw(237,206,duration(s.movingMs),31,140,MINT);
  }else if(page==STATS){
    String names[]={"平均 km/h","最高 km/h","总用时","移动时间"};
    String v[]={String(s.avgSpeed*3.6,1),String(s.maxSpeed*3.6,1),duration(s.elapsedMs),duration(s.movingMs)};
    for(int i=0;i<4;i++){
      int x=7+i%2*154,y=36+i/2*80;
      card(x,y,148,74);label(x+74,y+17,names[i],MUTED,1);
      segment::draw(x+74,y+49,v[i],i<2?36:31,138,i==1?GOLD:WHITE);
    }
    label(160,216,demo?"模拟数据不保存":lastResult.length()?lastResult:"里程 "+String(s.distance/1000.,3)+" km",MINT,1);
  }else if(page==MAP)mapPage();
  else if(page==FIX){
    const auto& f=demo?preview->fix:retained.point.valid?retained.point:ride.state().fix;
    if(f.valid){
      card(7,36,306,65);
      label(23,68,demo?"3D 定位":"定位",MINT);label(142,68,(!demo && retained.point.valid)?String("iPhone"):String(f.numSV)+" SAT",WHITE,1);
      label(207,68,"±",MUTED,1);segment::value(299,68,String(f.hAcc,1),"m",22,81,WHITE,2);
      const char* keys[]={"纬度","经度","海拔","航向"};
      String vals[]={String(f.lat,6),String(f.lon,6),isnan(f.altMSL)?String("--"):String(f.altMSL,1),isnan(f.heading)?String("--"):String(f.heading,0)};
      for(int i=0;i<4;i++){label(16,123+i*32,keys[i],MUTED);segment::value(300,123+i*32,vals[i],i==2?"m":i==3?"deg":"",23,218,WHITE,2);}
    }else if(phoneReady){
      label(160,86,"iPhone 已连接",MINT,1);
      label(160,132,"无有效位置",WHITE,1,&fonts::efontCN_16,1.5);
    }else{
      label(160,78,"iPhone 蓝牙配对码",WHITE,1);
      segment::draw(160,124,String(g_phone.code()),48,275,GOLD);
      label(160,182,"打开手机 App 连接",MINT,1);
    }
  }else if(page==HISTORY){
    label(12,48,recorder.mounted()?String(fileCount)+" FIT":"未插卡",MUTED);
    if(!fileCount)label(160,122,"暂无骑行记录",WHITE,1);
    for(int i=0;i<4;i++)label(12,80+32*i,files[i]);
    label(12,222,recoverable?"长按恢复未完成骑行":"长按查看下一组",MINT);
  }else if(page==DEVICE){
    label(12,51,info.paired?String(info.addr):"CSC  扫描中",MINT);
    label(12,84,"轮周长");segment::value(175,84,String(g_settings.wheelMm),"mm",21,148,MINT);
    label(12,117,"亮度");segment::value(175,117,String(light.pct),"%",21,148,MINT);
    label(12,150,"提示音    关");
    if(cellValid()){
      label(12,183,"电池");
      segment::value(175,183,String(cellMv),"mV",21,125,MINT);
      label(307,183,"充电未知",MUTED,2);
    }else label(12,183,"电池电压无效",MUTED);
    label(12,218,"长按调节亮度",MUTED);
    label(308,218,EDGE_ENGINEERING?"工程版":"v1.0 (18)",MINT,2);
  }else{
    if(g_portal.running()){
      label(160,61,"EdgeESP",MINT,1,&fonts::FreeSansBold12pt7b);
      label(160,106,g_portal.password,WHITE,1,&fonts::FreeSansBold12pt7b);
      label(160,150,g_portal.ip(),GOLD,1,&fonts::FreeSansBold12pt7b);
      label(160,210,"校时  /  FIT + GPX",MUTED,1);
    }else{
      label(160,89,"Wi-Fi 已关闭",WHITE,1);
      label(160,135,"空闲时长按开启",MINT,1);
      label(160,178,time(nullptr)>1700000000?"已校时":"时钟未同步",MUTED,1);
    }
  }
  if(phoneReady)popup(wall);
  canvas.pushSprite(0,0);
}
