import json, urllib.request, urllib.parse, math, re, email.utils
def ov(q):
    for h in ['https://overpass-api.de/api/interpreter','https://overpass.private.coffee/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter']:
        try: return json.loads(urllib.request.urlopen(urllib.request.Request(h,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=90).read())['elements']
        except Exception as e: print('OVHATA',h,e)
    return []
for ad,lat,lon in [('Ayvalik Kucukkoy',39.2953,26.6589),('Anamur Ormanci',36.0940,32.8470),('Sevketiye',40.3890,26.8300),('Degirmencik',40.4349,27.1197)]:
    a=f'{lat},{lon}'
    el=ov(f'[out:json][timeout:60];(way[landuse~"^(orchard|vineyard|plant_nursery|greenhouse_horticulture)$"](around:3000,{a});way[landuse=farmland][crop](around:3000,{a});way[landuse=farmland][produce](around:3000,{a}););out tags geom qt;')
    kx=111320*math.cos(lat*math.pi/180); al={}
    for e in el:
        g=e.get('geometry',[])
        if len(g)<4: continue
        s=sum(g[i]['lon']*kx*g[i+1]['lat']*110574-g[i+1]['lon']*kx*g[i]['lat']*110574 for i in range(len(g)-1))
        t=e.get('tags',{}); k=t.get('trees') or t.get('produce') or t.get('crop') or ('vineyard' if t.get('landuse')=='vineyard' else t.get('landuse')+'(türsüz)')
        al[k]=al.get(k,0)+abs(s)/2
    top=sum(al.values())
    print('==',ad,len(el),'alan',round(top/1000),'dönüm', sorted(((k,round(v*100/top)) for k,v in al.items()),key=lambda x:-x[1])[:8] if top else '')
    pl=ov(f'[out:json][timeout:30];node[place~"^(village|hamlet|neighbourhood|suburb|quarter|town)$"][name](around:10000,{a});out qt;')
    print('  YAKIN',len(pl),[p['tags']['name'] for p in pl][:12])
def rss(q):
    try: x=urllib.request.urlopen(urllib.request.Request('https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q='+urllib.parse.quote(q),headers={'User-Agent':'x'}),timeout=30).read().decode()
    except Exception as e: return []
    return [re.sub(r' - [^-]+$','',re.search(r'<title>([\s\S]*?)</title>',it).group(1)) for it in re.findall(r'<item>([\s\S]*?)</item>',x)]
yat=re.compile(r'yatırım|proje|temel(i)? at|temeli atıl|ihale|(^|\s)çed|kurulacak|kuruluyor|kurulması|yapılacak|yapılıyor|yapımı|inşa|açılacak|açıldı|açılış|hizmete gir|faaliyete|planlan|müjde|ruhsat|tesis|fabrika|üretime başla|kapasite artı')
def k(s): return s.replace('I','ı').replace('İ','i').lower()
for name in ['Kemer','Çeşmealtı','Gümüşçay','Karabiga']:
    hs=rss(f'"{name}" Biga (yatırım OR proje OR tesis OR kurulacak OR yapılacak OR ihale OR ÇED)')
    m=[h for h in hs if yat.search(k(h)) and re.search(k(name)+r'\s?(köy|mahalle|belde)|biga|çanakkale',k(h))]
    print('YATIRIM',name,len(hs),len(m)); [print('   ',h[:110]) for h in m[:4]]
fre=re.compile(r'((?:[a-zçğıöşüâîû0-9.]+\s+){1,4}?)(festival\w*|şenli\w*|panayır\w*|kermes\w*)')
for name,ilce in [('Kırkpınar','Edirne'),('Kozak','Bergama'),('Adatepe','Ayvacık')]:
    hs=rss(f'"{name}" (festivali OR şenliği OR şenlikleri OR panayırı)')
    for h in hs[:6]:
        mm=fre.search(k(h)); print('FEST',name,'|',h[:80],'=>',mm.group(0) if mm else None)
