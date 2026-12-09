import urllib.request, urllib.parse, re, json
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36','Accept-Language':'tr-TR,tr;q=0.9'}
def get(u,t=40):
    r=urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=t); return r.status, r.read().decode('utf-8','replace')
def dene(ad,f):
    try: print('OK  ',ad,'|',str(f())[:300].replace('\n',' '))
    except Exception as e: print('HATA',ad,'|',e)
dene('nufusune liste', lambda: (lambda b: (len(b), re.findall(r'(\d+-[a-z0-9-]*?-degirmencik-(?:koy|mahallesi)-nufusu)',b)[:2]))(get('https://www.nufusune.com/biga-mahalleleri-koyleri-canakkale')[1]))
def koy():
    b=get('https://www.nufusune.com/biga-mahalleleri-koyleri-canakkale')[1]
    m=re.search(r'(\d+-[a-z0-9-]*?-degirmencik-(?:koy|mahallesi)-nufusu)',b)
    h=get('https://www.nufusune.com/'+m.group(1))[1]
    rows=re.findall(r'role="row"',h)
    cells=re.findall(r'role="cell"[^>]*>\s*([^<]{1,20})<',h)
    return len(rows), cells[:16]
dene('nufusune köy sayfası', koy)
dene('nufusune ilçe', lambda: (lambda h:(len(re.findall(r'role="row"',h)), re.findall(r'role="cell"[^>]*>\s*([^<]{1,20})<',h)[:8]))(get('https://www.nufusune.com/biga-ilce-nufusu-canakkale')[1]))
dene('türk patent', lambda: (lambda j:(j.get('totalElements', j.get('total')), [ (e.get('name'), (e.get('city') or {}).get('name'), (e.get('district') or {}).get('name'), e.get('registered'), (e.get('status') or {}).get('name')) for e in j.get('items',[])[:5]]))(json.loads(get('https://ci.turkpatent.gov.tr/api/public/signs?q=Biga&page=0&size=100')[1])))
dene('vikipedi ara', lambda: [e['title'] for e in json.loads(get('https://tr.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=6&srsearch='+urllib.parse.quote('değirmencik biga'))[1])['query']['search']])
dene('wayback', lambda: len(json.loads(get('https://s3-us-west-2.amazonaws.com/config.maptiles.arcgis.com/waybackconfig.json')[1])))
dene('esri arazi', lambda: get('https://ic.imagery1.arcgis.com/arcgis/rest/services/Sentinel2_10m_LandCover/ImageServer/query?where=1%3D1&outFields=Year&returnGeometry=false&orderByFields=Year+DESC&resultRecordCount=1&f=json')[1])
dene('open-meteo arşiv', lambda: get('https://archive-api.open-meteo.com/v1/archive?latitude=40.43&longitude=27.12&start_date=2024-01-01&end_date=2024-01-03&daily=temperature_2m_max,snowfall_sum&timezone=Europe%2FIstanbul')[1])
dene('google haber', lambda: get('https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q='+urllib.parse.quote('"Değirmencik" Biga'))[1].count('<item>'))
dene('wikidata sparql', lambda: get('https://query.wikidata.org/sparql?format=json&query='+urllib.parse.quote('SELECT ?item WHERE { ?item rdfs:label "Değirmencik"@tr . ?item wdt:P17 wd:Q43 } LIMIT 3'))[1][:200])
dene('csb duyuru', lambda: get('https://canakkale.csb.gov.tr/duyurular?page=1',t=25)[1].count('-duyuru-'))
dene('tkgm', lambda: get('https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/idariYapi/ilListe',t=25)[1][:100])
