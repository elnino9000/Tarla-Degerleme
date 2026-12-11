import json, urllib.request, urllib.parse, math, time
UA={'User-Agent':'TarlaAnaliz/1.0 (kisisel test)'}
def get(u, data=None, t=90):
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,data=data,headers=UA),timeout=t); return r.read()
    except Exception as e: return ('HATA %s'%e).encode()
def js(u,data=None):
    b=get(u,data)
    try: return json.loads(b)
    except: print('JSONHATA',u[:80],b[:200]); return None
def ovp(q):
    for s in ['https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter']:
        j=js(s,urllib.parse.urlencode({'data':q}).encode())
        if j and 'elements' in j: return j['elements']
    return []
def km(a,b,c,d):
    R=6371;p=math.pi/180
    return 2*R*math.asin(math.sqrt(math.sin((c-a)*p/2)**2+math.cos(a*p)*math.cos(c*p)*math.sin((d-b)*p/2)**2))
# 1) parsel: TKGM
P=None
try:
    il=js('https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilListe')
    iid=[f for f in il['features'] if 'balıkes' in f['properties']['text'].replace('I','ı').replace('İ','i').lower()][0]['properties']['id']
    ilce=js(f'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilceListe/{iid}')
    cid=[f for f in ilce['features'] if f['properties']['text'].replace('I','ı').replace('İ','i').lower()=='gönen'][0]['properties']['id']
    mh=js(f'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/mahalleListe/{cid}')
    mid=[f for f in mh['features'] if 'çifteçeşme' in f['properties']['text'].replace('I','ı').replace('İ','i').lower()][0]['properties']['id']
    p=js(f'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/parsel/{mid}/0/708')
    cs=p['geometry']['coordinates'][0]
    P=(sum(c[1] for c in cs)/len(cs), sum(c[0] for c in cs)/len(cs))
    print('TKGM parsel', P, p['properties'])
except Exception as e: print('TKGM yok', e)
n=js('https://nominatim.openstreetmap.org/search?format=json&q='+urllib.parse.quote('Çifteçeşmeler, Gönen, Balıkesir'))
print('NOMI', [(x['display_name'],x['lat'],x['lon']) for x in (n or [])][:3])
if P is None and n: P=(float(n[0]['lat']),float(n[0]['lon']))
a=f'{P[0]:.6f},{P[1]:.6f}'
print('NOKTA',a)
# 2) havalimanları
for e in []:
    c=e.get('center',e); t=e['tags']
    print('HAVA', round(km(P[0],P[1],c['lat'],c['lon'])), t.get('name'), {k:v for k,v in t.items() if k in('iata','icao','aerodrome:type','aerodrome','disused','military','passengers','operator','access','wikidata','landuse','note','end_date','opening_hours')})
# 3) koruma alanı
for e in ovp(f'[out:json][timeout:60];nwr[name~"Gönen Çayı Deltası"];out tags;'):
    print('KORUMA', e['tags'])
# 4) sular
for e in ovp(f'[out:json][timeout:60];way[waterway][name~"Tatlı|Gönen"](around:6000,{a});out tags center qt;'):
    c=e['center']; print('SU', round(km(P[0],P[1],c['lat'],c['lon']),1), e['tags'].get('waterway'), e['tags'].get('name'))
# 5) feribot, otobüs, plaj, banka
for e in ovp(f'[out:json][timeout:90];(nwr[name~"İzmir - Gönen|Uçar|Elif Market|Dışbudak"](around:30000,{a});nwr[amenity=bank][name~"Ziraat",i](around:25000,{a}););out tags center qt;'):
    c=e.get('center',e); t=e['tags']
    print('YER', round(km(P[0],P[1],c['lat'],c['lon']),1), c['lat'],c['lon'], t)
# 6) yer merkezi Gönen
for e in ovp(f'[out:json][timeout:60];node[place~"town|city|village"][name~"^(Gönen|Sarıköy|Çifteçeşmeler|Dışbudak|Ulukır)$"](around:40000,{a});out qt;'):
    print('YERLESIM', e['tags'].get('name'), e['tags'].get('place'), round(km(P[0],P[1],e['lat'],e['lon']),1))
# 7) wayback
cfg=js('https://s3-us-west-2.amazonaws.com/config.maptiles.arcgis.com/waybackconfig.json')
import re
sur=[]
for k,v in cfg.items():
    m=re.search(r'(\d{4})-(\d{2})-(\d{2})',v.get('itemTitle',''))
    if m: sur.append((int(k),m.group(0)))
sur.sort(key=lambda x:x[1]); print('WAYBACK sürüm', len(sur), sur[-1])
z=17;nn=2**z;col=int((P[1]+180)/360*nn);rad=P[0]*math.pi/180;row=int((1-math.log(math.tan(rad)+1/math.cos(rad))/math.pi)/2*nn)
for s in [sur[-1][0], sur[len(sur)//3][0]]:
    tm=get(f'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tilemap/{s}/{z}/{row}/{col}')
    print('TILEMAP', s, tm[:200])
    try:
        sel=json.loads(tm).get('select',[s])[0] if json.loads(tm).get('select') else s
    except: sel=s
    for zz in (15,16,17):
        f=2**(zz-z); 
        u=f'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/{sel}/{zz}/{row//(2**(z-zz))}/{col//(2**(z-zz))}'
        b=get(u); print('KARO', sel, zz, len(b), b[:12])
# 8) OSRM kumburnu

for e in ovp(f'[out:json][timeout:60];nwr[natural=beach][name~"Kumburnu"](around:60000,{a});out tags center qt;'):
    c=e.get('center',e)
    for ex in ['', '&exclude=ferry']:
        r=js(f'https://router.project-osrm.org/route/v1/driving/{P[1]},{P[0]};{c["lon"]},{c["lat"]}?overview=false&steps=true{ex}')
        if r and r.get('routes'):
            rt=r['routes'][0]; modes={st['mode'] for l in rt['legs'] for st in l['steps']}
            print('OSRM', ex, round(rt['distance']/1000,1), round(rt['duration']/60), modes)
        else: print('OSRM', ex, r and r.get('code'), r and r.get('message'))
    r=js(f'https://routing.openstreetmap.de/routed-car/route/v1/driving/{P[1]},{P[0]};{c["lon"]},{c["lat"]}?overview=false&steps=true')
    if r and r.get('routes'):
        rt=r['routes'][0]; print('OSMDE', round(rt['distance']/1000,1), round(rt['duration']/60), {st['mode'] for l in rt['legs'] for st in l['steps']})
    break

def dolu(sv):
    for zz,r,c in [(17,row,col),(16,row>>1,col>>1)]:
        b=get(f'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/{sv}/{zz}/{r}/{c}')
        if len(b)<1500: return False
    return True
def kay(sv):
    try:
        j=json.loads(get(f'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tilemap/{sv}/17/{row}/{col}'))
        if j.get('select'): return j['select'][0]
        return sv if j.get('data',[0])[0]==1 else None
    except: return None
tar={k:v for k,v in sur}
for x in list(reversed(sur))[:12]:
    k=kay(x[0]); d=k and dolu(k); print('YENİ aday', x, k, tar.get(k), d)
    if d: break
