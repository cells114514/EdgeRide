#pragma once
#include <stdint.h>
#include <string.h>
namespace notice {
struct Item {
  uint32_t uid, since;
  bool call;
  char app[96],title[97],body[145];
};
bool current(Item&);
void dismiss();

// ANCS Get Notification Attributes response, in requested order.
enum Result { More, Invalid, Complete };
inline Result decode(const uint8_t* data,size_t n,Item& item){
  if(n<5)return More;
  if(data[0] || memcmp(data+1,&item.uid,4))return Invalid;
  size_t p=5;
  for(unsigned i=0;i<3;i++){
    if(n-p<3)return More;
    if(data[p]!=(i==2?3:i))return Invalid;
    size_t len=data[p+1]+256u*data[p+2];
    p+=3;
    if(len>512-p)return Invalid;
    if(n-p<len)return More;
    char* out=i==0?item.app:i==1?item.title:item.body;
    size_t cap=i==0?sizeof item.app:i==1?sizeof item.title:sizeof item.body;
    size_t k=0;
    while(k<len){
      uint8_t c=data[p+k];
      size_t width=c<128?1:c<194?0:c<224?2:c<240?3:c<=244?4:0;
      if(!width || k+width>len || k+width>=cap)break;
      for(size_t j=1;j<width;j++)if((data[p+k+j]&192)!=128)return Invalid;
      memcpy(out+k,data+p+k,width);
      if(c<32)out[k]=' ';
      k+=width;
    }
    out[k]=0;
    p+=len;
  }
  return p==n?Complete:Invalid;
}
inline bool alert(const uint8_t* e){return e[0]==0 && !(e[1]&5);}
}
