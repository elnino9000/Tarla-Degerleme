# Diri fay haritası (GEM Küresel Diri Faylar; Türkiye bölümü EMME / MTA verisi) -> assets/diri_fay.json
import json, os, urllib.request
os.makedirs('assets', exist_ok=True)
out = []
try:
    u = 'https://raw.githubusercontent.com/GEMScienceTools/gem-global-active-faults/master/geojson/gem_active_faults_harmonized.geojson'
    g = json.load(urllib.request.urlopen(u, timeout=180))
    for f in g['features']:
        geo = f['geometry']
        if not geo: continue
        ls = [geo['coordinates']] if geo['type'] == 'LineString' else geo['coordinates']
        for l in ls:
            cur = []
            for p in l:
                lon, lat = p[0], p[1]
                if 35 <= lat <= 43 and 25 <= lon <= 45.5: cur += [round(lon, 3), round(lat, 3)]
                elif cur:
                    if len(cur) >= 4: out.append(cur)
                    cur = []
            if len(cur) >= 4: out.append(cur)
except Exception as e:
    print('fay alinamadi', e)
json.dump(out, open('assets/diri_fay.json', 'w'), separators=(',', ':'))
print('fay parcasi', len(out))
