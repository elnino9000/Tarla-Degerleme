import json, urllib.request, urllib.parse, math, re
def get(u, ua=None, ref=None):
    h={}
    if ua: h['User-Agent']=ua
    if ref: h['Referer']=ref
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers=h),timeout=60); b=r.read(); return r.status, len(b), r.headers.get('Content-Type')
    except urllib.error.HTTPError as e: return e.code, 0, str(e)
    except Exception as e: return 'HATA', 0, str(e)[:100]
P=(37.75,27.36) # Söke Yenidoğan civarı
z=16;n=2**z;col=int((P[1]+180)/360*n);rad=P[0]*math.pi/180;row=int((1-math.log(math.tan(rad)+1/math.cos(rad))/math.pi)/2*n)
for rel in [20512, 9486]:
    u=f'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/{rel}/{z}/{row}/{col}'
    for ua in [None,'flutter_map (com.tarladegerleme.tarla_degerleme)','Dart/3.5 (dart:io)']:
        print('KARO', rel, ua, get(u,ua))
