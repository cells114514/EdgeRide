#include "link/NavTransfer.h"
#include <fstream>
#include <vector>
#include <iostream>
int main(int argc,char** argv){
 using namespace navrx;
 uint8_t* result=nullptr;completed=&result;
 for(int i=1;i<argc;i++){
  std::ifstream f(argv[i],std::ios::binary);
  std::vector<uint8_t> bytes(std::istreambuf_iterator<char>(f),{});
  assert(valid(bytes.data(),bytes.size()));
  if(bytes[2]=='2'){
    auto wrongCity=bytes;
    bool zh=bytes[0]=='Z';
    wrongCity[0]=zh?'G':'Z';wrongCity[1]=zh?'Z':'H';
    assert(!valid(wrongCity.data(),wrongCity.size()));
  }
  for(int len:{16,176})for(int mode:{0,1,2}){
   int index=0;
   for(size_t j=0;j<bytes.size();j+=len,index++){
    std::vector<uint8_t> a={165,uint8_t(j?1:0),uint8_t(index),uint8_t(index>>8)};
    a.insert(a.end(),bytes.begin()+j,bytes.begin()+std::min(j+len,bytes.size()));
    if(mode==1 && index==1)continue;
    if(mode==2 && index==0)a[5]^=1;
    feed(a.data(),a.size());
   }
   uint8_t final[]={165,2,uint8_t(index),uint8_t(index>>8)};
   feed(final,4);
   if(mode==0){assert(result && !memcmp(result,bytes.data(),bytes.size()));free(result);result=nullptr;}
   else assert(!result);
  }
  std::cout<<argv[i]<<" pass\n";
 }
}
