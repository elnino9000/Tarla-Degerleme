import json, urllib.request, urllib.parse
q='''[out:json][timeout:60];
way[highway~"^motorway(_link)?$"](around:60000,39.90,28.15)->.acikOtoyol;
node(w.acikOtoyol)[highway=motorway_junction]->.kavsak;
foreach.kavsak->.k(
  .k out qt;
  way(bn.k)[highway=motorway];
  out tags 1;
);'''
for s in ['https://overpass-api.de/api/interpreter','https://overpass.private.coffee/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter']:
    try:
        r=urllib.request.urlopen(urllib.request.Request(s,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz test'}),timeout=90).read()
        j=json.loads(r); el=j['elements']
        print('TAMAM', s, len(el))
        for e in el[:12]: print('OGE', e['type'], e.get('tags',{}).get('name'), e.get('tags',{}).get('ref'))
        break
    except Exception as e: print('HATA', s, str(e)[:200], (r[:300] if 'r' in dir() else ''))
