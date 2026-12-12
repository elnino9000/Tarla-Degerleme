import urllib.request, urllib.parse, time
qs={'tr_place':'[out:json][timeout:25];node(around:3000,40.2954,27.6522)[place];out tags;',
    'tr_roads':'[out:json][timeout:25];way(around:1000,40.2954,27.6522)[highway];out count;',
    'fr_place':'[out:json][timeout:25];node(around:3000,48.8566,2.3522)[place];out count;'}
for s in ['https://overpass.openstreetmap.fr/api/interpreter','https://overpass.kumi.systems/api/interpreter','https://overpass.private.coffee/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass.osm.ch/api/interpreter','https://overpass.atownsend.org.uk/api/interpreter']:
  for n,q in qs.items():
    t=time.time()
    try:
        r=urllib.request.urlopen(urllib.request.Request(s,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=40)
        b=r.read(); import re
        print('OP',s,n,r.status,round(time.time()-t,1),len(b),re.findall(rb'"(?:name|total)": "[^"]*"',b)[:4])
    except Exception as e: print('OP',s,n,'ERR',round(time.time()-t,1),str(e)[:100])
