import json, urllib.request, urllib.parse
def get(u,t=40): return urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'TarlaAnaliz/1.0 test'}),timeout=t).read().decode()
for q in ['termal','hastane','taş ocağı','santral','market']:
    try:
        j=json.loads(get('https://photon.komoot.io/api/?'+urllib.parse.urlencode({'q':q,'lat':39.22,'lon':34.85,'limit':30,'location_bias_scale':0.1,'zoom':12})))
        import math
        def km(c): 
            la,lo=c[1],c[0]; return 6371*2*math.asin(math.sqrt(math.sin(math.radians(la-39.22)/2)**2+math.cos(math.radians(39.22))*math.cos(math.radians(la))*math.sin(math.radians(lo-34.85)/2)**2))
        y=[(round(km(f['geometry']['coordinates']),1),f['properties'].get('name'),f['properties'].get('osm_key')+':'+f['properties'].get('osm_value')) for f in j['features']]
        print('PH',q,len(y),[x for x in y if x[0]<=30][:6])
    except Exception as e: print('PHATA',q,e)
for h in ['https://overpass-api.de/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter']:
    try:
        r=urllib.request.urlopen(urllib.request.Request(h,data=urllib.parse.urlencode({'data':'[out:json][timeout:25];node[amenity=hospital](around:20000,39.22,34.85);out qt;'}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=40).read()
        print('OV',h,len(json.loads(r)['elements']))
    except Exception as e: print('OVHATA',h,e)
