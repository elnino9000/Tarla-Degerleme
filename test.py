import urllib.request, urllib.parse, json, time, re
UA={'User-Agent':'TarlaAnaliz/1.0 (kisisel)'}
LAT,LON=40.2954,27.6522
def t(ad,u,data=None,hdr=None,check=None,timeout=40):
    t0=time.time()
    try:
        h=dict(UA); h.update(hdr or {})
        req=urllib.request.Request(u,data=(urllib.parse.urlencode(data).encode() if isinstance(data,dict) else data),headers=h)
        r=urllib.request.urlopen(req,timeout=timeout); b=r.read()
        ok = check(b) if check else True
        print('K', 'OK ' if ok else 'BAD', ad, round(time.time()-t0,1), len(b), b[:140].replace(b'\n',b' '))
    except Exception as e: print('K','ERR',ad,round(time.time()-t0,1),str(e)[:120])
J=lambda f:(lambda b:f(json.loads(b)))
# adres
t('nominatim-reverse',f'https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=14&accept-language=tr&lat={LAT}&lon={LON}',check=J(lambda j:'address' in j))
t('nominatim-search','https://nominatim.openstreetmap.org/search?format=jsonv2&q='+urllib.parse.quote('Gönen, Balıkesir'),check=J(lambda j:len(j)>0))
t('photon-reverse',f'https://photon.komoot.io/reverse?lat={LAT}&lon={LON}&limit=1',check=J(lambda j:len(j['features'])>0))
t('photon-search','https://photon.komoot.io/api/?q='+urllib.parse.quote('Gönen Balıkesir')+'&limit=2',check=J(lambda j:len(j['features'])>0))
t('bigdatacloud-reverse',f'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={LAT}&longitude={LON}&localityLanguage=tr',check=J(lambda j:'localityInfo' in j))
t('openmeteo-geocode','https://geocoding-api.open-meteo.com/v1/search?name=G%C3%B6nen&count=5&language=tr&countryCode=TR',check=J(lambda j:len(j.get('results',[]))>0))
# yükseklik
t('openmeteo-elev',f'https://api.open-meteo.com/v1/elevation?latitude={LAT}&longitude={LON}',check=J(lambda j:j['elevation'][0] is not None))
t('opentopodata-eudem',f'https://api.opentopodata.org/v1/eudem25m?locations={LAT},{LON}',check=J(lambda j:j['results'][0]['elevation'] is not None))
t('opentopodata-srtm',f'https://api.opentopodata.org/v1/srtm30m?locations={LAT},{LON}',check=J(lambda j:j['results'][0]['elevation'] is not None))
t('open-elevation',f'https://api.open-elevation.com/api/v1/lookup?locations={LAT},{LON}',check=J(lambda j:j['results'][0]['elevation'] is not None))
t('terrarium-tile','https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/2362/1536.png',check=lambda b:b[:4]==b'\x89PNG')
# yol tarifi
t('osrm-project',f'https://router.project-osrm.org/route/v1/driving/{LON},{LAT};27.97,40.35?overview=false',check=J(lambda j:j['code']=='Ok'))
t('osrm-osmde',f'https://routing.openstreetmap.de/routed-car/route/v1/driving/{LON},{LAT};27.97,40.35?overview=false',check=J(lambda j:j['code']=='Ok'))
t('valhalla-osmde','https://valhalla1.openstreetmap.de/route?json='+urllib.parse.quote(json.dumps({'locations':[{'lat':LAT,'lon':LON},{'lat':40.35,'lon':27.97}],'costing':'auto'})),check=J(lambda j:'trip' in j))
t('valhalla-matrix','https://valhalla1.openstreetmap.de/sources_to_targets?json='+urllib.parse.quote(json.dumps({'sources':[{'lat':LAT,'lon':LON}],'targets':[{'lat':40.35,'lon':27.97},{'lat':40.1,'lon':27.6}],'costing':'auto'})),check=J(lambda j:'sources_to_targets' in j))
# wikidata
q='SELECT ?i ?l WHERE { SERVICE wikibase:around { ?i wdt:P625 ?c. bd:serviceParam wikibase:center "Point(%s %s)"^^geo:wktLiteral. bd:serviceParam wikibase:radius "5". } ?i rdfs:label ?l FILTER(lang(?l)="tr") } LIMIT 5'%(LON,LAT)
for ad,u in [('wdqs','https://query.wikidata.org/sparql'),('wdqs-main','https://query-main.wikidata.org/sparql')]:
    t(ad,u+'?format=json&query='+urllib.parse.quote(q),hdr={'Accept':'application/sparql-results+json'},check=J(lambda j:'results' in j))
