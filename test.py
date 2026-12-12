import urllib.request, urllib.parse, time
q='[out:json][timeout:20];node(around:2000,40.35,27.85)[place];out tags 3;'
for s in ['https://overpass-api.de/api/interpreter','https://lz4.overpass-api.de/api/interpreter','https://z.overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass.private.coffee/api/interpreter','https://overpass.osm.jp/api/interpreter','https://overpass.openstreetmap.ru/api/interpreter','https://overpass.nchc.org.tw/api/interpreter','https://overpass.openstreetmap.fr/api/interpreter']:
    t=time.time()
    try:
        r=urllib.request.urlopen(urllib.request.Request(s,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=40)
        b=r.read(); print('OP',s,r.status,round(time.time()-t,1),b[:120].replace(b'\n',b' '))
    except Exception as e: print('OP',s,'ERR',round(time.time()-t,1),str(e)[:120])
    try:
        r=urllib.request.urlopen(s.replace('interpreter','status'),timeout=15); print('ST',s,r.read()[:300].replace(b'\n',b' | '))
    except Exception as e: print('ST',s,'ERR',str(e)[:80])
