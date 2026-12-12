import urllib.request, urllib.parse, re, json, http.cookiejar
cj=http.cookiejar.CookieJar(); op=urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36','X-Requested-With':'XMLHttpRequest','Referer':'https://www.meb.gov.tr/baglantilar/okullar/index.php','Origin':'https://www.meb.gov.tr'}
op.open(urllib.request.Request('https://www.meb.gov.tr/baglantilar/okullar/index.php',headers=UA),timeout=40).read()
print('COOK|',[c.name for c in cj])
def post(d, cookie=True):
    data=urllib.parse.urlencode(d).encode()
    try:
        o = op if cookie else urllib.request.build_opener()
        return o.open(urllib.request.Request('https://www.meb.gov.tr/baglantilar/okullar/okullar_ajax.php',data=data,headers={**UA,'Content-Type':'application/x-www-form-urlencoded; charset=UTF-8'}),timeout=40).read().decode('utf8','ignore')
    except urllib.error.HTTPError as e: return 'HATA %s %s'%(e.code, e.read()[:300])
def dt(q, il, ilce=0):
    d={'draw':'1','start':'0','length':'10','search[value]':q,'search[regex]':'false','order[0][column]':'0','order[0][dir]':'asc','il':il,'ilce':ilce}
    for i in range(3):
        d.update({f'columns[{i}][data]':'OKUL_ADI',f'columns[{i}][name]':'',f'columns[{i}][searchable]':'true',f'columns[{i}][orderable]':'true',f'columns[{i}][search][value]':'',f'columns[{i}][search][regex]':'false'})
    return d
for il,q in [('52','Fatih Meydan'),('9','Akçakonak'),('52','')]:
    print('Q|',il,q,'|',post(dt(q,il))[:600])
print('NOCOOK|', post(dt('Fatih Meydan','52'), cookie=False)[:300])
