import urllib.request, re
UA={'User-Agent':'Mozilla/5.0 TarlaAnaliz'}
def get(u):
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=40); return r.status, r.read().decode('utf8','ignore')
    except Exception as e: return str(e)[:80], ''
for u in ['https://www.nufusu.com/ilce/soke_aydin-nufusu','https://www.nufusu.com/mahalle/yenidogan_soke_aydin-nufusu',
          'https://www.nufusu.com/mahalle/soke_yenidogan-mahallesi-nufusu','https://www.nufusu.com/koy/yenidogan_soke_aydin-nufusu',
          'https://www.nufusu.com/ilce/soke_aydin-mahalleleri-nufusu','https://www.nufusu.com/ilce/merkez_bilecik-nufusu']:
    st,h=get(u); print('URL',u,st,len(h))
    if h:
        for m in re.finditer(r'href="([^"]*(mahalle|koy|köy)[^"]*)"',h): print('  LINK',m.group(1)); 
        t=re.sub(r'<[^>]+>',' ',h); t=re.sub(r'\s+',' ',t)
        i=t.find('2025'); print('  METIN',t[max(0,i-200):i+300])
        print('  TABLO', re.findall(r'(20\d\d)\s*</t[dh]>\s*<td[^>]*>\s*([\d.]+)',h)[:6])
