import json, urllib.request, urllib.parse, time
desen=open('desen.txt').read()
for ad,lat,lon in [('Kozaklı',39.2200,34.8500),('Biga Değirmencik',40.4349,27.1197)]:
    q=f'[out:json][timeout:50];nwr[name~"{desen}",i][!highway][!"addr:street"][!place][!waterway][!boundary][!natural](around:15000,{lat},{lon});out tags center qt;'
    for h in ['https://overpass-api.de/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass.private.coffee/api/interpreter','https://overpass.kumi.systems/api/interpreter']:
        try:
            r=urllib.request.urlopen(urllib.request.Request(h,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=90).read()
            j=json.loads(r); el=j['elements']
            print('SONUC',ad,h.split('/')[2],len(el),'remark=',j.get('remark','')[:120])
            print('   ',[e['tags'].get('name') for e in el][:40])
            break
        except Exception as e:
            print('HATA',ad,h.split('/')[2],str(e)[:200]); time.sleep(3)
