import json, urllib.request, urllib.parse, time, re
def get(u, data=None, t=60):
    r=urllib.request.urlopen(urllib.request.Request(u,data=data,headers={'User-Agent':'TarlaAnaliz/1.0 test'}),timeout=t)
    return r.status, r.read().decode('utf-8','replace')
def dene(ad, f):
    try: print('OK  ',ad,'|',f()[:160].replace('\n',' '))
    except Exception as e: print('HATA',ad,'|',e)
desen='termal|kaplıca|kaplica|ılıca|santral|ocağı|maden|hastane|okulu|market|petrol|tavuk|fabrika|çöp|[çÇ]imento'
q=f'[out:json][timeout:50];nwr[name~"{desen}",i][!highway][!"addr:street"](around:15000,39.2200,34.8500);out tags center qt;'
for h in ['https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter','https://overpass.private.coffee/api/interpreter','https://overpass.osm.jp/api/interpreter']:
    def f(h=h):
        st,b=get(h,urllib.parse.urlencode({'data':q}).encode(),90); j=json.loads(b)
        return f"{len(j['elements'])} kayıt, remark={j.get('remark','')[:60]} örnek={[e['tags'].get('name') for e in j['elements'][:8]]}"
    dene('overpass '+h.split('/')[2], f)
dene('osrm ana', lambda: get('https://router.project-osrm.org/table/v1/driving/34.85,39.22;34.80,39.18?sources=0&annotations=duration,distance')[1])
dene('osrm yedek', lambda: get('https://routing.openstreetmap.de/routed-car/table/v1/driving/34.85,39.22;34.80,39.18?sources=0&annotations=duration,distance')[1])
dene('photon reverse', lambda: get('https://photon.komoot.io/reverse?lat=39.22&lon=34.85&limit=1')[1])
dene('photon arama', lambda: get('https://photon.komoot.io/api/?'+urllib.parse.urlencode({'q':'Hamamorta Kozaklı','limit':3,'bbox':'25.6,35.8,44.9,42.2'}))[1])
dene('openmeteo yükseklik', lambda: get('https://api.open-meteo.com/v1/elevation?latitude=39.22,39.23&longitude=34.85,34.86')[1])
dene('nasa power', lambda: get('https://power.larc.nasa.gov/api/temporal/daily/point?parameters=T2M_MAX,T2M_MIN,PRECTOTCORR,PRECSNOLAND&community=AG&latitude=39.22&longitude=34.85&start=20240101&end=20240105&format=JSON',t=90)[1][-300:])
dene('bing haber', lambda: (lambda b: f"{b.count('<item>')} haber; {re.findall(r'<title>(.*?)</title>',b)[1:3]}; kaynak etiketi={'News:Source' in b}")(get('https://www.bing.com/news/search?q='+urllib.parse.quote('"Kozaklı" termal')+'&format=rss&setlang=tr&cc=TR')[1]))
dene('google karo', lambda: str(get('https://mt1.google.com/vt/lyrs=s&x=1234&y=789&z=11')[0]))
dene('osm fr karo', lambda: str(get('https://a.tile.openstreetmap.fr/hot/11/1234/789.png')[0]))
dene('wikidata', lambda: get('https://www.wikidata.org/wiki/Special:EntityData/Q43.json')[1][:50])
