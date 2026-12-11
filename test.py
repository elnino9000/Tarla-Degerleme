import json, urllib.request, urllib.parse, time
UA={'User-Agent':'TarlaAnaliz/1.0 (kisisel test)'}
def sp(q):
    return json.load(urllib.request.urlopen(urllib.request.Request('https://query.wikidata.org/sparql?format=json&query='+urllib.parse.quote(q),headers=UA),timeout=120))['results']['bindings']
for cls in ['Q1147395','Q48242','Q15974307']:
    try:
        r=sp(f'SELECT (COUNT(DISTINCT ?d) AS ?n) WHERE {{ ?d wdt:P31 wd:{cls} . }}')
        print(cls, r[0]['n']['value'])
    except Exception as e: print(cls,'hata',e)
    time.sleep(2)
r=sp('''SELECT ?d ?dl ?pl WHERE { ?d wdt:P31 wd:Q1147395 . ?d rdfs:label ?dl FILTER(lang(?dl)="tr")
 OPTIONAL { ?d wdt:P131 ?p . ?p wdt:P31 wd:Q48252 . ?p rdfs:label ?pl FILTER(lang(?pl)="tr") } }''')
print('SATIR', len(r))
out=sorted({(x.get('pl',{}).get('value',''), x['dl']['value']) for x in r})
open('ilceler.txt','w').write('\n'.join(f'{a}|{b}' for a,b in out))
print('LISTE|'+'#'.join(sorted({b for a,b in out})))
