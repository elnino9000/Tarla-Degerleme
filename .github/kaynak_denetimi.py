# KAYNAK DENETİMİ (CLAUDE.md 29. madde): uygulamanın kullandığı her kaynak ve yedeği gerçek istekle denenir.
# Bir bilgi grubunda çalışan kaynak sayısı 2'nin altına düşerse çalışma başarısız olur (GitHub e-postayla bildirir).
# Resmi tek kaynaklar (Tapu Kadastro, MEB, Türk Patent, Bakanlık) raporlanır; yedekleri olamayacağı için sayılmaz.
import urllib.request, urllib.parse, json, time, sys, math
UA = {'User-Agent': 'TarlaAnaliz/1.0 (kaynak denetimi)'}
LAT, LON = 40.2954, 27.6522  # Musakça / Bandırma (kırsal parsel)
def iste(u, data=None, hdr=None, timeout=45):
    h = dict(UA); h.update(hdr or {})
    if isinstance(data, dict): data = urllib.parse.urlencode(data).encode()
    return urllib.request.urlopen(urllib.request.Request(u, data=data, headers=h), timeout=timeout).read()
J = lambda b: json.loads(b)
gruplar = {}
def dene(grup, ad, f, tek=False):
    t = time.time()
    try:
        ok = bool(f())
        durum = 'çalışıyor' if ok else 'BOZUK CEVAP'
    except Exception as e:
        ok, durum = False, 'YANIT YOK: ' + str(e)[:90]
    gruplar.setdefault(grup, {'tek': tek, 'sonuc': []})['sonuc'].append((ad, ok))
    print(f'{"OK " if ok else "XX "} {grup:28s} {ad:34s} {round(time.time()-t,1):5}s  {durum}')
oq = '[out:json][timeout:25];way(around:1000,%s,%s)[highway];out count;' % (LAT, LON)
for s in ['https://overpass.openstreetmap.fr/api/interpreter', 'https://overpass-api.de/api/interpreter',
          'https://maps.mail.ru/osm/tools/overpass/api/interpreter', 'https://overpass.kumi.systems/api/interpreter',
          'https://overpass.private.coffee/api/interpreter']:
    dene('Harita (Overpass)', s.split('/')[2], lambda s=s: int(J(iste(s, {'data': oq}))['elements'][0]['tags']['total']) > 0)
# Harita sunucuları hepsi düşerse uygulama aynı OpenStreetMap verisini OpenFreeMap vektör karolarından okur (yedek)
dene('Harita (Overpass)', 'OpenFreeMap karoları (yedek)', lambda: 'tiles' in J(iste('https://tiles.openfreemap.org/planet')))
# overpass-api.de GitHub sunucularının adresini kalıcı engelliyor (telefondan çalışır): burada sayılmaz, not düşülür
try:
    if b'banned' in iste('https://overpass-api.de/api/status', timeout=15):
        print('NOT overpass-api.de bu denetim sunucusunu (GitHub) engelliyor; telefonlardan çalışır, burada sayılamadı.')
except Exception:
    pass
