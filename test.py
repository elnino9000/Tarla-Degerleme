import json, urllib.request, urllib.parse
q='''[out:json][timeout:60];(
nwr[natural=hot_spring](around:30000,39.2200,34.8500);
nwr[amenity=public_bath](around:30000,39.2200,34.8500);
nwr[tourism~"^(hotel|motel|guest_house|apartment|resort)$"][name~"termal|kaplıca|kaplica|ılıca|ilıca|thermal",i](around:30000,39.2200,34.8500);
nwr[leisure~"^(spa|resort|water_park|swimming_pool)$"][name~"termal|kaplıca|kaplica|ılıca|ilıca|thermal",i](around:30000,39.2200,34.8500);
);out tags center qt;'''
import time
for h in ['https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter','https://overpass-api.de/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass.private.coffee/api/interpreter']:
    try:
        el=json.loads(urllib.request.urlopen(urllib.request.Request(h,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=90).read())['elements']
        print('SONUC',h,len(el))
        if not el: continue
        for e in el[:25]: print('  ',{k:v for k,v in e['tags'].items() if k in('name','tourism','leisure','amenity','natural')})
        break
    except Exception as e: print('HATA',h,e); time.sleep(5)

q2='[out:json][timeout:60];nwr[tourism~"^(hotel|motel)$"](around:15000,39.2200,34.8500);out tags qt;'
for h in ['https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter']:
    try:
        el=json.loads(urllib.request.urlopen(urllib.request.Request(h,data=urllib.parse.urlencode({'data':q2}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=90).read())['elements']
        print('OTEL',h,len(el),[e['tags'].get('name') for e in el][:30]); break
    except Exception as e: print('HATA2',h,e)
