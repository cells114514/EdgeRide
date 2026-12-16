from pathlib import Path
import subprocess,tempfile
gps=Path('src/link/PhoneGps.h').read_text()
src=Path('src/Pages.h').read_text()
assert src.count('定位更新中')==1 and '定位信号弱' not in src
code="""
#include <cassert>
#include <string>
#include <cstdint>
using String=std::string;
struct GpsFix {bool valid; uint32_t lastUpdateMs;};
"""+gps[gps.index('struct PhonePosition'):gps.index('class PhoneGps')]+"""
enum {SPEED,STATS,MAP,FIX,HISTORY,DEVICE,LINK,PAGES};
enum class RideStatus{Paused,Stopped};
struct {RideStatus status;} s;
struct {PhonePosition pos; bool connected(){return true;} PhonePosition position(){return pos;}} g_phone;
uint32_t now;
uint32_t millis(){return now;}
String header(int page,bool demo=false){
"""+src[src.index('  const char* titles[]'):src.index('  label(11,16,title,MINT)')]+"""
 return title;
}
int main(){
 for(uint32_t start : {1000u,0xffffff00u}){
  g_phone.pos.point={true,start};
  for(int page=0;page<PAGES;page++){
   now=start;auto title=header(page);
   for(auto t:{5000,19999,20000,30000,60000}){
    now=start+t;
    assert(header(page)==(page==FIX && t>=20000?"定位更新中":title));
    assert(header(page,true)==title);
   }
  }
  g_phone.pos.point.lastUpdateMs=now;
  assert(header(FIX)=="定位");
  g_phone.pos={};now+=30000;assert(header(FIX)=="定位");
 }
}
"""
with tempfile.TemporaryDirectory() as d:
 exe=d+'/test'
 subprocess.run(['clang++','-std=c++17','-x','c++','-','-o',exe],input=code,text=True,check=True)
 subprocess.run([exe],check=True)
print('PASS')
