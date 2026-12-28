#pragma once
#include "GzFormat.h"
static uint32_t gzBytes=0,gzTime=0;
#if MULTI_SD
#include "MultiMap.h"
#elif GZ_SD
#include <esp_rom_crc.h>
static const uint8_t* gz_tiles=nullptr;
static const char* loadGz(){
 if(!recorder.mounted())return "no-sd";
 File f=SD.open("/maps/guangzhou.gzm",FILE_READ);
 if(!f)return "missing";
 uint8_t hdr[12];
 if(f.read(hdr,12)!=12 || memcmp(hdr,"GZM1",4))return "header";
 size_t len=gzmap::word(hdr+4);
 if(len<=gzmap::indexBytes || len>7*1024*1024 || f.size()!=12+len)return "size";
 if(ESP.getFreePsram()<len+1024*1024)return "reserve";
 auto p=(uint8_t*)ps_malloc(len);
 if(!p)return "alloc";
 uint32_t crc=0;
 for(size_t off=0;off<len;){
   size_t chunk=min(size_t(16384),len-off);
   if(f.read(p+off,chunk)!=chunk){free(p);return "read";}
   crc=esp_rom_crc32_le(crc,p+off,chunk);
   off+=chunk;
   if(off%262144==0)delay(1);
 }
 if(crc!=gzmap::word(hdr+8) || !gzmap::valid(p,len)){free(p);return "invalid";}
 gz_tiles=p;gzBytes=len;
 return "psram";
}
#else
asm(".pushsection .rodata\n.balign 4\n.global gz_tiles\ngz_tiles:\n.incbin \"include/guangzhou.bin\"\n.global gz_end\ngz_end:\n.popsection\n");
extern "C" const uint8_t gz_tiles[],gz_end[];
static const char* loadGz(){
 gzBytes=uintptr_t(gz_end)-uintptr_t(gz_tiles);
 return "flash";
}
#endif
static const char* gzStatus="init";
static void reportGz(){
#if MULTI_SD
 Serial.printf("SD cities=%d active=%s target=%s status=%s read=%u/%u\n",atlas::count,
   atlas::active<0?"-":atlas::regions[atlas::active].id,
   atlas::target<0?"-":atlas::regions[atlas::target].id,atlas::status,unsigned(atlas::pos),unsigned(atlas::len));
#endif
 Serial.printf("GZ map=%s bytes=%u loadMs=%u freePSRAM=%u\n",gzStatus,gzBytes,gzTime,ESP.getFreePsram());
}