dene('Adres (koordinattan)', 'Nominatim', lambda: 'address' in J(iste(f'https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=14&lat={LAT}&lon={LON}')))
dene('Adres (koordinattan)', 'Photon', lambda: len(J(iste('https://photon.komoot.io/reverse?lat=40.3519&lon=27.9706&limit=1'))['features']) > 0)
dene('Adres (koordinattan)', 'BigDataCloud', lambda: len(J(iste(f'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={LAT}&longitude={LON}&localityLanguage=tr'))['localityInfo']['administrative']) > 2)
dene('Adres (adla arama)', 'Nominatim', lambda: len(J(iste('https://nominatim.openstreetmap.org/search?format=jsonv2&countrycodes=tr&q=' + urllib.parse.quote('Gönen, Balıkesir')))) > 0)
dene('Adres (adla arama)', 'Photon', lambda: len(J(iste('https://photon.komoot.io/api/?limit=2&q=' + urllib.parse.quote('Gönen Balıkesir')))['features']) > 0)
dene('Adres (adla arama)', 'Open-Meteo yer adı', lambda: len(J(iste('https://geocoding-api.open-meteo.com/v1/search?count=3&language=tr&countryCode=TR&name=' + urllib.parse.quote('Gönen'))).get('results', [])) > 0)
dene('Yükseklik', 'Open-Meteo', lambda: J(iste(f'https://api.open-meteo.com/v1/elevation?latitude={LAT}&longitude={LON}'))['elevation'][0] is not None)
dene('Yükseklik', 'OpenTopoData EU-DEM', lambda: J(iste(f'https://api.opentopodata.org/v1/eudem25m?locations={LAT},{LON}'))['results'][0]['elevation'] is not None)
dene('Yükseklik', 'OpenTopoData SRTM', lambda: J(iste(f'https://api.opentopodata.org/v1/srtm30m?locations={LAT},{LON}'))['results'][0]['elevation'] is not None)
dene('Yükseklik', 'Open-Elevation', lambda: J(iste(f'https://api.open-elevation.com/api/v1/lookup?locations={LAT},{LON}'))['results'][0]['elevation'] is not None)
dene('Yol süresi', 'OSRM (project-osrm)', lambda: J(iste(f'https://router.project-osrm.org/table/v1/driving/{LON},{LAT};27.97,40.35?sources=0'))['code'] == 'Ok')
dene('Yol süresi', 'OSRM (openstreetmap.de)', lambda: J(iste(f'https://routing.openstreetmap.de/routed-car/table/v1/driving/{LON},{LAT};27.97,40.35?sources=0'))['code'] == 'Ok')
vq = json.dumps({'sources': [{'lat': LAT, 'lon': LON}], 'targets': [{'lat': 40.35, 'lon': 27.97}], 'costing': 'auto'})
dene('Yol süresi', 'Valhalla', lambda: J(iste('https://valhalla1.openstreetmap.de/sources_to_targets?json=' + urllib.parse.quote(vq)))['sources_to_targets'][0][0]['time'] > 0)
wq = 'SELECT ?i WHERE { SERVICE wikibase:around { ?i wdt:P625 ?k . bd:serviceParam wikibase:center "Point(%s %s)"^^geo:wktLiteral . bd:serviceParam wikibase:radius "5" . } } LIMIT 3' % (LON, LAT)
for ad, u in [('WDQS', 'https://query.wikidata.org/sparql'), ('WDQS ana', 'https://query-main.wikidata.org/sparql')]:
    dene('Wikidata (yakındaki yerler)', ad, lambda u=u: 'results' in J(iste(u + '?format=json&query=' + urllib.parse.quote(wq), hdr={'Accept': 'application/sparql-results+json'})))
qq = 'PREFIX wdt: <http://www.wikidata.org/prop/direct/> PREFIX geof: <http://www.opengis.net/def/function/geosparql/> PREFIX geo: <http://www.opengis.net/ont/geosparql#> SELECT ?i WHERE { ?i wdt:P625 ?k . FILTER(geof:distance(?k, "POINT(%s %s)"^^geo:wktLiteral) < 5) } LIMIT 3' % (LON, LAT)
dene('Wikidata (yakındaki yerler)', 'QLever', lambda: len(J(iste('https://qlever.cs.uni-freiburg.de/api/wikidata?query=' + urllib.parse.quote(qq), hdr={'Accept': 'application/sparql-results+json'}))['results']['bindings']) > 0)
dene('Wikidata (yakındaki yerler)', 'Vikipedi konum araması', lambda: len(J(iste(f'https://tr.wikipedia.org/w/api.php?action=query&list=geosearch&format=json&gslimit=50&gsradius=10000&gscoord={LAT}|{LON}'))['query']['geosearch']) > 0)
dene('Wikidata (ad / kayıt)', 'Wikidata arayüzü', lambda: len(J(iste('https://www.wikidata.org/w/api.php?action=wbsearchentities&language=tr&format=json&search=' + urllib.parse.quote('Gönen')))['search']) > 0)
dene('Wikidata (ad / kayıt)', 'QLever', lambda: len(J(iste('https://qlever.cs.uni-freiburg.de/api/wikidata?query=' + urllib.parse.quote(qq), hdr={'Accept': 'application/sparql-results+json'}))['results']['bindings']) > 0)
d = 3 / 111.32; do = 3 / (111.32 * math.cos(LAT * math.pi / 180))
halka = [[LON + do * math.cos(i * math.pi / 12), LAT + d * math.sin(i * math.pi / 12)] for i in range(25)]
dene('Arazi örtüsü', 'Esri', lambda: 'histograms' in J(iste('https://ic.imagery1.arcgis.com/arcgis/rest/services/Sentinel2_10m_LandCover/ImageServer/computeHistograms', {'f': 'json', 'geometry': json.dumps({'rings': [halka], 'spatialReference': {'wkid': 4326}}), 'geometryType': 'esriGeometryPolygon', 'pixelSize': json.dumps({'x': 30, 'y': 30, 'spatialReference': {'wkid': 3857}})})))
def pc():
    g = {'type': 'Polygon', 'coordinates': [halka]}
    f = J(iste('https://planetarycomputer.microsoft.com/api/stac/v1/search', json.dumps({'collections': ['io-lulc-annual-v02'], 'intersects': g, 'limit': 1}).encode(), {'Content-Type': 'application/json'}))['features']
    s = J(iste('https://planetarycomputer.microsoft.com/api/data/v1/item/statistics?collection=io-lulc-annual-v02&item=%s&assets=data&categorical=true' % f[0]['id'], json.dumps({'type': 'Feature', 'properties': {}, 'geometry': g}).encode(), {'Content-Type': 'application/json'}))
    return len(list(s['properties']['statistics'].values())[0]['histogram'][0]) > 0
