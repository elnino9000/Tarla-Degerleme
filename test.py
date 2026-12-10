import urllib.parse
import urllib.request,json
def g(u):
    r=urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=30); return r.status,r.read().decode()
for q in ['Söğüt','Bandırma','Bilecik','Biga','Manyas','Osmaneli']:
    try:
        s,b=g('https://ci.turkpatent.gov.tr/api/public/signs?q='+urllib.parse.quote(q)+'&page=0&size=100')
        j=json.loads(b); it=j.get('items') or []
        print(q,s,'adet',len(it), list(j.keys())[:8])
        for e in it[:8]:
            print('   ',e.get('name'),'|',(e.get('city') or {}).get('name'),'|',(e.get('district') or {}).get('name'),'|',e.get('registered'),(e.get('status') or {}).get('name'))
    except Exception as ex: print(q,'HATA',ex)
