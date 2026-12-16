import osmium as o,json,re,hashlib
from pathlib import Path
assert hashlib.md5(Path("gd.osm.pbf").read_bytes()).hexdigest()==Path("md5").read_text().split()[0]
# Local metric axes in metres, WGS84 origin (113.5 E, 22.2 N)
nodes={};blocked=set();ways=[];coords=[];idx={};poi=[];restrictions=[]
def xy(l):
 x,y=l.lon,l.lat
 if 113.06<x<113.69 and 21.93<y<22.43:return (round((x-113.5)*103100),round((y-22.2)*110750))
def name(t):return t.get("name:zh",t.get("name",""))
def place(t,p):
 a=name(t)
 if re.search("珠海渔女|日月贝|珠海大剧院|海滨公园|景山公园|城市阳台|香炉湾|九洲港|海天公园|野狸岛|拱北口岸|情侣南路|珠海站|横琴口岸|唐家湾站|金湾华发商都|斗门区人民政府|珠海博物馆|珠海市图书馆|珠海市政府|珠海市人民政府",a) and len(a)<17:poi.append([a,*p,t.get('amenity',t.get('railway',t.get('highway','')))])
def node(k):
 if k not in idx:idx[k]=len(coords);coords.append(nodes[k])
 return idx[k]
class Data(o.SimpleHandler):
 def node(self,n):
  if not 21.93<n.location.lat<22.43:return
  p=xy(n.location)
  if not p:return
  nodes[n.id]=p;t=n.tags
  if 'name' in t:place(t,p)
  if t.get('bicycle',t.get('access','')) in ('no','private','dismount') or t.get('barrier') in ('wall','fence','border_control','stile','turnstile','block'):blocked.add(n.id)
 def way(self,w):
  if not len(w.nodes) or w.nodes[0].ref not in nodes:return
  t=w.tags;h=t.get('highway','');a=name(t)
  if not h and not a:return
  ids=[n.ref for n in w.nodes]
  if not all(i in nodes for i in ids):return
  if a:place(t,nodes[ids[0]])
  if h not in 'motorway motorway_link trunk trunk_link primary primary_link secondary secondary_link tertiary tertiary_link residential unclassified living_street service cycleway track path footway pedestrian road'.split() or t.get('area')=='yes':return
  b=t.get('bicycle',t.get('vehicle',t.get('access','')))
  explicit=t.get('bicycle') in ('yes','designated','permissive')
  cls=0 if h.startswith(('motorway','trunk')) else 1 if h.startswith(('primary','secondary')) else 2 if h.startswith('tertiary') else 4 if h=='cycleway' or explicit else 5 if h in ('path','footway','pedestrian','service','track') else 3
  # Honour explicit bicycle access on non-motorway national roads only.
  if h in ('trunk','trunk_link') and explicit and t.get('motorroad')!='yes':cls=1
  on=t.get('oneway:bicycle',t.get('oneway','yes' if t.get('junction')=='roundabout' else 'no'))
  direction=1 if on in ('yes','true','1') else -1 if on=='-1' else 2
  if 'oneway:bicycle' not in t and t.get('cycleway','').startswith('opposite'):direction=2
  if cls==0 or b in ('no','private','customers','delivery','dismount','use_sidepath','destination','agricultural','forestry') or t.get('motorroad')=='yes' or (not explicit and (h in ('path','footway','pedestrian','track','primary_link','secondary_link') or t.get('tunnel')=='yes' or t.get('layer','0') not in ('0','') and t.get('bridge')=='yes' and cls==1)) or re.search('口岸|高速|港珠澳|匝道|高架|隧道',a):direction=0
  # Avoid cross-border routing and Macau street grids in the first test.
  if any(-11000<nodes[i][1]<1200 and nodes[i][0]>4700 or 1200<=nodes[i][1]<2050 and 4800<nodes[i][0]<7600 for i in ids):direction=0
  if '横琴大桥' in a or '二线通道' in a or '出岛大厅' in a:print(a,w.id,nodes[ids[0]],nodes[ids[-1]],direction)
  ways.append([a,cls,direction,w.id,[node(i) for i in ids]])
 def relation(self,r):
  if r.tags.get('type')!='restriction' or 'bicycle' in r.tags.get('except',''):return
  k=r.tags.get('restriction:bicycle',r.tags.get('restriction',''))
  m={i.role:i.ref for i in r.members if i.type in ('n','w')}
  if m.get('via') in idx and 'from' in m and 'to' in m and k.startswith(('no_','only_')):restrictions.append([idx[m['via']],m['from'],m['to'],int(k.startswith('only_'))])
Data().apply_file('gd.osm.pbf')
print(len(nodes),len(coords),len(ways),len(restrictions))
json.dump(dict(points=coords,ways=ways,blocked=[idx[i] for i in blocked if i in idx],turns=restrictions),open('roads.json','w'),ensure_ascii=False,separators=(',',':'))
json.dump(poi,open('places.json','w'),ensure_ascii=False)
