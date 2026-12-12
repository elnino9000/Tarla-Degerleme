import urllib.request, urllib.parse, re, json
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36','X-Requested-With':'XMLHttpRequest','Referer':'https://www.meb.gov.tr/baglantilar/okullar/index.php'}
h=urllib.request.urlopen(urllib.request.Request('https://www.meb.gov.tr/baglantilar/okullar/index.php',headers=UA),timeout=40).read().decode('utf8','ignore')
h2=re.sub(r'\s+',' ',h)
print('OPT|', re.findall(r'<option[^>]*value="([^"]*)"[^>]*>([^<]*)<',h2)[:12])
print('ATTR|', re.findall(r'id="icerik-listesi"[^>]*',h2)[:2])
def post(d):
    data=urllib.parse.urlencode(d).encode()
    try:
        r=urllib.request.urlopen(urllib.request.Request('https://www.meb.gov.tr/baglantilar/okullar/okullar_ajax.php',data=data,headers=UA),timeout=40).read().decode('utf8','ignore')
        return r
    except Exception as e: return 'HATA '+str(e)
for il,q in [('52','Fatih Meydan'),('52','Fatih Meydan Ortaokulu'),('ORDU','Fatih Meydan'),('9','Akçakonak'),('09','Akçakonak')]:
    r=post({'draw':1,'start':0,'length':10,'search[value]':q,'search[regex]':'false','il':il,'ilce':0,'order[0][column]':0,'order[0][dir]':'asc','columns[0][data]':'OKUL_ADI'})
    print('Q|',il,q,'|',r[:500])
