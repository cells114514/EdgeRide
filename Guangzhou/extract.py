"""Extract Guangzhou and a 1.5 km boundary margin from a Guangdong OSM PBF."""
import osmium as o, shapely as sh, json, re, sys, hashlib
from pathlib import Path
root=Path(__file__).resolve().parents[1]
source=Path(sys.argv[1])
with source.open("rb") as f:
    digest=hashlib.file_digest(f,"md5").hexdigest()
print("source",digest,flush=True)
if digest!=sys.argv[2]: raise ValueError("PBF checksum mismatch")
rels=[r.id for r in o.FileProcessor(source,o.osm.RELATION).with_filter(o.filter.TagFilter(("boundary","administrative"))) if r.tags.get("name") in ("广州市","广州") or r.tags.get("wikidata")=="Q16572"]
print("city",rels,flush=True)
assert rels
factory=o.geom.WKBFactory()
areas=[sh.from_wkb(factory.create_multipolygon(a)) for a in o.FileProcessor(source).with_areas(o.filter.IdFilter(rels)).with_filter(o.filter.EntityFilter(o.osm.AREA)) if not a.from_way() and a.orig_id() in rels]
city=max(areas,key=lambda a:a.area).buffer(.014)
print("boundary",city.bounds,flush=True)
assert city.area>0.5
sh.prepare(city)
nodes={};blocked=set();ways=[];coords=[];idx={};poi={};restrictions=[]
def xy(l):
 x,y=l.lon,l.lat
 if 112.92<x<114.18 and 22.48<y<24.22:return (round((x-113.55)*102300),round((y-23.35)*110750))
def name(t):return t.get("name:zh",t.get("name",""))
landmarks="广州塔 花城广场 广州图书馆 广东省博物馆 海心桥 广州大剧院 越秀公园 广州东站 广州南站 广州站 流花湖公园 海珠湖公园 天河公园 广州大学城 广州动物园 广州文化公园 广州北站 荔湾湖公园 黄埔公园 广州国际生物岛 南沙客运港 从化客运站 增城广场".split()
def place(t,p):
 a=name(t)
 if a=="广州塔" and (t.get("artwork_type") or not -24200<p[0]<-23000):return
 if a in landmarks and not t.get("highway") and not t.get("bus") and not t.get("subway"):
  priority=int(bool(t.get("tourism") or t.get("leisure") or t.get("amenity") or t.get("building")))
  if a not in poi or priority>poi[a][0]:poi[a]=(priority,p)
def node(k):
 if k not in idx:idx[k]=len(coords);coords.append(nodes[k])
 return idx[k]
class Data:
 def node(self,n):
  p=xy(n.location)
  if not p:return
  t=n.tags
  if name(t) in landmarks and sh.contains_xy(city,n.location.lon,n.location.lat):place(t,p)
  if t.get('bicycle',t.get('access','')) in ('no','private','dismount') or t.get('barrier') in ('wall','fence','border_control','stile','turnstile','block'):blocked.add(n.id)
 def way(self,w):
  if not len(w.nodes):return
  loc=w.nodes[0].location
  if not loc.valid() or not xy(loc) or not sh.contains_xy(city,loc.lon,loc.lat):return
  t=w.tags;h=t.get('highway','');a=name(t)
  if a:place(t,xy(loc))
  if not h:return
  ids=[]
  for n in w.nodes:
   if not n.location.valid():return
   p=xy(n.location)
   if not p:return
   nodes[n.ref]=p;ids.append(n.ref)
  if h not in 'motorway motorway_link trunk trunk_link primary primary_link secondary secondary_link tertiary tertiary_link residential unclassified living_street service cycleway track path footway pedestrian road'.split() or t.get('area')=='yes':return
  b=t.get('bicycle',t.get('vehicle',t.get('access','')))
  explicit=t.get('bicycle') in ('yes','designated','permissive')
  cls=0 if h.startswith(('motorway','trunk')) else 1 if h.startswith(('primary','secondary')) else 2 if h.startswith('tertiary') else 4 if h=='cycleway' or explicit else 5 if h in ('path','footway','pedestrian','service','track') else 3
  if h in ('trunk','trunk_link') and explicit and t.get('motorroad')!='yes':cls=1
  on=t.get('oneway:bicycle',t.get('oneway','yes' if t.get('junction')=='roundabout' else 'no'))
  direction=1 if on in ('yes','true','1') else -1 if on=='-1' else 2
  if 'oneway:bicycle' not in t and t.get('cycleway','').startswith('opposite'):direction=2
  if cls==0 or b in ('no','private','customers','delivery','dismount','use_sidepath','destination','agricultural','forestry') or t.get('motorroad')=='yes' or (not explicit and (h in ('path','footway','pedestrian','track','primary_link','secondary_link') or t.get('tunnel')=='yes' or t.get('layer','0') not in ('0','') and t.get('bridge')=='yes' and cls==1)) or re.search('口岸|高速|港珠澳|匝道|高架|隧道',a):direction=0
  ways.append([a,cls,direction,w.id,[node(i) for i in ids]])
 def relation(self,r):
  if r.tags.get('type')!='restriction' or 'bicycle' in r.tags.get('except',''):return
  k=r.tags.get('restriction:bicycle',r.tags.get('restriction',''))
  m={i.role:i.ref for i in r.members if i.type in ('n','w')}
  if m.get('via') in idx and 'from' in m and 'to' in m and k.startswith(('no_','only_')):restrictions.append([idx[m['via']],m['from'],m['to'],int(k.startswith('only_'))])
d=Data()
for n in o.FileProcessor(source,o.osm.NODE).with_filter(o.filter.KeyFilter("barrier","access","bicycle","name")):d.node(n)
print("nodes done",flush=True)
for w in o.FileProcessor(source,o.osm.NODE|o.osm.WAY).with_locations().with_filter(o.filter.EntityFilter(o.osm.WAY)).with_filter(o.filter.KeyFilter("highway","name")):d.way(w)
for r in o.FileProcessor(source,o.osm.RELATION).with_filter(o.filter.TagFilter(("type","restriction"))):d.relation(r)
out=root/"EdgeRide-iOS/EdgeRide"
def save(file,data):
 with (out/file).open("w",encoding="utf8") as f:json.dump(data,f,ensure_ascii=False,separators=(",",":"))
# Prefer the tower footprint over the namesake sculpture and station in this extract.
poi["广州塔"]=(2,xy(o.osm.Location(113.3194554,23.1088177)))
stops=[dict(name=a,x=poi[a][1][0],y=poi[a][1][1]) for a in landmarks if a in poi]
print(len(coords),len(ways),len(restrictions),stops,flush=True)
assert len(stops)>=8 and len(ways)>50000
save("roads.json",dict(points=coords,ways=ways,blocked=sorted(idx[i] for i in blocked if i in idx),turns=restrictions))
save("stops.json",stops)


selected=[{k:v for k,v in stop.items() if k in ("x","y")} for stop in stops]
Path(__file__).with_name("pairs.json").write_text(json.dumps([[selected[i],selected[j]] for i,j in [(0,1),(2,5),(6,7)]]))
