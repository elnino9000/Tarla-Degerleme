import json, urllib.request, urllib.parse
for q in ['termal Kozaklı','kaplıca Kozaklı','otel Kozaklı','Kozaklı hotel']:
    try:
        r=json.loads(urllib.request.urlopen(urllib.request.Request('https://nominatim.openstreetmap.org/search?'+urllib.parse.urlencode({'q':q,'format':'json','limit':40,'countrycodes':'tr'}),headers={'User-Agent':'TarlaAnaliz/1.0 test'}),timeout=60).read())
        print('Q',q,len(r))
        for x in r: print('   ',x['class'],x['type'],'|',x['display_name'][:110])
    except Exception as e: print('HATA',q,e)
