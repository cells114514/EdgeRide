#pragma once
#include <stdint.h>
#include <stddef.h>
namespace gzmap {
constexpr size_t indexBytes=(128*192+1)*4;
inline uint32_t word(const uint8_t* p){
 return uint32_t(p[0])|(uint32_t(p[1])<<8)|(uint32_t(p[2])<<16)|(uint32_t(p[3])<<24);
}
inline bool valid(const uint8_t* p,size_t n){
 if(!p || n<=indexBytes || word(p)!=0)return false;
 uint32_t prev=0;
 for(size_t i=4;i<indexBytes;i+=4){
   uint32_t next=word(p+i);
   if(next<prev || next>n-indexBytes || next%3)return false;
   if(next>prev && !(p[indexBytes+prev+2]&128))return false;
   prev=next;
 }
 return prev==n-indexBytes;
}
}
