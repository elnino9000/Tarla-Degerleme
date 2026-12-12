import urllib.request, urllib.parse, json, time
UA={'User-Agent':'TarlaAnaliz/1.0 (kisisel)'}
LAT,LON=40.2954,27.6522
def get(u,data=None,hdr=None,timeout=60):
    h=dict(UA); h.update(hdr or {})
    r=urllib.request.urlopen(urllib.request.Request(u,data=data,headers=h),timeout=timeout); return r.read()
import math
d=3/111.32; do=3/(111.32*math.cos(LAT*math.pi/180))
ring=[[LON+do*math.cos(i*math.pi/12),LAT+d*math.sin(i*math.pi/12)] for i in range(25)]
geom={'type':'Polygon','coordinates':[ring]}
for coll in ['esa-worldcover','io-lulc-annual-v02']:
  try:
    b=get('https://planetarycomputer.microsoft.com/api/stac/v1/search',data=json.dumps({'collections':[coll],'intersects':geom,'limit':3,'sortby':[{'field':'datetime','direction':'desc'}]}).encode(),hdr={'Content-Type':'application/json'})
    fs=json.loads(b)['features']; print('PC',coll,[f['id'] for f in fs], list(fs[0]['assets'].keys())[:6] if fs else '')
    if fs:
      it=fs[0]['id']; asset='map' if coll=='esa-worldcover' else 'data'
      u=f'https://planetarycomputer.microsoft.com/api/data/v1/item/statistics?collection={coll}&item={it}&assets={asset}&categorical=true'
      t=time.time()
      b=get(u,data=json.dumps({'type':'Feature','properties':{},'geometry':geom}).encode(),hdr={'Content-Type':'application/json'})
      print('PCSTAT',coll,round(time.time()-t,1),b[:700])
  except Exception as e: print('PC',coll,'ERR',str(e)[:200])
try:
  b=get('https://www.meb.gov.tr/baglantilar/okullar/okullar_ajax.php',data=urllib.parse.urlencode({'draw':'1','start':'0','length':'5','il':'10','ilce':'0','search[value]':'Gönen'}).encode(),hdr={'X-Requested-With':'XMLHttpRequest','Content-Type':'application/x-www-form-urlencoded'})
  print('MEB',b[:300])
except Exception as e: print('MEB ERR',e)
b=get(f'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={LAT}&longitude={LON}&localityLanguage=tr')
j=json.loads(b); print('BDC',j.get('city'),j.get('locality'),j.get('principalSubdivision'),[ (a.get('adminLevel'),a.get('name')) for a in j['localityInfo']['administrative']])
print('OE',get('https://api.open-elevation.com/api/v1/lookup?locations=40.29,27.65|40.30,27.66|40.31,27.67')[:200])
print('OMG',get('https://geocoding-api.open-meteo.com/v1/search?name=Misak%C3%A7a&count=5&language=tr&countryCode=TR')[:400])
q='PREFIX wdt: <http://www.wikidata.org/prop/direct/> PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#> PREFIX geof: <http://www.opengis.net/def/function/geosparql/> PREFIX geo: <http://www.opengis.net/ont/geosparql#> SELECT ?i ?l ?k WHERE { ?i wdt:P625 ?k . FILTER(geof:distance(?k, "POINT(%s %s)"^^geo:wktLiteral) < 15) ?i rdfs:label ?l . FILTER(lang(?l)="tr") } LIMIT 6000'%(LON,LAT)
t=time.time(); b=get('https://qlever.cs.uni-freiburg.de/api/wikidata?query='+urllib.parse.quote(q),hdr={'Accept':'application/sparql-results+json'})
j=json.loads(b); print('QL',round(time.time()-t,1),len(j['results']['bindings']),j['results']['bindings'][:1])
