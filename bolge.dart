// Bölge: parselin bulunduğu yeri tanıtan ölçümler (kullanıcı isteği, Aralık 2026).
// Her satır bir ölçüme ya da kayda dayanır; ürün / bölge adı koda yazılmaz, veriden okunur.
//  - Arazi şekli: yükseklik ızgarası (2 km yarıçap), sabit eşiklerle (ova / engebeli / dağlık ...).
//  - Manzara: yükseklik kesitiyle parselden deniz / göl görünüyor mu (arazi engeli).
//  - Arazi örtüsü ve değişim: uydu arazi örtüsü haritası (10 m, yıllık; 2017 ve en güncel yıl).
//  - Bahçe ve bağlar (5 km), geçim göstergeleri (10 km): OpenStreetMap kayıtları.
// Bakı (yamacın yönü) ve diri fay yazılmaz (kullanıcı isteği).

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' show LatLng;

import 'analiz.dart';
import 'koy_ozeti.dart';
import 'yedek.dart';

class Bolge {
  static const _ua = {'User-Agent': 'TarlaAnaliz/1.0 (Android)'};
  static const _arazi10m = 'https://ic.imagery1.arcgis.com/arcgis/rest/services/Sentinel2_10m_LandCover/ImageServer';
  // uydu haritasının sınıfları (su hesaba girmez)
  static const araziSinif = {
    5: 'Tarla',
    2: 'Ağaçlık (orman, zeytinlik, meyve bahçesi)',
    11: 'Çayır, mera, çalılık',
    7: 'Yerleşim ve yollar',
    8: 'Kayalık, çıplak toprak',
    4: 'Sulak alan, saz',
    9: 'Kar, buz',
  };
  static const _sinifKisa = {
    5: 'tarım ağırlıklı',
    2: 'ağaçlık / ormanlık',
    11: 'mera ve çalılık',
    7: 'yerleşim içinde',
    8: 'kayalık / çıplak',
    4: 'sulak alan',
    9: 'karlı',
  };

