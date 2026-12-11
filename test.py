import json, urllib.request, urllib.parse, math
UA={'User-Agent':'TarlaAnaliz/1.0 (kisisel test)'}
def get(u,data=None,t=120):
    try: return urllib.request.urlopen(urllib.request.Request(u,data=data,headers=UA),timeout=t).read()
    except Exception as e: return ('HATA %s'%e).encode()
def js(u,data=None):
    b=get(u,data)
    try: return json.loads(b)
    except: print('JSONHATA',u[:70],b[:150]); return None
def ovp(q):
    for s in ['https://overpass-api.de/api/interpreter','https://overpass.private.coffee/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter']:
        j=js(s,urllib.parse.urlencode({'data':q}).encode())
        if j and 'elements' in j: return j['elements']
    return []
def km(a,b,c,d):
    p=math.pi/180; return 2*6371*math.asin(math.sqrt(math.sin((c-a)*p/2)**2+math.cos(a*p)*math.cos(c*p)*math.sin((d-b)*p/2)**2))
low=lambda x:x.replace('I','ı').replace('İ','i').lower()
if 0:
  il=js('https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilListe')
  iid=[f for f in il['features'] if low(f['properties']['text'])=='aydın'][0]['properties']['id']
  ic=js(f'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilceListe/{iid}')
  cid=[f for f in ic['features'] if low(f['properties']['text'])=='söke'][0]['properties']['id']
  mh=js(f'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/mahalleListe/{cid}')
  mid=[f for f in mh['features'] if 'yenidoğan' in low(f['properties']['text'])][0]['properties']['id']
  p=js(f'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3/api/parsel/{mid}/200/9')
  cs=p['geometry']['coordinates'][0]
  P=(sum(c[1] for c in cs)/len(cs), sum(c[0] for c in cs)/len(cs)); print('PARSEL',P,p['properties'].get('nitelik'),p['properties'].get('alan'))
  a=f'{P[0]:.6f},{P[1]:.6f}'
  # eğim: köşe ve orta yükseklikleri
  pts=[(c[1],c[0]) for c in cs[:: max(1,len(cs)//8)]]+[P]
  for ds in ['srtm30m','eudem25m','aster30m']:
      e=js('https://api.opentopodata.org/v1/'+ds+'?locations='+'|'.join(f'{x:.6f},{y:.6f}' for x,y in pts))
      if e and 'results' in e:
          z=[r['elevation'] for r in e['results']]
          best=0
          for i in range(len(pts)):
              for j in range(i+1,len(pts)):
                  d=km(*pts[i],*pts[j])*1000
                  if d>20 and z[i] is not None and z[j] is not None: best=max(best,abs(z[i]-z[j])/d*100)
          print('EGIM',ds,[round(v) if v else v for v in z],'en dik %',round(best))
P=(37.713285, 27.378769583333334); a=f'{P[0]:.6f},{P[1]:.6f}'
qs=[f'[out:json][timeout:60];nwr[name](around:8000,{a})->.x;(nwr.x[name~"Migros"];nwr.x[name~"American"];nwr.x[name~"Melissa"];nwr.x[name~"Ali Baba"];nwr.x[name~"Savucu"];nwr.x[name~"Eğitim"];);out tags center qt;',
 f'[out:json][timeout:60];(nwr[waterway=dam](around:35000,{a});nwr[water~"reservoir|basin"](around:35000,{a});nwr[landuse=reservoir](around:35000,{a}););out tags center qt;',
 f'[out:json][timeout:60];node[place~"town|city"](around:60000,{a});out qt;',
 f'[out:json][timeout:60];nwr[amenity=hospital](around:12000,{a});out tags center qt;']
for q in qs:
  for e in ovp(q):
    c=e.get('center',e); t=e.get('tags',{})
    d=round(km(P[0],P[1],c['lat'],c['lon']),1) if 'lat' in c else '-'
    print('OGE',e['type'],d,{k:v for k,v in t.items() if k in ('name','amenity','shop','leisure','landuse','water','waterway','place','healthcare','operator:type','craft','office','tourism','cuisine','natural','isced:level','school')})
