// Run from repository root. Simulates SD and PSRAM with the real map bytes.
#include <cassert>
#include <cstdio>
#include <fstream>
#include <string>
#include <vector>
#include <algorithm>
#include <cmath>
using namespace std;
#define MULTI_SD 1
#define FILE_READ 0
static bool missing=false,corrupt=false,shortRead=false;
static size_t biggest=0;
struct File {
  ifstream f;
  explicit operator bool() const {return f.is_open();}
  void close(){if(f.is_open())f.close();}
  size_t size(){auto p=f.tellg();f.seekg(0,ios::end);auto n=f.tellg();f.seekg(p);return size_t(n);}
  bool available(){return f.peek()!=EOF;}
  size_t readBytesUntil(char sep,char* dst,size_t n){
    size_t i=0;char c;
    while(i<n && f.get(c) && c!=sep)dst[i++]=c;
    return i;
  }
  size_t read(uint8_t* dst,size_t n){
    biggest=max(biggest,n);
    if(shortRead && n>12)return 0;
    f.read((char*)dst,n);
    if(corrupt && n>12)dst[0]^=1;
    return f.gcount();
  }
};
struct {
  File open(const char* path,int){
    if(missing)return {};
    return {ifstream(string(string(path)=="/maps/guangzhou.gzm"?"Guangzhou":"MultiCity")+path,ios::binary)};
  }
} SD;
struct {bool mounted(){return true;}} recorder;
struct {size_t left=8<<20;size_t getFreePsram(){return left;}} ESP;
struct {void printf(const char*,...){}} Serial;
void* ps_malloc(size_t n){return malloc(n);}
#include "../EdgeBoard/src/nav/GzStorage.h"
namespace navrx {uint32_t u32(const uint8_t* p){return gzmap::word(p);}}
struct {void drawLine(int,int,int,int,int){}} canvas;
#include "paint.inc"
int main(){
  using namespace atlas;
  assert(string(loadGz())=="catalog" && atlas::count==2 && !gz_tiles);
  Region bad;
  char row[]="../bad,TEST,1,2,100000,110750,0,1,2,3";
  assert(!bad.parse(row));
  uint32_t now=0;
  auto fix=[&](double lon,double lat,bool route=false){
    atlas::select(lon,lat,route,now);
    now+=1600;atlas::select(lon,lat,route,now);
  };
  auto finish=[&](){int steps=0;while(buf){step(now+=6);assert(++steps<512);}};
  fix(113.32,23.1);assert(buf && !gz_tiles);finish();
  assert(routeReady() && gzBytes==3542437 && paint(-23585,-26711,.16,0,118,.16)>0);
  atlas::select(113.58,22.26,false,now);assert(!buf);
  fix(113.58,22.26);step(now+=6);assert(buf && routeReady());
  fix(113.32,23.1);assert(!buf && routeReady());
  corrupt=true;fix(113.58,22.26);finish();assert(string(status)=="invalid" && routeReady());
  corrupt=false;fix(113.58,22.26);assert(!buf);
  now+=30000;fix(113.58,22.26);finish();
  assert(active==1 && !routeReady() && gzBytes==1348258);
  assert(paint(8561,7202,.16,0,118,.16)>0 && paint(8561,7202,0,.16,143,.16)>0);
  fix(113.58,22.26,true);finish();assert(routeReady());
  atlas::select(113.32,23.1,true,now,1);finish();
  assert(routeReady(1) && !routeReady());
  fix(113.32,23.1,true);finish();assert(routeReady());
  fix(120,25);assert(target==-1 && !buf);
  missing=true;fix(113.58,22.26);assert(string(status)=="missing" && routeReady());missing=false;
  now+=30000;shortRead=true;fix(113.58,22.26);finish();assert(string(status)=="read");shortRead=false;
  now+=30000;ESP.left=1024;fix(113.58,22.26);assert(string(status)=="memory" && !buf);
  now+=30000;ESP.left=8<<20;fix(113.58,22.26);finish();assert(active==1 && biggest<=16384);
  char extra[]="test,Test,121,30,96000,111000,120.9,29.9,121.1,30.1,42";
  assert(regions[2].parse(extra));atlas::count=3;
  std::swap(regions[0],regions[2]);
  assert(bySlot(42)==0 && bySlot(0)==2 && bySlot(43)==-1);
  atlas::select(0,0,true,now,42);assert(target==0);
  char old[]="zhuhai,Old,113.5,22.2,103100,110750,113.06,21.93,113.69,22.43";
  Region legacy;assert(legacy.parse(old) && legacy.slot==1);
  free((void*)gz_tiles);
  puts("PASS Guangzhou/Zhuhai, paint, route lock, debounce, cancellation, CRC, missing, short read, low memory, retry");
}
