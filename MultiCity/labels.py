"""Extract offline label anchors from the same OSM PBF as each region's roads."""
import csv, json, sys, osmium as o
from pathlib import Path
from collections import Counter

root=Path(__file__).resolve().parents[1]
app=root/"EdgeRide-iOS/EdgeRide"
regions=[]
for row in csv.reader((root/'MultiCity/maps/cities.csv').open()):
    if not row or row[0].startswith('#'):continue
    ident=row[0]
    if sys.argv[2:] and ident not in sys.argv[2:]:continue
    target=app/'Regions'/ident
    roads=(app if row[-1]=='0' else target)/'roads.json'
    pts=json.loads(roads.read_bytes())['points']
    cells={(x//450,y//450) for x,y in pts}
    regions.append((target,list(map(float,row[2:10])),cells,{}))
    del pts

def priority(t):
    p=t.get('place')
    if p in ('city','town','borough','district'):return 0
    if p in ('suburb','quarter','island') or t.get('aeroway')=='aerodrome':return 1
    if p in ('village','neighbourhood','hamlet','locality'):return 2
    if t.get('railway') in ('station','halt') or t.get('amenity') in ('ferry_terminal','university','bus_station'):return 3
    if t.get('leisure') in ('park','nature_reserve','stadium') or t.get('tourism') in ('museum','attraction','zoo','theme_park') or t.get('natural') in ('peak','beach','bay','water'):return 4
    if t.get('amenity') in ('hospital','college','townhall','library','school') or t.get('shop')=='mall' or t.get('landuse')=='residential':return 5
    if t.get('shop') or t.get('tourism') or t.get('amenity') or t.get('leisure') or t.get('building'):return 6

source=Path(sys.argv[1])
for obj in o.FileProcessor(source,o.osm.NODE|o.osm.WAY).with_locations().with_filter(o.filter.KeyFilter('name','name:zh')):
    t=obj.tags
    name=t.get('name:zh') or t.get('name','')
    if not 2<=len(name)<=24 or t.get('highway'):continue
    rank=priority(t)
    if rank is None:continue
    if obj.is_node():
        lon,lat=obj.location.lon,obj.location.lat
    else:
        coords=[(n.lon,n.lat) for n in obj.nodes if n.location.valid()]
        if not coords:continue
        xs,ys=zip(*coords)
        lon,lat=(min(xs)+max(xs))/2,(min(ys)+max(ys))/2
    for _,(ox,oy,sx,sy,w,s,e,n),cells,labels in regions:
        if not (w<=lon<=e and s<=lat<=n):continue
        x,y=round((lon-ox)*sx),round((lat-oy)*sy)
        if not any((x//450+i,y//450+j) in cells for i in (-1,0,1) for j in (-1,0,1)):continue
        key=(name,x//300,y//300)
        if key not in labels or labels[key]['rank']>rank:
            labels[key]=dict(name=name,x=x,y=y,rank=rank)
for target,_,_,labels in regions:
    if not labels:
        print('No matching places, keeping existing labels for',target.name)
        continue
    target.mkdir(parents=True,exist_ok=True)
    rows=sorted(labels.values(),key=lambda a:(a['rank'],a['name'],a['x'],a['y']))
    (target/'labels.json').write_text(json.dumps(rows,ensure_ascii=False,separators=(',',':')))
    print(target.name,len(rows),Counter(r['rank'] for r in rows))
