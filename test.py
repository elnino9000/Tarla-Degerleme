import json, urllib.request, urllib.parse
q='[out:json][timeout:50];\n'
for t in ['nwr[tourism~"^(hotel|motel|guest_house|hostel|apartment|chalet|camp_site|caravan_site)$"]','nwr[landuse=industrial]','nwr[man_made=works]','nwr[landuse=quarry]','nwr[power=generator]["generator:source"=wind]','nwr[power=plant]["plant:source"=solar]','nwr[landuse=greenhouse_horticulture]']:
    q+=t+'(around:10000,41.10,37.25);out count;\n'
for s in ['https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter','https://maps.mail.ru/osm/tools/overpass/api/interpreter','https://overpass.private.coffee/api/interpreter']:
    try:
        r=urllib.request.urlopen(urllib.request.Request(s,data=urllib.parse.urlencode({'data':q}).encode(),headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=90)
        print('OP',s,r.read()[:900])
    except Exception as e: print('OP',s,'ERR',str(e)[:200])
