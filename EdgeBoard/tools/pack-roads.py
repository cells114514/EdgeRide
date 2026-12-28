"""Build the offline drawing layer. Routing still uses unrounded phone coordinates."""
from pathlib import Path
import math,json,struct,hashlib
root=Path(__file__).resolve().parents[1]
import argparse
parser=argparse.ArgumentParser()
parser.add_argument('--graph',type=Path)
parser.add_argument('--output',type=Path)
args=parser.parse_args()
if args.graph and not args.output:
    parser.error('--graph requires --output to avoid replacing the built-in map')
source=(args.graph or root.parent/'EdgeRide-iOS/EdgeRide/roads.json').read_bytes()
g=json.loads(source)
points=[(round((x+65536)/2),round((y+98304)/2)) for x,y in g['points']]
tiles=[bytearray() for _ in range(128*192)]
for name,k,d,i,nodes in g['ways']:
    a=points[nodes[0]]
    tile=None
    for idx in nodes[1:]:
        b=points[idx]
        steps=max(1,math.ceil(max(abs(u-v) for u,v in zip(a,b))/248))
        old=a
        for j in range(1,steps+1):
            x,y=[round(u+(v-u)*j/steps) for u,v in zip(old,b)]
            if (x,y)==a:continue
            if tile is None or not (0<=x-ox<1024 and 0<=y-oy<1024):
                col,row=a[0]//512,a[1]//512
                assert 0<=col<128 and 0<=row<192
                tile=tiles[row*128+col]
                ox=col*512-256;oy=row*512-256
                tile.extend(((a[0]-ox)|((a[1]-oy)<<10)|(k<<20)|(1<<23)).to_bytes(3,'little'))
            assert 0<=x-ox<1024 and 0<=y-oy<1024
            tile.extend(((x-ox)|((y-oy)<<10)|(k<<20)).to_bytes(3,'little'))
            a=x,y
off=[0]
for t in tiles:
    assert not t or t[2]&128
    off.append(off[-1]+len(t))
data=struct.pack('<24577I',*off)+b''.join(tiles)
print(len(data),max(map(len,tiles)),hashlib.sha256(source).hexdigest())
if not args.output:
    (root/'include/guangzhou.bin').write_bytes(data)
import zlib
dest=args.output or root.parent/'Guangzhou/maps/guangzhou.gzm'
dest.parent.mkdir(parents=True,exist_ok=True)
dest.write_bytes(struct.pack('<4sII',b'GZM1',len(data),zlib.crc32(data))+data)
