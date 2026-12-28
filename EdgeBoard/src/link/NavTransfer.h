#pragma once
#include <Arduino.h>
#include <cstring>
// N1: 0xa5, action, sequence (LE), bytes. Frames run on the BLE host task.
// Only a verified complete file is handed to the main loop.
namespace navrx {
constexpr size_t limit=250000;
static QueueHandle_t completed;
static uint8_t* pending=nullptr;
static size_t used=0;
static uint16_t seq=0;
inline uint16_t u16(const uint8_t* p){return p[0]|(uint16_t(p[1])<<8);}
inline uint32_t u32(const uint8_t* p){return u16(p)|(uint32_t(u16(p+2))<<16);}
// Only call on validated packets or on the embedded sample.
inline const uint8_t* roadsEnd(const uint8_t* p){
 auto end=p+12+u32(p+4);
 return p[2]=='2'?end-2-u16(end-2):end;
}
inline bool valid(const uint8_t* p,size_t size){
 if(!p || size<22 || size>limit || (memcmp(p,"GZ1!",4) && memcmp(p,"GZ2!",4) && memcmp(p,"ZH2!",4) && memcmp(p,"MC2!",4)) || u32(p+4)!=size-12)return false;
 uint32_t h=2166136261U;
 for(size_t i=12;i<size;i++)h=(h^p[i])*16777619U;
 size_t n=u16(p+12);
 size_t base=14+4*n;
 if(h!=u32(p+8) || n<2 || n>8000 || size<base)return false;
 if(p[2]=='1')return (size-base)%9==0;
 if(size<base+9)return false;
 size_t len=u16(p+size-2);
 if(len<7 || len>size-base-2 || (size-base-2-len)%9)return false;
 auto start=p+size-2-len;
 if(p[0]=='M' ? (start[0]>>1)<2 : (start[0]>>1)!=(p[0]=='Z'?1:0))return false;
 size_t pos=1;uint32_t last=0;
 while(pos<len){
   if(len-pos<5)return false;
   uint32_t metres=u32(start+pos);
   size_t bytes=start[pos+4];
   if(!bytes || bytes>24 || pos+5+bytes>len || (pos==1 && metres) || metres<last)return false;
   last=metres;pos+=5+bytes;
 }
 return true;
}
inline void reset(){free(pending);pending=nullptr;used=seq=0;}
inline void feed(const uint8_t* p,size_t n){
 if(!completed || n<4)return;
 if(p[1]==3){reset();uint8_t* blank=nullptr;xQueueSend(completed,&blank,0);return;}
 if(p[1]==0){reset();pending=(uint8_t*)ps_malloc(limit);}
 if(!pending || u16(p+2)!=seq++ || n-4>limit-used){reset();return;}
 memcpy(pending+used,p+4,n-4);used+=n-4;
 if(p[1]==2){
   if(valid(pending,used) && xQueueSend(completed,&pending,0)==pdTRUE)pending=nullptr;
   reset();
 }
}
}
