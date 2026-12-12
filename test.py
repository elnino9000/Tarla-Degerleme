import urllib.request, json, math
LAT,LON=40.2954,27.6522
d=3/111.32; do=3/(111.32*math.cos(LAT*math.pi/180))
ring=[[LON+do*math.cos(i*math.pi/12),LAT+d*math.sin(i*math.pi/12)] for i in range(25)]
geom={'type':'Polygon','coordinates':[ring]}
H={'User-Agent':'TarlaAnaliz/1.0','Content-Type':'application/json'}
for it in ['35T-2023','35T-2017']:
  u=f'https://planetarycomputer.microsoft.com/api/data/v1/item/statistics?collection=io-lulc-annual-v02&item={it}&assets=data&categorical=true'
  b=urllib.request.urlopen(urllib.request.Request(u,data=json.dumps({'type':'Feature','properties':{},'geometry':geom}).encode(),headers=H),timeout=60).read()
  j=json.loads(b); print('ST',it,json.dumps(j['properties'])[:900])
b=urllib.request.urlopen(urllib.request.Request('https://planetarycomputer.microsoft.com/api/stac/v1/search',data=json.dumps({'collections':['io-lulc-annual-v02'],'intersects':geom,'limit':20}).encode(),headers=H),timeout=60).read()
print('IDS',[f['id'] for f in json.loads(b)['features']])