  static double _km(double a1, double o1, double a2, double o2) {
    const r = 6371.0;
    final dA = (a2 - a1) * math.pi / 180, dO = (o2 - o1) * math.pi / 180;
    final h = math.pow(math.sin(dA / 2), 2) +
        math.cos(a1 * math.pi / 180) * math.cos(a2 * math.pi / 180) * math.pow(math.sin(dO / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Bölge ölçümleri (her parça ayrı; gelmeyen parça yazılmaz). [golDeniz] gelince manzara da hesaplanır.
  static Future<Map<String, dynamic>> ozet(double lat, double lon, Future<Map<String, dynamic>?> golDeniz) async {
    final s = <String, dynamic>{};
    Future<void> parca(String ad, Future<Object?> Function() f) async {
      try {
        final v = await f().timeout(const Duration(minutes: 3));
        if (v != null) s[ad] = v;
      } catch (_) {}
    }

    // bahçeler ve sayımlar tek harita sorusunda (sunucu sırası beklenmesin)
    final fHarita = _haritaSorgu(lat, lon);
    fHarita.then((_) {}, onError: (Object _) {});
    await Future.wait([
      parca('sekil', () => _sekil(lat, lon)),
      parca('ortu', () => _ortu(lat, lon)),
      parca('urunler', () async => _urunler(lat, await fHarita)),
      parca('gecim', () async => _gecim(await fHarita)),
      parca('manzara', () async => _manzara(lat, lon, await golDeniz)),
    ]);
    final b = baslik(s);
    if (b != null) s['baslik'] = b;
    return s;
  }

  // ------------------------------------------------ yükseklik
  static Future<List<double?>> _yukseklik(List<LatLng> ll) async {
    try {
      final z = <double?>[];
      for (var i = 0; i < ll.length; i += 100) {
        final p = ll.sublist(i, math.min(i + 100, ll.length));
        final r = await http
            .get(Uri.parse('https://api.open-meteo.com/v1/elevation'
                '?latitude=${p.map((e) => e.latitude.toStringAsFixed(5)).join(',')}'
                '&longitude=${p.map((e) => e.longitude.toStringAsFixed(5)).join(',')}'))
            .timeout(const Duration(seconds: 25));
        if (r.statusCode != 200) throw Exception('${r.statusCode}');
        z.addAll(((jsonDecode(r.body) as Map)['elevation'] as List).map((e) => (e as num?)?.toDouble()));
      }
      return z;
    } catch (_) {
      return (await Analiz.yukseklikler(ll, null)).$1; // yedek: OpenTopoData
    }
  }

  /// Bölge ölçümlerinin yarıçapı (kullanıcı isteği, Aralık 2026): parsel ortada, her yöne 2 km'lik daire.
  static const yaricap = 2.0;

  /// 2 km çevrenin yükseklik ızgarası: rakım aralığı (kabartı) sabit eşiklerle adlandırılır.
  static Future<Map<String, dynamic>?> _sekil(double lat, double lon) async {
    const r = yaricap;
    final dA = r / 111.32, dO = r / (111.32 * math.cos(lat * math.pi / 180));
    final ll = <LatLng>[LatLng(lat, lon)];
    for (var j = 0; j < 11; j++) {
      for (var i = 0; i < 11; i++) {
        final x = (i - 5) / 5, y = (j - 5) / 5;
        if (x * x + y * y > 1.0001 || (i == 5 && j == 5)) continue;
        ll.add(LatLng(lat + y * dA, lon + x * dO));
      }
    }
    final z = await _yukseklik(ll);
    final z0 = z.isNotEmpty ? z.first : null;
    final cevre = [for (final v in z.skip(1)) if (v != null) v];
    if (z0 == null || cevre.length < 50) return null;
    return {...sekilAdi(z0, cevre), 'r': yaricap};
  }

  /// Sabit eşikler (sınavda da denetlenir).
  static Map<String, dynamic> sekilAdi(double z0, List<double> cevre) {
    final mn = cevre.reduce(math.min), mx = cevre.reduce(math.max);
    final k = mx - mn;
    String tur;
    if (k < 40) {
      tur = 'Ova / düzlük';
    } else if (k < 150) {
      tur = 'Hafif engebeli';
    } else if (k < 350) {
      tur = 'Tepelik, engebeli';
    } else if (k < 700) {
      tur = 'Dağlık';
    } else {
      tur = 'Sarp dağlık';
    }
    if (k < 150 && mn >= 900) tur = 'Yüksek ova / plato';
    // parselin çevresine göre yeri: ızgaradaki noktaların kaçından yüksek
    final alcak = cevre.where((v) => v < z0).length / cevre.length;
    String? yer;
    if (k >= 40) {
      if (alcak >= 0.8) {
        yer = 'çevresine göre yüksekte (sırt / tepe)';
      } else if (alcak <= 0.2) {
        yer = 'çevresine göre alçakta (vadi / ova tabanı)';
      } else if (k >= 150) {
        yer = 'yamaçta';
      }
    }
    return {'tur': tur, 'min': mn.round(), 'max': mx.round(), 'parsel': z0.round(), if (yer != null) 'yer': yer};
  }

  // ------------------------------------------------ manzara: parselden deniz / göl görünüyor mu
  static Future<List<Map<String, dynamic>>?> _manzara(double lat, double lon, Map<String, dynamic>? gd) async {
    if (gd == null) return null;
    final hedefler = <(String, double, double, bool)>[]; // ad, lat, lon, deniz mi
    final dn = gd['denizNokta'];
    final dKm = (gd['denizKm'] as num?)?.toDouble();
    if (dn is List && dn.length == 2 && dKm != null && dKm <= 25 && gd['denizYaklasik'] != true) {
      hedefler.add(('Deniz', (dn[0] as num).toDouble(), (dn[1] as num).toDouble(), true));
    }
    final goller = [
      for (final g in (gd['goller'] as List? ?? const []))
        if (g is Map &&
            g['lat'] != null &&
            '${g['tur']}' != 'Nehir / çay' &&
            ((g['km'] as num?) ?? 99) <= 15 &&
            !'${g['ad']}'.startsWith('#'))
          g
    ]..sort((a, b) => (a['km'] as num).compareTo(b['km'] as num));
    if (goller.isNotEmpty) {
      final g = goller.first;
      hedefler.add(('${g['ad']}', (g['lat'] as num).toDouble(), (g['lon'] as num).toDouble(), false));
    }
    if (hedefler.isEmpty) return null;
    final sonuc = <Map<String, dynamic>>[];
    for (final h in hedefler) {
      const n = 90;
      // deniz: hedef kıyının 3 km ötesi (yüksekten bakınca kıyıdaki alçak tepenin üstünden açık deniz görünür)
      final d0 = _km(lat, lon, h.$2, h.$3) * 1000;
      final uzat = h.$4 && d0 > 0 ? (d0 + 3000) / d0 : 1.0;
      final ta = lat + (h.$2 - lat) * uzat, to = lon + (h.$3 - lon) * uzat;
      final ll = [for (var i = 0; i <= n; i++) LatLng(lat + (ta - lat) * i / n, lon + (to - lon) * i / n)];
      final z = await _yukseklik(ll);
      if (z.length != ll.length || z.first == null) continue;
      final d = d0 * uzat;
      final zt = h.$4 ? 0.0 : z.last;
      if (zt == null) continue;
      if (gorunur(z.first! + 2, [for (final v in z.sublist(1, n - 2)) v], zt, d)) {
        sonuc.add({'ad': h.$1, 'deniz': h.$4});
      }
    }
    return sonuc;
  }

  /// Görüş çizgisi: aradaki her noktanın görüş açısı hedefinkinden küçükse arazi engeli yoktur
  /// (yer eğriliği ve kırılma payı hesaba katılır). [ara] hedefe eşit aralıklı kesit noktalarıdır.
  static bool gorunur(double z0, List<double?> ara, double zt, double d) {
    double dus(double x) => x * x / (2 * 6371000) * 0.87;
    final n = ara.length + 3; // ara[i] = i+1. adım; hedef n. adım
    final hedefAci = (zt - dus(d) - z0) / d;
    for (var i = 0; i < ara.length; i++) {
      final v = ara[i];
      if (v == null) return false;
      final x = d * (i + 1) / n;
      if ((v - dus(x) - z0) / x >= hedefAci) return false;
    }
    return true;
  }

  // ------------------------------------------------ arazi örtüsü (2 km) ve 2017'den bu yana değişim
  /// Arazi örtüsü: Esri uydu arazi haritası → yedeği Microsoft Planetary Computer'daki aynı veri (Impact Observatory
  /// 10 m yıllık arazi örtüsü, aynı sınıf numaraları). Biri yanıt vermezse diğerine kendiliğinden geçilir.
  static Future<Map<String, dynamic>?> _ortu(double lat, double lon) => Yedek.sirayla<Map<String, dynamic>?>([
        ('Esri arazi örtüsü', () => _ortuEsri(lat, lon)),
        ('Planetary Computer arazi örtüsü', () => _ortuPc(lat, lon)),
      ], sure: const Duration(seconds: 100), gecerli: (m) => m != null);

  static List<List<double>> _halka(double lat, double lon) {
    const r = yaricap;
    final dLat = r / 111.32, dLon = r / (111.32 * math.cos(lat * math.pi / 180));
    return [
      for (var i = 0; i <= 48; i++) [lon + dLon * math.cos(i * math.pi / 24), lat + dLat * math.sin(i * math.pi / 24)]
    ];
  }

  static Map<String, double> _oran(Map<int, int> m) {
    final t = m.values.fold<int>(0, (a, b) => a + b);
    return {for (final e in m.entries) '${e.key}': e.value / t};
  }

  static Future<Map<String, dynamic>?> _ortuPc(double lat, double lon) async {
    final m = await ortuPcHalka([_halka(lat, lon)]);
    return m == null ? null : {...m, 'r': yaricap};
  }

  /// Planetary Computer'dan verilen alanın (halkalar, [boylam, enlem]) en güncel ve ilk yıl sınıf oranları.
  static Future<Map<String, dynamic>?> ortuPcHalka(List<List<List<double>>> halkalar) async {
    const pc = 'https://planetarycomputer.microsoft.com/api';
    const h = {..._ua, 'Content-Type': 'application/json'};
    final geom = {'type': 'Polygon', 'coordinates': halkalar};
    final r = await http
        .post(Uri.parse('$pc/stac/v1/search'),
            headers: h, body: jsonEncode({'collections': ['io-lulc-annual-v02'], 'intersects': geom, 'limit': 100}))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('Planetary Computer arama ${r.statusCode}');
    final yilda = <int, List<String>>{};
    for (final f in ((jsonDecode(r.body) as Map)['features'] as List? ?? const [])) {
      final id = '${(f as Map)['id']}';
      final y = int.tryParse(id.split('-').last);
      if (y != null) (yilda[y] ??= []).add(id);
    }
    if (yilda.isEmpty) return null;
    Future<Map<int, int>?> sayim(int yil) async {
      final m = {for (final k in araziSinif.keys) k: 0};
      for (final id in yilda[yil]!) {
        final s = await http
            .post(
                Uri.parse('$pc/data/v1/item/statistics?collection=io-lulc-annual-v02&item=$id&assets=data&categorical=true'),
                headers: h,
                body: jsonEncode({'type': 'Feature', 'properties': {}, 'geometry': geom}))
            .timeout(const Duration(seconds: 45));
        if (s.statusCode != 200) throw Exception('Planetary Computer sayım ${s.statusCode}');
        final st = (((jsonDecode(s.body) as Map)['properties'] as Map)['statistics'] as Map).values.first as Map;
        final hist = st['histogram'] as List;
        final adet = hist[0] as List, deger = hist[1] as List;
        for (var i = 0; i < adet.length; i++) {
          final k = (deger[i] as num).round();
          if (m.containsKey(k)) m[k] = m[k]! + (adet[i] as num).round();
        }
      }
      return m.values.fold<int>(0, (a, b) => a + b) < 1000 ? null : m;
    }

    final yillar = yilda.keys.toList()..sort();
    final son = yillar.last, ilk = yillar.first;
    final s = await sayim(son);
    if (s == null) return null;
    final i = ilk == son ? null : await sayim(ilk);
    return {
      'yil': son,
      'oran': _oran(s),
      'karaDonum': s.values.fold<int>(0, (a, b) => a + b) * 100 / 1000, // 10 m piksel = 100 m²
      if (i != null) ...{'ilkYil': ilk, 'ilkOran': _oran(i)},
    };
  }

  static Future<Map<String, dynamic>?> _ortuEsri(double lat, double lon) async {
    const r = yaricap;
    final dLat = r / 111.32, dLon = r / (111.32 * math.cos(lat * math.pi / 180));
    final halka = [
      for (var i = 0; i <= 48; i++) [lon + dLon * math.cos(i * math.pi / 24), lat + dLat * math.sin(i * math.pi / 24)]
    ];
    http.Response? q;
    for (var deneme = 0; deneme < 2 && q?.statusCode != 200; deneme++) {
      try {
        q = await http
            .get(Uri.parse('$_arazi10m/query?where=1%3D1&outFields=Year&returnGeometry=false'
                '&returnDistinctValues=true&f=json'), headers: _ua)
            .timeout(const Duration(seconds: 30));
      } catch (_) {}
    }
    if (q == null || q.statusCode != 200) return null;
    final yillar = [
      for (final f in (jsonDecode(q.body)['features'] as List? ?? const []))
        if ((f['attributes']?['Year'] as num?) != null) (f['attributes']['Year'] as num).toInt()
    ]..sort();
    if (yillar.isEmpty) return null;
    Future<Map<int, int>?> sayimTek(int yil) async {
      final r = await http.post(Uri.parse('$_arazi10m/computeHistograms'), headers: _ua, body: {
        'f': 'json',
        'geometry': jsonEncode({'rings': [halka], 'spatialReference': {'wkid': 4326}}),
        'geometryType': 'esriGeometryPolygon',
        'pixelSize': jsonEncode({'x': 10, 'y': 10, 'spatialReference': {'wkid': 3857}}),
        'mosaicRule': jsonEncode({'where': 'Year=$yil'}),
      }).timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) return null;
      final h = (jsonDecode(utf8.decode(r.bodyBytes))['histograms'] as List?)?.firstOrNull;
      final c = [for (final v in (h?['counts'] as List? ?? const [])) (v as num).toInt()];
      if (c.length < 12) return null;
      final m = {for (final k in araziSinif.keys) k: c[k]};
      return m.values.fold<int>(0, (a, b) => a + b) < 1000 ? null : m;
    }

    // uydu arazi haritası servisi geçici hata verirse bir kez daha sorulur
    Future<Map<int, int>?> sayim(int yil) async {
      for (var deneme = 0; deneme < 2; deneme++) {
        try {
          final m = await sayimTek(yil);
          if (m != null) return m;
        } catch (_) {}
        await Future.delayed(const Duration(seconds: 3));
      }
      return null;
    }


    final son = yillar.last, ilk = yillar.first;
    final sonuclar = await Future.wait([sayim(son), if (ilk != son) sayim(ilk)]);
    final s = sonuclar.first;
    if (s == null) return null;
    Map<String, double> oran(Map<int, int> m) {
      final t = m.values.fold<int>(0, (a, b) => a + b);
      return {for (final e in m.entries) '${e.key}': e.value / t};
    }

    return {
      'r': yaricap,
      'yil': son,
      'oran': oran(s),
      'karaDonum': s.values.fold<int>(0, (a, b) => a + b) * 100 * math.pow(math.cos(lat * math.pi / 180), 2) / 1000, // Web Mercator 10 m piksel
      if (sonuclar.length > 1 && sonuclar[1] != null) ...{'ilkYil': ilk, 'ilkOran': oran(sonuclar[1]!)},
    };
  }

  /// Değişim satırları (sabit eşikler): yerleşim 1 puan ve %25 artış / azalışta, diğerleri 3 puanda.
  static List<(int, double, double)> degisim(Map ortu) {
    final a = ortu['ilkOran'] as Map?, b = ortu['oran'] as Map?;
    if (a == null || b == null) return const [];
    final l = <(int, double, double)>[];
    for (final k in araziSinif.keys) {
      final x = (a['$k'] as num?)?.toDouble() ?? 0, y = (b['$k'] as num?)?.toDouble() ?? 0;
      final fark = (y - x).abs() * 100;
      final ok = k == 7 ? fark >= 1 && (x == 0 || (y - x).abs() / x >= 0.25) : fark >= 3;
      if (ok) l.add((k, x, y));
    }
    return l;
  }

  // ------------------------------------------------ bahçe ve bağlar (5 km): haritada türü işli kayıtlar
  static Future<List> _haritaSorgu(double lat, double lon) {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    final q = StringBuffer('''
[out:json][timeout:90];
(
  way[landuse~"^(orchard|vineyard|plant_nursery|greenhouse_horticulture)\$"](around:5000,$a);
  way[landuse=farmland][crop](around:5000,$a);
  way[landuse=farmland][produce](around:5000,$a);
);
out tags geom qt;
''');
    for (final t in gecimTurleri) {
      q.writeln('${t.$3}(around:10000,$a);out count;');
    }
    return Analiz.overpassSorgu(q.toString(), sn: 95);
  }

  static List<List<Object>>? _urunler(double lat, List el) {
    final kx = 111320 * math.cos(lat * math.pi / 180);
    final alanlar = <String, double>{};
    var parca = 0;
    for (final e in el) {
      if (e is! Map || e['type'] != 'way') continue;
      final g = (e['geometry'] as List?) ?? const [];
      if (g.length < 4) continue;
      var s = 0.0;
      for (var i = 0; i < g.length - 1; i++) {
        final p = g[i] as Map, q = g[i + 1] as Map;
        s += (p['lon'] as num) * kx * (q['lat'] as num) * 110574.0 - (q['lon'] as num) * kx * (p['lat'] as num) * 110574.0;
      }
      final m2 = s.abs() / 2;
      if (m2 <= 0) continue;
      final t = (e['tags'] as Map?) ?? const {};
      final lu = '${t['landuse'] ?? ''}';
      final kayit = '${t['trees'] ?? t['produce'] ?? t['crop'] ?? ''}'.trim();
      List<String> turler;
      if (kayit.isNotEmpty) {
        turler = [for (final v in kayit.split(';')) if (v.trim().isNotEmpty) KoyOzeti.agacAdi(v)];
      } else if (lu == 'vineyard') {
        turler = ['Üzüm (bağ)'];
      } else if (lu == 'greenhouse_horticulture') {
        turler = ['Sera'];
      } else if (lu == 'plant_nursery') {
        turler = ['Fidanlık'];
      } else {
        continue;
      }
      parca++;
      final ts = turler.toSet();
      for (final tr in ts) {
        alanlar[tr] = (alanlar[tr] ?? 0) + m2 / ts.length;
      }
    }
    final toplam = alanlar.values.fold<double>(0, (p, q) => p + q);
    // türü işli en az 100 dönüm ve 5 ayrı kayıt yoksa dağılım söylenmez
    if (toplam < 100000 || parca < 5) return null;
    final l = alanlar.entries.toList()..sort((p, q) => q.value.compareTo(p.value));
    return [
      for (final e in l)
        if (e.value / toplam >= 0.005) [e.key, e.value / toplam]
    ];
  }

  // ------------------------------------------------ geçim göstergeleri (10 km): kayıt sayıları
  static const gecimTurleri = [
    ('konaklama', 'Konaklama yeri (otel, pansiyon, kamp)',
        'nwr[tourism~"^(hotel|motel|guest_house|hostel|apartment|chalet|camp_site|caravan_site)\$"]'),
    ('sanayi', 'Sanayi alanı / fabrika', 'nwr[landuse=industrial]'),
    ('fabrika', '', 'nwr[man_made=works]'),
    ('ocak', 'Maden / taş ocağı', 'nwr[landuse=quarry]'),
    ('ruzgar', 'Rüzgâr türbini', 'nwr[power=generator]["generator:source"=wind]'),
    ('gunes', 'Güneş santrali', 'nwr[power=plant]["plant:source"=solar]'),
    ('sera', 'Sera alanı', 'nwr[landuse=greenhouse_horticulture]'),
  ];

  static Map<String, int>? _gecim(List el) {
    final sayilar = [
      for (final e in el)
        if (e is Map && e['type'] == 'count') int.tryParse('${(e['tags'] as Map?)?['total'] ?? ''}') ?? 0
    ];
    if (sayilar.length != gecimTurleri.length) return null;
    final m = {for (var i = 0; i < sayilar.length; i++) gecimTurleri[i].$1: sayilar[i]};
    // fabrika kayıtları sanayi satırına eklenir (aynı satır)
    m['sanayi'] = (m['sanayi'] ?? 0) + (m.remove('fabrika') ?? 0);
    return m;
  }

  // ------------------------------------------------ okunur özet (kullanıcı: yüzdeler anlaşılmıyor, bölgenin özeti olsun)
  // Yüzde yerine "her 10 dönümün 7'si tarla", değişim için dönüm yazılır. Rakamlar ölçümün kendisidir (1. madde).
  static const _sinifCumle = {
    5: 'tarla',
    2: 'ağaçlık',
    11: 'çayır / mera',
    7: 'yerleşim',
    8: 'kayalık',
    4: 'sulak alan',
    9: 'kar, buz',
  };
  static const _sekilCumle = {
    'Ova / düzlük': 'Düz, ova bir bölge',
    'Hafif engebeli': 'Hafif engebeli bir bölge',
    'Tepelik, engebeli': 'Tepelik, engebeli bir bölge',
    'Dağlık': 'Dağlık bir bölge',
    'Sarp dağlık': 'Sarp, dağlık bir bölge',
    'Yüksek ova / plato': 'Yüksekte, düz bir bölge (plato)',
  };
  static const _sekilKisa = {
    'Ova / düzlük': 'Düz, ova',
    'Hafif engebeli': 'Hafif engebeli',
    'Tepelik, engebeli': 'Tepelik',
    'Dağlık': 'Dağlık',
    'Sarp dağlık': 'Sarp dağlık',
    'Yüksek ova / plato': 'Yüksek düzlük (plato)',
  };
  static const _yerKisa = {
    'çevresine göre yüksekte (sırt / tepe)': 'sırtta',
    'çevresine göre alçakta (vadi / ova tabanı)': 'vadi tabanında',
    'yamaçta': 'yamaçta',
  };
  static const _yerCumle = {
    'çevresine göre yüksekte (sırt / tepe)': 'sırtta / tepede',
    'çevresine göre alçakta (vadi / ova tabanı)': 'vadi / ova tabanında',
    'yamaçta': 'yamaçta',
  };

  static String _ek(int n) => const {1: "'i", 2: "'si", 3: "'ü", 4: "'ü", 5: "'i", 6: "'sı", 7: "'si", 8: "'i", 9: "'u", 10: "'u"}[n]!;

  static String _sayi(num v) {
    final t = v.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < t.length; i++) {
      if (i > 0 && (t.length - i) % 3 == 0) b.write('.');
      b.write(t[i]);
    }
    return b.toString();
  }

  /// Oranları 10 dönüme böler (en büyük kalanlar yöntemi; toplam 10). Sıfır payı olanlar düşer.
  static List<(String, int)> onda(List<(String, double)> oranlar) {
    final t = oranlar.fold<double>(0, (a, e) => a + e.$2);
    if (t <= 0) return const [];
    final ham = [for (final e in oranlar) (e.$1, e.$2 / t * 10)];
    final tam = [for (final e in ham) e.$2.floor()];
    var kalan = 10 - tam.fold<int>(0, (a, b) => a + b);
    final sira = List.generate(ham.length, (i) => i)..sort((a, b) => (ham[b].$2 - tam[b]).compareTo(ham[a].$2 - tam[a]));
    for (final i in sira) {
      if (kalan <= 0) break;
      tam[i]++;
      kalan--;
    }
    final l = [for (var i = 0; i < ham.length; i++) if (tam[i] > 0) (ham[i].$1, tam[i])]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    return l;
  }

  static String _ondaCumle(List<(String, int)> l, {String birim = 'dönümün'}) {
    if (l.length == 1) return 'Neredeyse tamamı ${l.first.$1}';
    return '10 $birim ${[for (final e in l) '${e.$2}${_ek(e.$2)} ${e.$1}'].join(', ')}';
  }

  // yıl ekleri: 2017'den / 2019'dan / 2024'ten; 2025'e / 2026'ya / 2030'a
  static String yilDen(int y) {
    final b = y % 10, o = (y ~/ 10) % 10;
    if (b == 0) return o == 2 || o == 5 || o == 7 || o == 8 ? "$y'den" : "$y'dan";
    return "$y'${const {1: 'den', 2: 'den', 3: 'ten', 4: 'ten', 5: 'ten', 6: 'dan', 7: 'den', 8: 'den', 9: 'dan'}[b]}";
  }

  static String yilE(int y) {
    final b = y % 10, o = (y ~/ 10) % 10;
    if (b == 0) return o == 2 || o == 5 || o == 7 || o == 8 ? "$y'ye" : "$y'a";
    return "$y'${const {1: 'e', 2: 'ye', 3: 'e', 4: 'e', 5: 'e', 6: 'ya', 7: 'ye', 8: 'e', 9: 'a'}[b]}";
  }

  /// Bölge satırları: (başlık, cümle, tür). Tür ekranda simge seçimi içindir.
  /// [parselRakim]: parsel sayfasındaki ölçülmüş rakım (eğim ölçümü). Verilirse cümlede o yazılır; aynı sayfada iki
  /// farklı rakım görünmez (kullanıcı: üstte 1.129, bölgede 1.128 metre yazıyordu).
  static List<(String, String, String)> cumleler(Map b, {num? parselRakim, num? parselEgim}) {
    // KISA VE ANLAŞILIR (kullanıcı: "uzun uzun yazıyor"): her satır tek kısa cümle, yüzde yok, ölçüm rakamıyla.
    final l = <(String, String, String)>[];
    final sk = b['sekil'] as Map?;
    // eski kayıtlar 3 km ile ölçülmüştü: başlık ölçüldüğü yarıçapı yazar
    String rYaz(Map? m) => _sayi(((m?['r'] as num?) ?? 3).round());
    if (sk != null) {
      final mn = (sk['min'] as num).round(), mx = (sk['max'] as num).round();
      var yer = _yerKisa[sk['yer']];
      // "yamaç" eğimli yerdir: parselin kendi ölçülen eğimi düzse (%6 altı) yamaç yazılmaz (Sarıca kontrolü)
      if (parselEgim != null && parselEgim < 6 && (sk['yer'] == 'yamaçta' || sk['yer'] == null)) {
        yer = 'düz bir yerde';
      } else if (parselEgim != null && parselEgim >= 6 && sk['yer'] == 'yamaçta') {
        yer = 'eğimli bir yamaçta';
      }
      final pr = parselRakim != null && parselRakim >= mn - 5 && parselRakim <= mx + 5 ? parselRakim.round() : sk['parsel'] as num;
      l.add((
        'Arazi',
        '${_sekilKisa[sk['tur']] ?? sk['tur']}. Parsel ${_sayi(pr)} metrede${yer == null ? '' : ', $yer'}; '
            'çevrede yükseklik ${mn <= 0 ? 'deniz seviyesinden' : '${_sayi(mn)} metreden'} ${_sayi(mx)} metreye çıkıyor.',
        'sekil'
      ));
    }
    for (final m in (b['manzara'] as List? ?? const [])) {
      if (m is! Map) continue;
      l.add(('Manzara', m['deniz'] == true ? 'Parselden deniz görünüyor.' : 'Parselden ${m['ad']} görünüyor.', 'manzara'));
    }
    final o = b['ortu'] as Map?;
    if (o != null && o['oran'] is Map) {
      final oran = (o['oran'] as Map).map((k, v) => MapEntry(int.parse('$k'), (v as num).toDouble()));
      final pay = onda([for (final e in oran.entries) if (_sinifCumle[e.key] != null) (_sinifCumle[e.key]!, e.value)]);
      if (pay.isNotEmpty) {
        final az = (oran[7] ?? 0) < 0.05 ? ' Yerleşim çok az.' : '';
        l.add(('Çevre (${rYaz(o)} km)', '${_ondaCumle(pay)}.$az', 'ortu'));
      }
      final d = degisim(o);
      if (d.isNotEmpty) {
        final rr = ((o['r'] as num?) ?? 3).toDouble();
        final alan = (o['karaDonum'] as num?)?.toDouble() ?? math.pi * rr * rr * 1000;
        final parca = [
          for (final e in d)
            '${_sinifCumle[e.$1]} ${_sayi(((e.$3 - e.$2).abs() * alan / 100).round() * 100)} dönüm '
                '${e.$3 > e.$2 ? 'arttı' : 'azaldı'}'
        ];
        l.add(('Değişim', '${yilDen((o['ilkYil'] as num).toInt())} bu yana ${parca.join(', ')}.', 'degisim'));
      }
    }
    final ur = b['urunler'] as List?;
    if (ur != null && ur.isNotEmpty) {
      final pay = onda([for (final u in ur) if (u is List) (trKucuk('${u[0]}'), (u[1] as num).toDouble())]);
      if (pay.isNotEmpty) {
        l.add(('Ürün (5 km)', '${_ondaCumle(pay, birim: 'bahçe / tarlanın')}.', 'urun'));
      }
    }
    final g = b['gecim'] as Map?;
    if (g != null) {
      const ad = {
        'konaklama': 'konaklama yeri',
        'sanayi': 'fabrika / sanayi',
        'ocak': 'maden / taş ocağı',
        'ruzgar': 'rüzgâr türbini',
        'gunes': 'güneş santrali',
        'sera': 'sera',
      };
      final parca = [
        for (final e in ad.entries)
          if (((g[e.key] as num?) ?? 0) > 0) '${_sayi(g[e.key] as num)} ${e.value}'
      ];
      if (parca.isNotEmpty) l.add(('10 km içinde', '${parca.join(', ')}.', 'gecim'));
    }
    return l;
  }

  // ------------------------------------------------ tek satırlık özet (sabit eşikler, kullanıcı isteği)
  static String? baslik(Map s) {
    final p = <String>[];
    final sekil = s['sekil'] as Map?;
    if (sekil != null) p.add('${sekil['tur']}');
    final ortu = s['ortu'] as Map?;
    if (ortu != null) {
      final o = (ortu['oran'] as Map).map((k, v) => MapEntry(int.parse('$k'), (v as num).toDouble()));
      final ilk = o.entries.reduce((a, b) => a.value >= b.value ? a : b);
      if (ilk.value >= 0.4) p.add(_sinifKisa[ilk.key]!);
    }
    final ur = s['urunler'] as List?;
    if (ur != null && ur.isNotEmpty && ((ur.first as List)[1] as num) >= 0.5) {
      final ad = '${(ur.first as List)[0]}';
      p.add(ad == 'Sera'
          ? 'seracılık'
          : ad == 'Fidanlık'
              ? 'fidancılık'
              : ad.contains('(bağ)')
                  ? 'bağlık'
                  : p.isNotEmpty && p.last.endsWith('ağırlıklı')
                      ? 'en çok ${trKucuk(ad)}' // "tarım ağırlıklı · çeltik ağırlıklı" yazılmaz
                      : '${trKucuk(ad)} ağırlıklı');
    }
    final g = s['gecim'] as Map?;
    if (g != null) {
      if ((g['konaklama'] ?? 0) >= 50) p.add('turizmi yoğun');
      if ((g['sanayi'] ?? 0) >= 15) p.add('sanayi var');
      if ((g['sera'] ?? 0) >= 50 && !p.contains('seracılık')) p.add('seracılık');
    }
    if (ortu != null && degisim(ortu).any((e) => e.$1 == 7 && e.$3 > e.$2)) p.add('yapılaşma artıyor');
    final mz = s['manzara'] as List?;
    if (mz != null && mz.any((e) => e['deniz'] == true)) p.add('deniz manzaralı');
    if (p.length < 2) return null;
    final t = p.join(' · ');
    return t[0].toUpperCase() + t.substring(1);
  }
}
