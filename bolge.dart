// Bölge: parselin bulunduğu yeri tanıtan ölçümler (kullanıcı isteği, Aralık 2026).
// Her satır bir ölçüme ya da kayda dayanır; ürün / bölge adı koda yazılmaz, veriden okunur.
//  - Arazi şekli: yükseklik ızgarası (3 km), sabit eşiklerle (ova / engebeli / dağlık ...).
//  - Manzara: yükseklik kesitiyle parselden deniz / göl görünüyor mu (arazi engeli).
//  - Arazi örtüsü ve değişim: uydu arazi örtüsü haritası (10 m, yıllık; 2017 ve en güncel yıl).
//  - Bahçe ve bağlar (5 km), geçim göstergeleri (10 km): OpenStreetMap kayıtları.
//  - Diri fay: GEM Küresel Diri Faylar (Türkiye bölümü EMME / MTA verisi), uygulamaya gömülü.
// Bakı (yamacın yönü) yazılmaz (kullanıcı isteği).

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' show LatLng;

import 'analiz.dart';
import 'koy_ozeti.dart';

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
      parca('fayKm', () => _fay(lat, lon)),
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

  /// 3 km çevrenin yükseklik ızgarası: rakım aralığı (kabartı) sabit eşiklerle adlandırılır.
  static Future<Map<String, dynamic>?> _sekil(double lat, double lon) async {
    const r = 3.0;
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
    return sekilAdi(z0, cevre);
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

  // ------------------------------------------------ arazi örtüsü (3 km) ve 2017'den bu yana değişim
  static Future<Map<String, dynamic>?> _ortu(double lat, double lon) async {
    final dLat = 3 / 111.32, dLon = 3 / (111.32 * math.cos(lat * math.pi / 180));
    final halka = [
      for (var i = 0; i <= 48; i++) [lon + dLon * math.cos(i * math.pi / 24), lat + dLat * math.sin(i * math.pi / 24)]
    ];
    final q = await http
        .get(Uri.parse('$_arazi10m/query?where=1%3D1&outFields=Year&returnGeometry=false'
            '&returnDistinctValues=true&f=json'), headers: _ua)
        .timeout(const Duration(seconds: 30));
    if (q.statusCode != 200) return null;
    final yillar = [
      for (final f in (jsonDecode(q.body)['features'] as List? ?? const []))
        if ((f['attributes']?['Year'] as num?) != null) (f['attributes']['Year'] as num).toInt()
    ]..sort();
    if (yillar.isEmpty) return null;
    Future<Map<int, int>?> sayim(int yil) async {
      final r = await http.post(Uri.parse('$_arazi10m/computeHistograms'), headers: _ua, body: {
        'f': 'json',
        'geometry': jsonEncode({'rings': [halka], 'spatialReference': {'wkid': 4326}}),
        'geometryType': 'esriGeometryPolygon',
        'pixelSize': jsonEncode({'x': 10, 'y': 10, 'spatialReference': {'wkid': 3857}}),
        'mosaicRule': jsonEncode({'where': 'Year=$yil'}),
      }).timeout(const Duration(seconds: 45));
      if (r.statusCode != 200) return null;
      final h = (jsonDecode(utf8.decode(r.bodyBytes))['histograms'] as List?)?.firstOrNull;
      final c = [for (final v in (h?['counts'] as List? ?? const [])) (v as num).toInt()];
      if (c.length < 12) return null;
      final m = {for (final k in araziSinif.keys) k: c[k]};
      return m.values.fold<int>(0, (a, b) => a + b) < 1000 ? null : m;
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
      'yil': son,
      'oran': oran(s),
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

  // ------------------------------------------------ en yakın diri fay (uygulamaya gömülü harita)
  static List<List<double>>? _faylar;
  static Future<double?> _fay(double lat, double lon) async {
    _faylar ??= [
      for (final l in jsonDecode(await rootBundle.loadString('assets/diri_fay.json')) as List)
        [for (final v in l as List) (v as num).toDouble()]
    ];
    if (_faylar!.isEmpty) return null;
    final kx = 111.32 * math.cos(lat * math.pi / 180);
    var en = double.infinity;
    for (final l in _faylar!) {
      for (var i = 0; i + 3 < l.length; i += 2) {
        final ax = (l[i] - lon) * kx, ay = (l[i + 1] - lat) * 111.32;
        final bx = (l[i + 2] - lon) * kx, by = (l[i + 3] - lat) * 111.32;
        final dx = bx - ax, dy = by - ay;
        final uz = dx * dx + dy * dy;
        final t = uz == 0 ? 0.0 : ((-ax * dx - ay * dy) / uz).clamp(0.0, 1.0);
        final px = ax + t * dx, py = ay + t * dy;
        en = math.min(en, math.sqrt(px * px + py * py));
      }
    }
    return en <= 30 ? en : null;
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
                  : '${trKucuk(ad)} bahçeleri');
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
