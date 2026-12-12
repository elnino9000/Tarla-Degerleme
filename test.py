import json, urllib.request, urllib.parse, time
UA={'User-Agent':'TarlaAnaliz/1.0'}
def get(u, data=None, t=40):
    try:
        req=urllib.request.Request(u, data=urllib.parse.urlencode(data).encode() if data else None, headers=UA)
        with urllib.request.urlopen(req, timeout=t) as r: return r.status, r.read()
    except Exception as e: return 'ERR', str(e)[:200].encode()
pts={'alanya':(36.56,32.03),'urgup':(38.63,34.91),'rize':(41.02,40.52),'soke':(37.70,27.40),'konya':(37.95,32.6)}
def ring(lat,lon,km=3):
    import math
    dl=km/111.32; do=km/(111.32*math.cos(lat*math.pi/180))
    return [[lon+do*math.cos(i*math.pi/24), lat+dl*math.sin(i*math.pi/24)] for i in range(49)]
# CORINE candidates
for base in ['https://land.discomap.eea.europa.eu/arcgis/rest/services/Land/CLC_accounting_layer_2018/ImageServer',
             'https://image.discomap.eea.europa.eu/arcgis/rest/services/Corine/CLC2018_WM/MapServer',
             'https://land.discomap.eea.europa.eu/arcgis/rest/services/Land/CLC2018_WM/MapServer']:
    s,b=get(base+'?f=json'); print('INFO',base,s,b[:300])
for n,(la,lo) in pts.items():
    s,b=get('https://land.discomap.eea.europa.eu/arcgis/rest/services/Land/CLC_accounting_layer_2018/ImageServer/computeHistograms',
        {'f':'json','geometry':json.dumps({'rings':[ring(la,lo)],'spatialReference':{'wkid':4326}}),'geometryType':'esriGeometryPolygon',
         'pixelSize':json.dumps({'x':100,'y':100,'spatialReference':{'wkid':3035}})})
    try:
        c=json.loads(b)['histograms'][0]; mn=c['min']; cnt=c['counts']
        nz={round(mn+i*(c['max']-c['min'])/c['size']):v for i,v in enumerate(cnt) if v}
        print('CLC',n,c['size'],c['min'],c['max'],nz)
    except Exception as e: print('CLC',n,s,b[:300])
    s,b=get('https://land.discomap.eea.europa.eu/arcgis/rest/services/Land/CLC_accounting_layer_2018/ImageServer/identify?f=json&geometryType=esriGeometryPoint&geometry=%s,%s&sr=4326'%(lo,la))
    print('IDENT',n,s,b[:250])
# Esri series years
s,b=get('https://ic.imagery1.arcgis.com/arcgis/rest/services/Sentinel2_10m_LandCover/ImageServer/query?where=1%3D1&outFields=Year&returnGeometry=false&returnDistinctValues=true&f=json')
print('ESRI years',s,b[:400])
# Open-Meteo elevation 100 pts
la,lo=pts['urgup']
lats=[la+(i//10-4.5)*0.006 for i in range(100)]; lons=[lo+(i%10-4.5)*0.0076 for i in range(100)]
s,b=get('https://api.open-meteo.com/v1/elevation?latitude=%s&longitude=%s'%(','.join('%.5f'%x for x in lats),','.join('%.5f'%x for x in lons)))
print('ELEV',s,b[:200])
# GEM faults
s,b=get('https://raw.githubusercontent.com/GEMScienceTools/gem-global-active-faults/master/geojson/gem_active_faults_harmonized.geojson',t=120)
print('GEM',s,len(b))
if s==200:
    j=json.loads(b); tr=[f for f in j['features'] if any(25<p[0]<45 and 35.5<p[1]<42.5 for p in (f['geometry']['coordinates'] if f['geometry']['type']=='LineString' else f['geometry']['coordinates'][0]))]
    print('GEM TR',len(tr), json.dumps(tr[0]['properties'])[:600] if tr else '')
    from collections import Counter; print(Counter(f['properties'].get('catalog_name') for f in tr).most_common(8))
# TUCBS list
for u in ['https://tucbs-public-api.csb.gov.tr/','https://tucbs-public-api.csb.gov.tr/csb_cdp_amd_wms?service=WMS&request=GetCapabilities']:
    s,b=get(u); print('TUCBS',u,s,len(b) if isinstance(b,bytes) else b, b[:200])
s,b=get('https://tucbs-public-api.csb.gov.tr/csb_cdp_amd_wms?service=WMS&request=GetCapabilities')
import re; print('LAYERS', re.findall(rb'<Name>([^<]+)</Name>', b)[:60] if isinstance(b,bytes) else '')
