import json, urllib.request, urllib.parse, math, time
UA={'User-Agent':'TarlaAnaliz/1.0 (kisisel test)'}
def js(u):
    try: return json.loads(urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=60).read())
    except Exception as e: print('HATA',u[:60],e); return None
def km(a,b,c,d):
    p=math.pi/180; return 2*6371*math.asin(math.sqrt(math.sin((c-a)*p/2)**2+math.cos(a*p)*math.cos(c*p)*math.sin((d-b)*p/2)**2))
P=(37.713285, 27.378769583333334)
for q in ['Migros Söke','Savucu Sağlık Ocağı','American Culture Söke','Melissa Akvaryum Söke','Ali Baba Çöpşiş Söke','Söke Devlet Hastanesi']:
    r=js('https://photon.komoot.io/api/?limit=4&lat=37.71&lon=27.38&q='+urllib.parse.quote(q))
    for f in (r or {}).get('features',[]):
        c=f['geometry']['coordinates']; pr=f['properties']
        print('PHOTON',q,'|',pr.get('name'),pr.get('osm_key'),pr.get('osm_value'),round(km(P[0],P[1],c[1],c[0]),1))
    time.sleep(1)
    r=js('https://nominatim.openstreetmap.org/search?format=json&limit=3&q='+urllib.parse.quote(q))
    for f in r or []:
        print('NOMI',q,'|',f.get('display_name')[:70],f.get('class'),f.get('type'),round(km(P[0],P[1],float(f['lat']),float(f['lon'])),1))
    time.sleep(1.2)
