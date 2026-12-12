import urllib.request, urllib.parse, re, json
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36','X-Requested-With':'XMLHttpRequest','Referer':'https://www.meb.gov.tr/baglantilar/okullar/index.php'}
def get(u,data=None):
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,data=data,headers=UA),timeout=40); return r.status, r.read().decode('utf8','ignore')
    except Exception as e: return str(e)[:100], ''
st,h=get('https://www.meb.gov.tr/baglantilar/okullar/index.php')
for m in re.finditer('okullar_ajax',h):
    print('JS', h[max(0,m.start()-1200):m.start()+600].replace('\n',' ').replace('\t',' '))
    print('-----')
for m in re.finditer(r'ILKODU|ilkodu|il_kodu', h):
    print('IL', h[max(0,m.start()-200):m.start()+200].replace('\n',' '))
