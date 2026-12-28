#pragma once
#include "link/NavTransfer.h"
#include "GuangzhouSample.h"
#include "GzStorage.h"
namespace city {
using navrx::u16;
using navrx::u32;
static uint8_t* file=nullptr;
struct Projection {int slot;double lon,lat,sx,sy;const char* name;};
static Projection projection{};
static int slot(){return projection.slot;}
static size_t written=0;
static File out;
static uint32_t updated=0;
static bool sampleOnly=false,joined=false;
static bool playing=false,overview=false,northUp=false;
static int zoom=0;
static float simulated=0;
static LatLon cursor;
static float heading=0;
static int east(const uint8_t* p){return int(u16(p))*2-65536;}
static int north(const uint8_t* p){return int(u16(p+2))*3-98304;}
static void stop(){
  if(out)out.close();
  written=0;free(file);file=nullptr;
  g_course.clear();joined=playing=overview=sampleOnly=false;simulated=0;cursor=LatLon{};updated=0;heading=0;
}
static bool install(uint8_t* p,bool cache){
  if(!p){stop();return false;}
  int code=p[2]=='2'?navrx::roadsEnd(p)[0]>>1:0;
  Projection next{0,113.55,23.35,102300,110750,"Guangzhou"};
#if MULTI_SD
  int idx=atlas::bySlot(code);
  if(idx>=0){
    const auto& r=atlas::regions[idx];
    next={code,r.lon,r.lat,r.sx,r.sy,r.id};
  }else
#endif
  if(code!=0){free(p);return false;}
  int n=u16(p+12);
  auto tp=(TrackPoint*)ps_malloc(sizeof(TrackPoint)*n);
  if(!tp){free(p);return false;}
  for(int i=0;i<n;i++){
    auto q=p+14+4*i;
    tp[n-1-i]={float(next.lat+north(q)/next.sy),float(next.lon+east(q)/next.sx)};
  }
  stop();
  bool ok=g_course.buildFromTrack(tp,n,next.name);
  free(tp);
  if(!ok){free(p);return false;}
  projection=next;file=p;
  if(cache && recorder.mounted())out=SD.open("/gz-stage.tmp",FILE_WRITE);
  return true;
}
static bool sample(){
  if(!navrx::valid(demoRoads,sizeof demoRoads))return false;
  auto p=(uint8_t*)ps_malloc(sizeof demoRoads);
  if(!p)return false;
  memcpy(p,demoRoads,sizeof demoRoads);
  if(!install(p,false))return false;
  sampleOnly=true;return true;
}
static bool recall(){
  if(!recorder.mounted())return false;
  auto f=SD.open(SD.exists("/gz-route.emap")?"/gz-route.emap":"/gz-prev.emap");
  if(!f || f.size()>navrx::limit || f.size()<22)return false;
  size_t n=f.size();auto p=(uint8_t*)ps_malloc(n);
  if(!p || f.read(p,n)!=n || !navrx::valid(p,n)){free(p);return false;}
  return install(p,false);
}
static void saveChunk(){
  if(!file || !out)return;
  size_t size=12+u32(file+4);
  size_t len=std::min(size_t(2048),size-written);
  if(out.write(file+written,len)!=len){out.close();return;}
  written+=len;
  if(written==size){
    out.close();
    if(SD.exists("/gz-route.emap")){
      SD.remove("/gz-prev.emap");
      if(!SD.rename("/gz-route.emap","/gz-prev.emap"))return;
    }
    SD.rename("/gz-stage.tmp","/gz-route.emap");
  }
}
static void update(const GpsFix& f){
  if(playing && file){
    uint32_t now=millis(),dt=updated?now-updated:200;
    updated=now;
    simulated=min(g_course.totalDistance(),simulated+min(dt,500U)*.012f);
    auto pts=g_course.points();
    int i=0;
    while(i+2<g_course.pointCount() && pts[i+1].dist<simulated)++i;
    auto a=pts[i].latLon(),b=pts[i+1].latLon();
    float t=(simulated-pts[i].dist)/max(.01f,pts[i+1].dist-pts[i].dist);
    cursor.lat=a.lat+t*(b.lat-a.lat);cursor.lon=a.lon+t*(b.lon-a.lon);
    heading=atan2((b.lon-a.lon)*projection.sx,(b.lat-a.lat)*projection.sy)*180/PI;
    joined=true;g_course.update(cursor,dt,heading);return;
  }
  if(sampleOnly || !file)return;
  if(!g_phone.position().point.valid){
    cursor=LatLon{};updated=0;heading=0;return;
  }
  if(!f.valid || f.lastUpdateMs==updated)return;
  cursor=f.latLon();
  g_course.update(f.latLon(),updated?f.lastUpdateMs-updated:1000,f.heading,!joined);
  if(g_course.crossTrack()<=OFF_COURSE_THRESHOLD_M)joined=true;
  updated=f.lastUpdateMs;
  if(isfinite(f.heading)&&f.speed>=1.5f)heading=f.heading;
}
static void streetStrip(const uint8_t* start,bool live){
  if(file[2]!='2')return;
  auto limit=file+12+u32(file+4)-2;
  auto road=start+1;
  float along=live?g_course.alongDistance():0;
  auto next=road+5+road[4];
  while(next<limit && u32(next)<=along){
    road=next;next=road+5+road[4];
  }
  auto street=[](const uint8_t* p){
    char name[25]={};memcpy(name,p+5,p[4]);return String(name);
  };
  canvas.fillRoundRect(4,177,312,24,5,BG);
  label(9,189,street(road),WHITE);
  if(next<limit){
    label(155,189,">",MUTED,1);
    label(311,189,street(next),MINT,2);
  }else label(310,189,"终点",MINT,2);
}
}
#include "nav/CityMap.h"
#include "GzStorage.h"
namespace city {
static void draw(){
  int n=u16(file+12);
  auto first=file+14;
  bool far=cursor.valid() && g_course.crossTrack()>220;
  bool live=cursor.valid();
  bool stale=live && !playing && millis()-updated>=20000U;
  bool follow=live && joined && !far && !overview;
  bool fresh=playing || (!sampleOnly && phoneFix.valid);
  float px=live?(cursor.lon-projection.lon)*projection.sx:east(first),py=live?(cursor.lat-projection.lat)*projection.sy:north(first);
  float mx=follow?px:east(first),my=follow?py:north(first);
  float a=follow && !northUp?heading*PI/180:0;
  const auto* turn=g_course.nextTurn();
  float next=turn?g_course.distanceToNextTurn():g_course.distanceRemaining();
  bool near=fresh && follow && !g_course.offCourse() && next<100;
  turnPriority=near;
  float scale=zoom==1?1.1f:zoom==2?.26f:near?1.1f:.52f;
  bool names=file[2]=='2';
  int center=follow && !northUp?(names?142:151):(names?105:119);
  if(!follow){
    int x1=mx,x2=mx,y1=my,y2=my;
    for(int i=0;i<n;i++){
      auto p=first+4*i;int x=east(p),y=north(p);
      x1=min(x1,x);x2=max(x2,x);y1=min(y1,y);y2=max(y2,y);
    }
    if(live){
      x1=min(x1,int(px));x2=max(x2,int(px));
      y1=min(y1,int(py));y2=max(y2,int(py));
    }
    mx=(x1+x2)*.5f;my=(y1+y2)*.5f;
    scale=min(275.f/max(1,x2-x1),(names?106.f:128.f)/max(1,y2-y1));
  }
  float c=cosf(a)*scale,s=sinf(a)*scale;
  auto project=[&](const uint8_t* p,int& x,int& y){
    float dx=east(p)-mx,dy=north(p)-my;
    x=160+lroundf(c*dx-s*dy);y=center-lroundf(s*dx+c*dy);
  };
  canvas.setClipRect(0,34,320,169);
  canvas.fillRect(0,34,320,169,CARD);
  const uint16_t ink[]={0x3209,0x632d,0x52ec,0x426a,0x248d,0x3269};
  auto end=navrx::roadsEnd(file);
  bool useLocalMap=end==first+4*n;
#if MULTI_SD
  useLocalMap=useLocalMap && atlas::routeReady(slot());
#else
  useLocalMap=useLocalMap && slot()==0;
#endif
  if(useLocalMap)streetmap::paint(mx,my,c,s,center,scale);
  int x,y,u,v;
  for(auto p=first+4*n;p+9<=end;p+=9){
    project(p+1,x,y);project(p+5,u,v);
    if(max(x,u)<0 || min(x,u)>319 || max(y,v)<34 || min(y,v)>203)continue;
    canvas.drawLine(x,y,u,v,ink[*p%6]);
  }
  project(first,x,y);
  for(int i=1;i<n;i++){
    project(first+4*i,u,v);
    if(max(x,u)>=0 && min(x,u)<320 && max(y,v)>=34 && min(y,v)<203)
      canvas.drawWideLine(x,y,u,v,4,near?GOLD:BLUE);
    x=u;y=v;
  }
  canvas.fillCircle(x,y,5,GOLD);
  project(first,x,y);canvas.fillCircle(x,y,5,MINT);
  if(live){
    int cx=160+lroundf(c*(px-mx)-s*(py-my)),cy=center-lroundf(s*(px-mx)+c*(py-my));
    canvas.fillCircle(cx,cy,10,BG);
    if(fresh && (playing || (isfinite(phoneFix.heading)&&phoneFix.speed>=1.5))){
      float h=heading*PI/180-a,dx=sinf(h),dy=-cosf(h);
      canvas.fillTriangle(cx+12*dx,cy+12*dy,cx-7*dx+8*dy,cy-7*dy-8*dx,cx-7*dx-8*dy,cy-7*dy+8*dx,WHITE);
    }else canvas.fillCircle(cx,cy,6,fresh?WHITE:stale?0x94b2:0x3496);
  }
  canvas.clearClipRect();
  if(!joined || (!far && !g_course.offCourse()))streetStrip(end,live && joined);
  canvas.fillRect(0,203,320,37,BG);
  canvas.fillRect(0,0,197,33,BG);
  String distanceText;
  String cue=sampleOnly?"广州试算":stale?"定位更新中":live?"上次位置":"路线预览";
  if(fresh && cursor.valid()){
    if(!joined)cue="等待进入路线";
    else if(far || g_course.offCourse())cue="已偏航";
    else if(g_course.finished())cue="已到达";
    else {
      String dir=!turn||turn->type==TurnType::Finish?"至终点":turn->type==TurnType::UTurn?"掉头":turn->angle<0?"左转":"右转";
      distanceText=next>=1000?String(next/1000,1):String(max(0,int(next)));
      cue=(next>=1000?String("km "):String("m "))+dir;
      if(dir=="左转" || dir=="右转"){
        int d=dir=="左转"?-1:1;
        canvas.fillRect(16,11,4,16,MINT);
        canvas.fillRect(d<0?9:18,9,11,4,MINT);
        canvas.fillTriangle(18+d*15,11,18+d*6,3,18+d*6,19,MINT);
      }
    }
  }
  if(distanceText.length())segment::value(36,16,distanceText,cue,22,158,near?GOLD:WHITE,0);
  else label(36,16,cue,near?GOLD:WHITE,0,&fonts::efontCN_16,1.2);
  label(9,221,playing?"模拟":follow?(northUp?"北向上":"跟随"):"全览",playing?GOLD:MINT);
  float speed=playing?12:ride.state().speed;
  segment::value(123,221,!playing&&!wheelSource&&!phoneFix.valid?"--":String(speed*3.6,1),"km/h",22,113);
  float left=live?g_course.distanceRemaining():g_course.totalDistance();
  segment::value(310,221,String(left/1000,2),"km",22,121,MINT,2);
  if(joined && live && fresh && !far && speed>1 && !g_course.offCourse()){
    canvas.fillRoundRect(246,38,70,23,6,BG);
    segment::value(281,49,String(int(ceilf(left/speed/60))),"分",16,68);
  }
  canvas.fillRect(0,202,int(320*max(0.f,1-left/g_course.totalDistance())),3,MINT);
}
}
