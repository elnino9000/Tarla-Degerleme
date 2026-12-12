import urllib.request, re
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36'}
h=urllib.request.urlopen(urllib.request.Request('https://www.meb.gov.tr/baglantilar/okullar/index.php',headers=UA),timeout=40).read().decode('utf8','ignore')
h=re.sub(r'\s+',' ',h)
for m in re.finditer('okullar_ajax',h): print('JS|'+h[max(0,m.start()-900):m.start()+500])
for m in re.finditer(r'row\.HOST',h): print('ROW|'+h[max(0,m.start()-700):m.start()+300])
