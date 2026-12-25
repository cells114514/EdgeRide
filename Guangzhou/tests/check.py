"""Verify the actual firmware binaries, map renderer and route receiver on a desktop."""
from pathlib import Path
import struct, json, subprocess, tempfile, os
root=Path(__file__).resolve().parents[2]
os.chdir(root)
board=Path('EdgeBoard')
build=board/'.pio/build'
raw=(board/'include/guangzhou.bin').read_bytes()
for env,limit in [('gz_flash',0x600000),('gz_psram',0x300000)]:
 path=build/env
 app=(path/'firmware.bin').read_bytes()
 table=(path/'partitions.bin').read_bytes()
 assert any(struct.unpack_from('<HBBII',table,j) in [(0x50aa,0,0,65536,limit),(0x50aa,0,16,65536,limit)] for j in range(0,0xc00,32))
 assert len(app)<limit and (raw in app)==(env=='gz_flash')
 print(env,len(app),'partition and map OK')
def call(*args):subprocess.run([str(a) for a in args],check=True)
stops=json.loads(Path('EdgeRide-iOS/EdgeRide/stops.json').read_bytes())
with tempfile.TemporaryDirectory() as d:
 d=Path(d)
 def compile_(source,exe):
  call('g++','-std=c++17','-IGuangzhou/tests','-IEdgeRide-iOS/Tests/BRouter','-IEdgeBoard/src',source,'-o',exe)
 storage=d/'storage.exe'
 compile_('Guangzhou/tests/storage.cpp',storage)
 call(storage)
 t=(board/'src/nav/CityMap.h').read_text(encoding='utf8')
 paint=t[t.index('static int paint'):t.index('static int segments')]
 code="""#include "link/NavTransfer.h"
#include <fstream>
#include <vector>
#include <cmath>
#include <cstdio>
using namespace std;
const uint8_t* gz_tiles;
struct Canvas {void drawLine(int,int,int,int,int){}} canvas;
"""+paint+"""
int main(int argc,char** argv){
 ifstream f("EdgeBoard/include/guangzhou.bin",ios::binary);
 vector<uint8_t> raw(istreambuf_iterator<char>(f),{});
 gz_tiles=raw.data();
 for(int i=1;i<argc;i+=2){
   int x=atoi(argv[i]),y=atoi(argv[i+1]);
   assert(paint(x,y,.16,0,118,.16)>0);
   assert(paint(x,y,0,.16,143,.16)>0);
 }
 gz_tiles=nullptr;
 assert(!paint(0,0,.16,0,118,.16));
 printf("PASS paint: %d landmarks, north/heading and no map\\n",argc/2);
}
"""
 (d/'paint.cpp').write_text(code)
 compile_(d/'paint.cpp',d/'paint.exe')
 call(d/'paint.exe',*[s[k] for s in stops for k in ('x','y')])
 compile_('EdgeRide-iOS/Tests/BRouter/check.cpp',d/'check.exe')
 sample=(board/'src/nav/GuangzhouSample.h').read_text().split('{')[1].split('}')[0]
 demo=bytes(int(v) for v in sample.split(',') if v.strip())
 assert demo[:4]==b'GZ1!' and len(demo)==14+4*struct.unpack_from('<H',demo,12)[0]
 for offset,stop in [(14,stops[0]),(len(demo)-4,stops[1])]:
  x,y=struct.unpack_from('<HH',demo,offset)
  assert (2*x-65536-stop['x'])**2+(3*y-98304-stop['y'])**2<=250**2
 (d/'demo.emap').write_bytes(demo)
 call(d/'check.exe',d/'demo.emap')
 for i,pair in enumerate(json.loads(Path('Guangzhou/pairs.json').read_text())):
  body=struct.pack('<H',81)
  for j in range(81):
   p={k:round(pair[0][k]+(pair[1][k]-pair[0][k])*j/80) for k in ('x','y')}
   u,v=(p['x']+65537)//2,(p['y']+98305)//3
   assert abs(2*u-65536-p['x'])<=1 and abs(3*v-98304-p['y'])<=1
   body+=struct.pack('<HH',u,v)
  body+=struct.pack('<BIB3sH',0,0,3,b'GZ1',9)
  h=2166136261
  for byte in body:h=((h^byte)*16777619)&0xffffffff
  packet=d/f'{i}.emap'
  packet.write_bytes(struct.pack('<4sII',b'GZ2!',len(body),h)+body)
  call(d/'check.exe',packet)
