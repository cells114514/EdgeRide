"""Call the real Rust BRouter FFI with Guangzhou landmark pairs."""
import ctypes as c, json, sys, os
from pathlib import Path
lib=c.CDLL(str(Path(sys.argv[1]).resolve()))
route=lib.edge_route
route.argtypes=[c.c_char_p]+[c.c_double]*5+[c.POINTER(c.c_double),c.c_int,c.POINTER(c.c_double)]
route.restype=c.c_int
root=Path(__file__).resolve().parents[2]
directory=os.fsencode(root/'EdgeRide-iOS/EdgeRide/BRouter')
for pair,(a,b) in enumerate(json.loads((root/'Guangzhou/pairs.json').read_text())):
 coords=(c.c_double*16000)()
 distance=c.c_double()
 x,y,tx,ty=[v for p in (a,b) for v in (113.55+p['x']/102300,23.35+p['y']/110750)]
 n=route(directory,x,y,tx,ty,-1,coords,8000,c.byref(distance))
 print(n,round(distance.value),'m',flush=True)
 assert 2<=n<=8000 and distance.value>1
 for i in range(n):
  assert 112.92<=coords[i*2]<=114.18 and 22.48<=coords[i*2+1]<=24.22
 for i,lon,lat in [(0,x,y),(n-1,tx,ty)]:
  assert ((coords[i*2]-lon)*102300)**2+((coords[i*2+1]-lat)*110750)**2<=250**2

 if pair==0 and "--sample" in sys.argv:
  import struct
  points=[]
  for i in range(n):
   xy=((round((coords[2*i]-113.55)*102300)+65537)//2,
       (round((coords[2*i+1]-23.35)*110750)+98305)//3)
   if not points or xy!=points[-1]:points.append(xy)
  body=struct.pack("<H",len(points))+b"".join(struct.pack("<HH",*p) for p in points)
  h=2166136261
  for b in body:h=((h^b)*16777619)&0xffffffff
  packet=struct.pack("<4sII",b"GZ1!",len(body),h)+body
  header="// OSM contributors, ODbL. Canton Tower to Huacheng Square.\nstatic const uint8_t demoRoads[] PROGMEM={\n"
  header+="".join(",".join(map(str,packet[i:i+24]))+",\n" for i in range(0,len(packet),24))
  (root/"EdgeBoard/src/nav/GuangzhouSample.h").write_text(header+"};\n")