dene('Arazi örtüsü', 'Planetary Computer', pc)
dene('Uydu fotoğrafı', 'Esri', lambda: iste('https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/12/1536/2362')[:2] == b'\xff\xd8')
dene('Uydu fotoğrafı', 'Google', lambda: len(iste('https://mt1.google.com/vt/lyrs=s&x=2362&y=1536&z=12')) > 1000)
dene('Gece ışığı', 'NASA GIBS Suomi NPP', lambda: len(iste('https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_%s_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/%s/GoogleMapsCompatible_Level8/8/98/148.png' % ('SNPP', '2013-06-15'))) > 8000)
dene('Gece ışığı', 'NASA GIBS NOAA-20', lambda: len(iste('https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_%s_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/%s/GoogleMapsCompatible_Level8/8/98/148.png' % ('NOAA20', '2019-06-15'))) > 8000)
dene('Binalar', 'Overture buildings', lambda: iste('https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com/tiles/2026-11-18.0/buildings.pmtiles', hdr={'Range': 'bytes=0-126'})[:7] == b'PMTiles', tek=True)
dene('Harita görüntüsü', 'OpenStreetMap', lambda: iste('https://tile.openstreetmap.org/12/2362/1536.png')[:4] == b'\x89PNG')
dene('Harita görüntüsü', 'OSM Fransa (HOT)', lambda: iste('https://a.tile.openstreetmap.fr/hot/12/2362/1536.png')[:4] == b'\x89PNG')
dene('Nüfus', 'TÜİK (nufusune)', lambda: b'Band' in iste('https://www.nufusune.com/bandirma-ilce-nufusu-balikesir'))
dene('Nüfus', 'nufusu.com', lambda: 'nüfusu'.encode() in iste('https://www.nufusu.com/ilce/bandirma_balikesir-nufusu'))
def wdnufus():
    i = J(iste('https://www.wikidata.org/w/api.php?action=wbsearchentities&language=tr&format=json&search=' + urllib.parse.quote('Bandırma')))['search'][0]['id']
    return 'P1082' in iste('https://www.wikidata.org/wiki/Special:EntityData/%s.json' % i).decode()
dene('Nüfus', 'Wikidata kaydı', wdnufus)
dene('İklim', 'Open-Meteo arşiv', lambda: 'daily' in J(iste(f'https://archive-api.open-meteo.com/v1/archive?latitude={LAT}&longitude={LON}&start_date=2024-01-01&end_date=2024-01-03&daily=temperature_2m_max')))
dene('İklim', 'NASA POWER', lambda: 'properties' in J(iste(f'https://power.larc.nasa.gov/api/temporal/daily/point?parameters=T2M_MAX&community=AG&longitude={LON}&latitude={LAT}&start=20240101&end=20240103&format=JSON')))
dene('Haberler', 'Google Haberler', lambda: b'<item>' in iste('https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q=G%C3%B6nen'))
dene('Haberler', 'Bing Haberler', lambda: b'<item>' in iste('https://www.bing.com/news/search?q=G%C3%B6nen&format=rss&setlang=tr&cc=TR'))
dene('Vikipedi', 'Türkçe Vikipedi', lambda: 'query' in J(iste('https://tr.wikipedia.org/w/api.php?action=query&list=search&format=json&srsearch=G%C3%B6nen')), tek=True)
dene('Hizmet doğrulama (Overture)', 'Overture STAC', lambda: 'links' in J(iste('https://stac.overturemaps.org/catalog.json')), tek=True)
dene('Resmi: Tapu Kadastro', 'cbsapi', lambda: len(J(iste('https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/idariYapi/ilListe'))['features']) > 0, tek=True)
dene('Resmi: Tapu Kadastro', 'cbsservis', lambda: len(J(iste('https://cbsservis.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilListe'))['features']) > 0, tek=True)
dene('Resmi: Türk Patent', 'ci.turkpatent', lambda: len(iste('https://ci.turkpatent.gov.tr/veri-tabani')) > 1000, tek=True)
print()
eksik = []
for g, v in gruplar.items():
    calisan = sum(1 for _, ok in v['sonuc'] if ok)
    if not v['tek'] and calisan < 2:
        eksik.append(f'{g}: {calisan} çalışan kaynak ({", ".join(a for a, ok in v["sonuc"] if ok) or "hiçbiri"})')
if eksik:
    print('YEDEĞİ KALMAYAN BİLGİLER:'); [print('  - ' + e) for e in eksik]; sys.exit(1)
print('Bütün bilgilerde en az iki kaynak çalışıyor.')
