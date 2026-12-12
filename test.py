import urllib.request, re
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36'}
def get(u):
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=40); return r.status, r.read().decode('utf8','ignore')
    except Exception as e: return str(e)[:100], ''
st,h=get('https://www.meb.gov.tr/baglantilar/okullar/index.php?ILKODU=52&ILCEKODU=13')
print('MEB',st,len(h))
for m in set(re.findall(r'["\']([^"\']*\.(?:php|json|aspx)[^"\']*)["\']',h)): print('  UC',m)
i=h.find('ILKODU'); print('  JS', h[i-500:i+800].replace('\n',' ')[:1500])
for u in ['https://www.eczaneler.gen.tr/eczaneler/ordu-unye','https://www.eczaneler.gen.tr/eczaneler/balikesir-gonen']:
    st,h=get(u); print('ECZ',u,st,len(h)); t=re.sub(r'<[^>]+>',' ',h); t=re.sub(r'\s+',' ',t)
    print('  ', re.findall(r'[A-ZÇĞİÖŞÜ][\wçğıöşüÇĞİÖŞÜ ]{2,30} ECZANESİ|[A-ZÇĞİÖŞÜ][a-zçğıöşü]+ Eczanesi',t)[:15])
