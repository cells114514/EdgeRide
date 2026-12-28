#pragma once
#include <esp_rom_crc.h>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include "GzFormat.h"

// Only the main loop accesses the loader and renderer. Publish after CRC + index checks.
static const uint8_t* gz_tiles=nullptr;
namespace atlas {
struct Region {
  int slot=-1;
  char id[25],label[19];
  double lon,lat,sx,sy,west,south,east,north;
  bool covers(double x,double y) const {
    return x>=west && x<=east && y>=south && y<=north;
  }
  bool parse(char* line){
    char* fields[10];
    for(int i=0;i<10;i++){
      fields[i]=strsep(&line,",");
      if(!fields[i] || !*fields[i])return false;
    }
    char* code=line;
    if(strlen(fields[0])>=sizeof id || strlen(fields[1])>=sizeof label ||
       strspn(fields[0],"abcdefghijklmnopqrstuvwxyz0123456789_-")!=strlen(fields[0]))return false;
    strcpy(id,fields[0]);strcpy(label,fields[1]);
    double* values[]={&lon,&lat,&sx,&sy,&west,&south,&east,&north};
    for(int i=0;i<8;i++){
      char* end=nullptr;
      *values[i]=strtod(fields[i+2],&end);
      if(*end || !std::isfinite(*values[i]))return false;
    }
    // Original ten-column cards and reserved legacy packet projections.
    int legacy=-1;
    if(!strcmp(id,"guangzhou") && lon==113.55 && lat==23.35 && sx==102300 && sy==110750)legacy=0;
    if(!strcmp(id,"zhuhai") && lon==113.5 && lat==22.2 && sx==103100 && sy==110750)legacy=1;
    slot=legacy;
    if(code){
      if(!*code || strlen(code)>3 || strspn(code,"0123456789")!=strlen(code))return false;
      slot=atoi(code);
      if(slot>127 || (slot<2 && slot!=legacy))return false;
    }
    return west>=-180 && east<=180 && south>=-90 && north<=90 &&
      west<east && south<north && covers(lon,lat) && sx>=1000 && sx<=120000 &&
      sy>=100000 && sy<=120000 && (lon-west)*sx<=65536 && (east-lon)*sx<65536 &&
      (lat-south)*sy<=98304 && (north-lat)*sy<98304;
  }
};
static Region regions[32];
static int count=0,active=-1,target=-1,candidate=-1;
static uint32_t since=0,started=0,retryAt=0;
static File input;
static uint8_t* buf=nullptr;
static size_t pos=0,len=0;
static uint32_t checksum=0,expected=0;
static const char* status="idle";
static const char* catalog(){
  if(!recorder.mounted())return "no-sd";
  File f=SD.open("/maps/cities.csv",FILE_READ);
  if(!f)return "no-catalog";
  while(f.available() && count<32){
    char line[192];
    size_t n=f.readBytesUntil('\n',line,sizeof(line)-1);
    if(n==sizeof(line)-1){count=0;return "line-too-long";}
    if(n && line[n-1]=='\r')--n;
    line[n]=0;
    if(!n || line[0]=='#')continue;
    Region& r=regions[count];
    if(!r.parse(line))continue;
    bool duplicate=false;
    for(int i=0;i<count;i++)if(!strcmp(r.id,regions[i].id) || (r.slot>=0 && r.slot==regions[i].slot))duplicate=true;
    if(duplicate)continue;
    ++count;
  }
  return count?"catalog":"empty";
}
static void cancel(){
  input.close();free(buf);buf=nullptr;pos=len=0;
}
static void fail(const char* why,uint32_t now){
  cancel();status=why;retryAt=now+30000;
}
static void start(int next,uint32_t now){
  cancel();target=next;retryAt=now;started=now;
  if(next<0 || next==active){status=next<0?"outside":"ready";return;}
  char path[40];snprintf(path,sizeof path,"/maps/%s.gzm",regions[next].id);
  input=SD.open(path,FILE_READ);
  uint8_t hdr[12];
  if(!input)return fail("missing",now);
  if(input.read(hdr,12)!=12 || memcmp(hdr,"GZM1",4))return fail("header",now);
  len=gzmap::word(hdr+4);
  if(len<=gzmap::indexBytes || len>7*1024*1024 || input.size()!=len+12)return fail("size",now);
  expected=gzmap::word(hdr+8);checksum=0;
  // Keep the previous layer if both fit. Larger pairs share a single slot.
  if(ESP.getFreePsram()>=len+1048576)buf=(uint8_t*)ps_malloc(len);
  if(!buf && gz_tiles && ESP.getFreePsram()+gzBytes>=len+1048576){
    free((void*)gz_tiles);gz_tiles=nullptr;active=-1;gzBytes=0;
    if(ESP.getFreePsram()>=len+1048576)buf=(uint8_t*)ps_malloc(len);
  }
  if(!buf)return fail("memory",now);
  status="loading";
}
static int bySlot(int slot){
  for(int i=0;slot>=0 && i<count;i++)if(regions[i].slot==slot)return i;
  return -1;
}
static void select(double lon,double lat,bool route,uint32_t now,int slot=0){
  int next=-1;
  if(route)next=bySlot(slot);
  else{
    if(active>=0 && regions[active].covers(lon,lat))next=active;
    for(int i=0;next<0 && i<count;i++)if(regions[i].covers(lon,lat))next=i;
  }
  if(next!=candidate){candidate=next;since=now;}
  if(!route && now-since<1500)return;
  if(next!=target || (next>=0 && active!=next && !buf && int32_t(now-retryAt)>=0))start(next,now);
}
static void step(uint32_t now){
  if(!buf)return;
  const size_t chunk=len-pos>16384?16384:len-pos;
  if(input.read(buf+pos,chunk)!=chunk)return fail("read",now);
  checksum=esp_rom_crc32_le(checksum,buf+pos,chunk);
  pos+=chunk;
  if(pos!=len)return;
  if(checksum!=expected || !gzmap::valid(buf,len))return fail("invalid",now);
  free((void*)gz_tiles);gz_tiles=buf;buf=nullptr;
  active=target;gzBytes=len;gzTime=now-started;status="ready";cancel();
}
static bool routeReady(int slot=0){return active>=0 && active==(bySlot(slot));}
}
static const char* loadGz(){return atlas::catalog();}
