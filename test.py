import urllib.request, urllib.parse
q='[out:json][timeout:10];node(40.43,27.11,40.44,27.12);out 1;'
for h in ['https://overpass-api.de/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass.private.coffee/api/interpreter','https://overpass.kumi.systems/api/interpreter']:
    try:
        r=urllib.request.urlopen(urllib.request.Request(h,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=40)
        b=r.read().decode('utf-8','replace'); print('KUCUK',h.split('/')[2],r.status,b[:160].replace('\n',' '))
    except Exception as e:
        try: b=e.read().decode('utf-8','replace')[:200]
        except Exception: b=''
        print('KHATA',h.split('/')[2],str(e)[:100],b.replace('\n',' '))
for h in ['https://overpass-api.de/api/status','https://overpass.kumi.systems/api/status']:
    try: print('DURUM',h,urllib.request.urlopen(h,timeout=20).read().decode()[:300].replace('\n',' | '))
    except Exception as e: print('DHATA',h,e)
