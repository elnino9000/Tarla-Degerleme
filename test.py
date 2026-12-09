import urllib.request, urllib.parse, re, json
def get(u, n=3000, data=None):
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,data=data,headers={'User-Agent':'Mozilla/5.0'}),timeout=60)
        b=r.read().decode('utf-8','replace'); return b
    except Exception as e: return 'HATA '+str(e)
cap=get('https://tucbs-public-api.csb.gov.tr/csb_cdp_cb_wms?request=GetCapabilities&service=WMS&version=1.3.0')
print('CAPLEN',len(cap))
names=re.findall(r'<Layer[^>]*queryable="1"[^>]*>\s*<Name>([^<]+)</Name>\s*<Title>([^<]*)</Title>',cap)
print('QUERYABLE',names[:80])
print('ALLNAMES',re.findall(r'<Name>([^<]+)</Name>',cap)[:120])
print('FORMATS',re.findall(r'<GetFeatureInfo>[\s\S]*?</GetFeatureInfo>',cap)[:1])
lay=','.join(n for n,_ in names) or 'x'
for lat,lon in [(40.4349,27.1197),(40.3900,26.8300),(40.0420,26.4100)]:
    d=0.0005
    q=dict(service='WMS',version='1.3.0',request='GetFeatureInfo',layers=lay,query_layers=lay,crs='EPSG:4326',bbox=f'{lat-d},{lon-d},{lat+d},{lon+d}',width=101,height=101,i=50,j=50,info_format='application/json',feature_count=20,styles='')
    print('GFI',lat,lon,get('https://tucbs-public-api.csb.gov.tr/csb_cdp_cb_wms?'+urllib.parse.urlencode(q))[:2500])
    q['info_format']='text/plain'
    print('GFItxt',get('https://tucbs-public-api.csb.gov.tr/csb_cdp_cb_wms?'+urllib.parse.urlencode(q))[:1500])
root=get('https://tucbs-public-api.csb.gov.tr/')
print('ROOT',root[:800])
for u in ['https://eced-duyuru.csb.gov.tr/eced-prod/duyurular.xhtml','https://eced.csb.gov.tr/jsp/ek1/58777']:
    t=get(u)
    print('URL',u,len(t)); print(re.sub(r'\s+',' ',re.sub(r'<[^>]+>',' ',t))[:2500])
