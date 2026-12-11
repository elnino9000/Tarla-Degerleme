import json, urllib.request, urllib.parse
UA={'User-Agent':'TarlaAnaliz/1.0 test'}
def get(u):
    return json.load(urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=60))
q='''SELECT ?d ?dl ?pl WHERE { ?d wdt:P31 ?c . VALUES ?c { wd:Q1147395 wd:Q48242 } ?d wdt:P17 wd:Q43 .
 ?d rdfs:label ?dl FILTER(lang(?dl)="tr") OPTIONAL { ?d wdt:P131 ?p . ?p wdt:P31 wd:Q48252 . ?p rdfs:label ?pl FILTER(lang(?pl)="tr") } }'''
# önce Babadağ ilçesinin sınıfını bul
s=get('https://www.wikidata.org/w/api.php?action=wbsearchentities&search=Babada%C4%9F&language=tr&format=json&limit=10')
for e in s['search']:
    d=get(f"https://www.wikidata.org/w/api.php?action=wbgetentities&ids={e['id']}&props=claims|descriptions&languages=tr&format=json")['entities'][e['id']]
    print(e['id'], d.get('descriptions',{}).get('tr',{}).get('value'), [c['mainsnak']['datavalue']['value']['id'] for c in d['claims'].get('P31',[])])
for cls in ['Q1147395','Q48242','Q15974307','Q47168']:
    qq=f'SELECT (COUNT(?d) AS ?n) WHERE {{ ?d wdt:P31 wd:{cls} . ?d wdt:P17 wd:Q43 }}'
    r=get('https://query.wikidata.org/sparql?format=json&query='+urllib.parse.quote(qq))
    print(cls, r['results']['bindings'][0]['n']['value'])
