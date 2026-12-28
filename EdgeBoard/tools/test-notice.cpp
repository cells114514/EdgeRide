#include "../src/link/Notice.h"
#include <cassert>
using namespace notice;
int main(){
  uint8_t e[8]={};
  assert(alert(e));
  e[1]=1;assert(!alert(e));
  e[1]=4;assert(!alert(e));
  e[1]=2;assert(alert(e));
  e[0]=1;assert(!alert(e));
  e[0]=2;assert(!alert(e));
  Item i{};
  i.uid=42;
  uint8_t bytes[]={0,42,0,0,0,0,3,0,'a','p','p',1,3,0,0xe5,0xbc,0xa0,3,3,0,'a',10,'b'};
  for(size_t n=0;n<sizeof bytes;n++)assert(decode(bytes,n,i)==More);
  assert(decode(bytes,sizeof bytes,i)==Complete);
  assert(!strcmp(i.app,"app") && !strcmp(i.title,"张") && !strcmp(i.body,"a b"));
  bytes[1]=43;assert(decode(bytes,sizeof bytes,i)==Invalid);
  bytes[1]=42;bytes[7]=255;assert(decode(bytes,sizeof bytes,i)==Invalid);
}