q2='PREFIX wdt: <http://www.wikidata.org/prop/direct/> PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#> PREFIX geof: <http://www.opengis.net/def/function/geosparql/> PREFIX geo: <http://www.opengis.net/ont/geosparql#> SELECT ?i ?l WHERE { ?i wdt:P625 ?c . ?i rdfs:label ?l . FILTER(lang(?l)="tr") FILTER(geof:distance(?c, "POINT(%s %s)"^^geo:wktLiteral) < 5) } LIMIT 5'%(LON,LAT)
t('qlever-wikidata','https://qlever.cs.uni-freiburg.de/api/wikidata?query='+urllib.parse.quote(q2),hdr={'Accept':'application/sparql-results+json'},check=J(lambda j:'results' in j),timeout=60)
t('wikidata-api','https://www.wikidata.org/w/api.php?action=wbsearchentities&search=G%C3%B6nen&language=tr&format=json',check=J(lambda j:len(j['search'])>0))
t('trwiki-api','https://tr.wikipedia.org/w/api.php?action=query&list=search&srsearch=G%C3%B6nen&format=json',check=J(lambda j:'query' in j))
# arazi örtüsü
t('esri-lulc','https://ic.imagery1.arcgis.com/arcgis/rest/services/Sentinel2_10m_LandCover/ImageServer?f=json',check=J(lambda j:'name' in j))
bb='%s,%s,%s,%s'%(LAT-0.03,LON-0.04,LAT+0.03,LON+0.04)
t('terrascope-worldcover','https://services.terrascope.be/wms/v2?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap&LAYERS=WORLDCOVER_2021_MAP&STYLES=&CRS=EPSG:4326&BBOX='+bb+'&WIDTH=60&HEIGHT=60&FORMAT=image/png',check=lambda b:b[:4]==b'\x89PNG')
t('terrascope-caps','https://services.terrascope.be/wms/v2?SERVICE=WMS&REQUEST=GetCapabilities',check=lambda b:b'WORLDCOVER' in b)
# uydu / harita karoları
t('esri-world-imagery','https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/12/1536/2362',check=lambda b:b[:2]==b'\xff\xd8')
t('google-sat','https://mt1.google.com/vt/lyrs=s&x=2362&y=1536&z=12',check=lambda b:len(b)>1000)
t('wayback-config','https://s3-us-west-2.amazonaws.com/config.maptiles.arcgis.com/waybackconfig.json',check=J(lambda j:len(j)>10))
t('openfreemap','https://tiles.openfreemap.org/planet',check=J(lambda j:'tiles' in j))
t('versatiles','https://tiles.versatiles.org/tiles/osm/tiles.json',check=J(lambda j:'tiles' in j))
t('osm-tile','https://tile.openstreetmap.org/12/2362/1536.png',check=lambda b:b[:4]==b'\x89PNG')
t('osmfr-hot','https://a.tile.openstreetmap.fr/hot/12/2362/1536.png',check=lambda b:b[:4]==b'\x89PNG')
t('overture-stac','https://stac.overturemaps.org/catalog.json',check=J(lambda j:'links' in j))
# nüfus
t('nufusune','https://www.nufusune.com/bandirma-ilce-nufusu-balikesir',check=lambda b:b'169' in b)
t('nufusu.com','https://www.nufusu.com/ilce/bandirma_balikesir-nufusu',check=lambda b:b'nüfusu'.encode() in b or b'n\xc3\xbcfus' in b)
t('tuik-biruni','https://biruni.tuik.gov.tr/medas/?kn=95&locale=tr')
# iklim
t('openmeteo-archive',f'https://archive-api.open-meteo.com/v1/archive?latitude={LAT}&longitude={LON}&start_date=2024-01-01&end_date=2024-01-05&daily=temperature_2m_max',check=J(lambda j:'daily' in j))
t('nasa-power',f'https://power.larc.nasa.gov/api/temporal/daily/point?parameters=T2M_MAX&community=AG&longitude={LON}&latitude={LAT}&start=20240101&end=20240105&format=JSON',check=J(lambda j:'properties' in j))
t('meteostat-free',f'https://meteostat.p.rapidapi.com/x')
# haberler
t('google-news','https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q=G%C3%B6nen',check=lambda b:b'<item>' in b)
t('bing-news','https://www.bing.com/news/search?q=G%C3%B6nen&format=rss&setlang=tr&cc=TR',check=lambda b:b'<item>' in b)
t('yandex-news-rss','https://news.yandex.com.tr/yandsearch?text=G%C3%B6nen&rpt=nnews2&grhow=clutop&numdoc=10&format=rss')
# resmi
t('tkgm-parselsorgu','https://parselsorgu.tkgm.gov.tr/')
t('tkgm-cbsapi','https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/idariYapi/ilListe',check=J(lambda j:len(j)>0))
t('tkgm-cbsservis','https://cbsservis.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilListe',check=J(lambda j:len(j)>0))
t('meb','https://www.meb.gov.tr/baglantilar/okullar/okullar_ajax.php',data={'draw':'1','start':'0','length':'5','il':'10','ilce':'0','search[value]':'Gönen'},check=J(lambda j:'data' in j))
t('turkpatent','https://ci.turkpatent.gov.tr/veri-tabani')
