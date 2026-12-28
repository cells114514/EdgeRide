#include <cassert>
#include <vector>
#include <cstring>
#include <cstdio>
#include <fstream>
#include <algorithm>
#include <string>
using namespace std;
#define GZ_SD 1
#define FILE_READ 0
vector<uint8_t> dataFile;
bool mounted=true,present=true,failAlloc=false,shortRead=false;
struct { bool mounted(){return ::mounted;} } recorder;
struct File{
 size_t pos=0;
 explicit operator bool(){return present;}
 size_t size(){return dataFile.size();}
 size_t read(uint8_t* p,size_t n){
  if(shortRead && pos>=16384)return 0;
  n=min(n,size()-pos);memcpy(p,dataFile.data()+pos,n);pos+=n;return n;
 }
};
struct { File open(const char* path,int){assert(string(path)=="/maps/guangzhou.gzm");return {};} } SD;
struct {size_t left=8<<20;size_t getFreePsram(){return left;}} ESP;
struct {void printf(const char*,...){}} Serial;
void delay(int){}
void* ps_malloc(size_t n){return failAlloc?nullptr:malloc(n);}
#include "../../EdgeBoard/src/nav/GzStorage.h"
int main(){
 ifstream f("Guangzhou/maps/guangzhou.gzm",ios::binary);
 dataFile.assign(istreambuf_iterator<char>(f),{});assert(dataFile.size()>100000);
 auto check=[](string code){assert(code==loadGz());assert(!gz_tiles && !gzBytes);};
 mounted=false;check("no-sd");mounted=true;present=false;check("missing");present=true;
 dataFile[0]^=1;check("header");dataFile[0]^=1;
 dataFile[4]^=1;check("size");dataFile[4]^=1;
 ESP.left=1024;check("reserve");ESP.left=8<<20;
 failAlloc=true;check("alloc");failAlloc=false;
 shortRead=true;check("read");shortRead=false;
 dataFile.back()^=1;check("invalid");dataFile.back()^=1;
 dataFile[16]=255;assert(!gzmap::valid(dataFile.data()+12,dataFile.size()-12));dataFile[16]=0;
 assert(string(loadGz())=="psram");
 ifstream raw("EdgeBoard/include/guangzhou.bin",ios::binary);
 vector<uint8_t> flash(istreambuf_iterator<char>(raw),{});
 assert(gzBytes==flash.size() && !memcmp(gz_tiles,flash.data(),gzBytes));
 free((void*)gz_tiles);puts("PASS: SD faults, bad tile offsets, PSRAM equals flash");
}
