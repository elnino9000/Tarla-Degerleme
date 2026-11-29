// Parsel çevre analizi.
// Kaynaklar: Tapu Kadastro koordinat sorgusu (kadastro yolu, yapıların tapu niteliği),
// OpenStreetMap / Overpass (yollar, yerleşimler, yapılar, tesisler),
// OSRM (araçla mesafe), Google veya OpenTopoData (yükseklik).
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

// ---------------------------------------------------------------- yardımcı
String trKucuk(String s) =>
    s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase().trim();

/// "Kocabaş Mahallesi", "KOCABAŞ KÖYÜ" → "kocabaş"
String adSade(String s) {
  var t = trKucuk(s);
  for (final ek in [' mahallesi', ' mah.', ' köyü', ' mh.', ' mh', ' köy']) {
    if (t.endsWith(ek)) t = t.substring(0, t.length - ek.length);
  }
  return t.trim();
}

List<List<LatLng>> halkalar(dynamic geometri) {
  if (geometri is! Map) return [];
  final tip = geometri['type'];
  final coords = geometri['coordinates'];
  List<LatLng> halka(List h) => h
      .whereType<List>()
      .where((p) => p.length >= 2)
      .map((p) => LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()))
      .toList();
  if (tip == 'Polygon' && coords is List && coords.isNotEmpty) {
    return [halka(coords.first as List)];
  }
  if (tip == 'MultiPolygon' && coords is List) {
    return coords
        .whereType<List>()
        .where((poly) => poly.isNotEmpty)
        .map((poly) => halka(poly.first as List))
        .toList();
  }
  return [];
}

double halkaAlani(List<List<LatLng>> rings) {
  final tum = rings.expand((r) => r).toList();
  if (tum.length < 3) return 0;
  final y = Yerel(tum.first.latitude, tum.first.longitude);
  double alan = 0;
  for (final r in rings) {
    final pts = r.map(y.p).toList();
    double a = 0;
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i], q = pts[(i + 1) % pts.length];
      a += p.x * q.y - q.x * p.y;
    }
    alan += a.abs() / 2;
  }
  return alan;
}

class XY {
  final double x, y;
  const XY(this.x, this.y);
  XY operator +(XY o) => XY(x + o.x, y + o.y);
  XY operator -(XY o) => XY(x - o.x, y - o.y);
  XY operator *(double k) => XY(x * k, y * k);
  double get boy => math.sqrt(x * x + y * y);
}

class Yerel {
  final double lat0, lon0, kx, ky;
  Yerel(this.lat0, this.lon0)
      : kx = 111320.0 * math.cos(lat0 * math.pi / 180),
        ky = 110574.0;
  XY xy(double lat, double lon) => XY((lon - lon0) * kx, (lat - lat0) * ky);
  XY p(LatLng l) => xy(l.latitude, l.longitude);
  LatLng geri(XY p) => LatLng(lat0 + p.y / ky, lon0 + p.x / kx);
}

XY izdusum(XY p, XY a, XY b) {
  final d = b - a;
  final l2 = d.x * d.x + d.y * d.y;
  if (l2 < 1e-9) return a;
  var t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / l2;
  t = t.clamp(0.0, 1.0);
  return a + d * t;
}

bool icinde(XY p, List<XY> poly) {
  var ic = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.y > p.y) != (b.y > p.y) &&
        p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
      ic = !ic;
    }
  }
  return ic;
}

bool parselIcinde(XY p, List<List<XY>> parsel) =>
    parsel.any((poly) => poly.length >= 3 && icinde(p, poly));

double noktaParsel(XY p, List<List<XY>> parsel) {
  if (parselIcinde(p, parsel)) return 0;
  var enKucuk = double.infinity;
  for (final poly in parsel) {
    for (var i = 0; i < poly.length; i++) {
      final q = izdusum(p, poly[i], poly[(i + 1) % poly.length]);
      enKucuk = math.min(enKucuk, (p - q).boy);
    }
  }
  return enKucuk;
}

/// Çizginin parsele en yakın noktası ve mesafesi.
(double, XY) cizgiParsel(List<XY> cizgi, List<List<XY>> parsel) {
  var enKucuk = double.infinity;
  var nokta = cizgi.first;
  for (final p in cizgi) {
    final d = noktaParsel(p, parsel);
    if (d < enKucuk) {
      enKucuk = d;
      nokta = p;
    }
    if (d == 0) return (0.0, p);
  }
  for (final poly in parsel) {
    for (final q in poly) {
      for (var i = 0; i + 1 < cizgi.length; i++) {
        final r = izdusum(q, cizgi[i], cizgi[i + 1]);
        final d = (q - r).boy;
        if (d < enKucuk) {
          enKucuk = d;
          nokta = r;
        }
      }
    }
  }
  return (enKucuk, nokta);
}

// ---------------------------------------------------------------- Tapu Kadastro koordinat sorgusu
enum Yoklama { parsel, bos, bilinmiyor }

class YoklamaSonucu {
  final Yoklama durum;
  final Map<String, dynamic> ozellik;
  YoklamaSonucu(this.durum, [this.ozellik = const {}]);
  String get nitelik => (ozellik['nitelik'] ?? '').toString();
}

class TkgmNokta {
  static const _adres = 'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/parsel/';
  static const _basliklar = {
    'Accept': 'application/json, text/plain, */*',
    'Origin': 'https://parselsorgu.tkgm.gov.tr',
    'Referer': 'https://parselsorgu.tkgm.gov.tr/',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36',
  };
  static DateTime _son = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<YoklamaSonucu> sor(LatLng p) async {
    for (var deneme = 0; deneme < 2; deneme++) {
      final gecen = DateTime.now().difference(_son);
      const aralik = Duration(milliseconds: 1300);
      if (gecen < aralik) await Future.delayed(aralik - gecen);
      _son = DateTime.now();
      try {
        final r = await http
            .get(
                Uri.parse(
                    '$_adres${p.latitude.toStringAsFixed(7)}/${p.longitude.toStringAsFixed(7)}/'),
                headers: _basliklar)
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 429) {
          await Future.delayed(const Duration(seconds: 5));
          continue;
        }
        if (r.statusCode == 200) {
          dynamic j;
          try {
            j = jsonDecode(utf8.decode(r.bodyBytes));
          } catch (_) {
            return YoklamaSonucu(Yoklama.bos);
          }
          if (j is Map && j['type'] == 'Feature' && j['properties'] is Map) {
            return YoklamaSonucu(
                Yoklama.parsel, Map<String, dynamic>.from(j['properties']));
          }
          return YoklamaSonucu(Yoklama.bos);
        }
        // parsel bulunamadı genelde hata koduyla döner
        return YoklamaSonucu(Yoklama.bos);
      } catch (_) {
        if (deneme == 1) return YoklamaSonucu(Yoklama.bilinmiyor);
      }
    }
    return YoklamaSonucu(Yoklama.bilinmiyor);
  }
}

// ---------------------------------------------------------------- analiz
typedef DurumBildir = void Function(String);

class _Yol {
  final Map<String, dynamic> tags;
  final List<XY> cizgi;
  final double m;
  final XY yakin;
  _Yol(this.tags, this.cizgi, this.m, this.yakin);
}

class _Yapi {
  final Map<String, dynamic> tags;
  final XY merkez;
  final double m;
  _Yapi(this.tags, this.merkez, this.m);
}

class Analiz {
  static const _overpass = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
  ];
  static const _asfaltTur = {
    'motorway', 'trunk', 'primary', 'secondary', 'tertiary',
    'motorway_link', 'trunk_link', 'primary_link', 'secondary_link',
    'tertiary_link',
  };
  static const _kaplamali = {'asphalt', 'paved', 'concrete', 'paving_stones', 'sett'};
  static const _toprak = {
    'unpaved', 'gravel', 'dirt', 'ground', 'compacted', 'fine_gravel',
    'earth', 'mud', 'sand', 'grass', 'pebblestone'
  };

  /// Yolu sade Türkçeyle adlandırır.
  static String yolTuru(Map<String, dynamic> t) {
    final hw = (t['highway'] ?? '').toString();
    final yuzey = (t['surface'] ?? '').toString();
    if (_toprak.contains(yuzey)) return 'Toprak / stabilize yol';
    if (hw == 'motorway' || hw == 'motorway_link') return 'Otoyol';
    if (hw == 'trunk' || hw == 'trunk_link') return 'Devlet yolu (asfalt)';
    if (hw == 'primary' || hw == 'primary_link') return 'Ana yol (asfalt)';
    if (hw == 'secondary' || hw == 'secondary_link') return 'İl yolu (asfalt)';
    if (hw == 'tertiary' || hw == 'tertiary_link') return 'Asfalt yol';
    if (_kaplamali.contains(yuzey)) return 'Asfalt / beton yol';
    if (hw == 'track') return 'Toprak / tarla yolu';
    if (hw == 'unclassified' || hw == 'residential' || hw == 'living_street') {
      return 'Köy yolu (kaplaması bilinmiyor)';
    }
    return 'Toprak / stabilize yol';
  }

  static bool asfaltMi(Map<String, dynamic> t) {
    final hw = (t['highway'] ?? '').toString();
    final yuzey = (t['surface'] ?? '').toString();
    if (_toprak.contains(yuzey)) return false;
    return _asfaltTur.contains(hw) || _kaplamali.contains(yuzey);
  }

  static String yapiTuru(Map<String, dynamic> t) {
    final b = (t['building'] ?? '').toString();
    switch (b) {
      case 'house':
      case 'detached':
      case 'semidetached_house':
      case 'residential':
      case 'apartments':
        return 'Ev';
      case 'farm':
      case 'farmhouse':
        return 'Çiftlik evi';
      case 'barn':
      case 'cowshed':
      case 'stable':
      case 'sty':
      case 'farm_auxiliary':
        return 'Ahır / hayvan barınağı';
      case 'greenhouse':
        return 'Sera';
      case 'industrial':
      case 'manufacture':
        return 'Fabrika / sanayi yapısı';
      case 'warehouse':
        return 'Depo';
      case 'container':
        return 'Konteyner';
      case 'static_caravan':
        return 'Prefabrik / karavan';
      case 'shed':
      case 'hut':
      case 'cabin':
        return 'Baraka / kulübe';
      case 'mosque':
        return 'Cami';
      case 'school':
        return 'Okul';
      case 'commercial':
      case 'retail':
        return 'Ticari yapı';
      case 'construction':
        return 'İnşaat';
      case 'ruins':
        return 'Yıkık yapı';
    }
    return '';
  }

  static Future<Map<String, dynamic>> calistir({
    required List<List<LatLng>> rings,
    required String ilAd,
    required String ilceAd,
    required String mahalleAd,
    List<String> ilceAdlari = const [],
    List<String> ilAdlari = const [],
    String? googleAnahtar,
    DurumBildir? durum,
  }) async {
    final s = <String, dynamic>{
      'surum': 3,
      'zaman': DateTime.now().toIso8601String(),
      'hatalar': <String>[],
    };
    void hata(String h) => (s['hatalar'] as List).add(h);
    final tum = rings.expand((r) => r).toList();
    if (tum.length < 3) {
      hata('Parsel çizimi yok, analiz yapılamadı.');
      return s;
    }
    final lat0 = tum.map((p) => p.latitude).reduce((a, b) => a + b) / tum.length;
    final lon0 = tum.map((p) => p.longitude).reduce((a, b) => a + b) / tum.length;
    final y = Yerel(lat0, lon0);
    final parsel = rings.map((r) {
      final l = r.map(y.p).toList();
      if (l.length > 1 && (l.first - l.last).boy < 0.01) l.removeLast();
      return l;
    }).toList();

    // ------------------------------------------------ 1) OpenStreetMap
    durum?.call('1/5  Haritadan yollar, yerleşimler ve yapılar alınıyor...');
    final yollar = <_Yol>[];
    final yapilar = <_Yapi>[];
    final yerler = <Map<String, dynamic>>[];
    final cevre = <Map<String, dynamic>>[];
    double? hat, dere;
    String? dereAd;
    try {
      final el = await _overpassGetir(lat0, lon0);
      final gorulen = <String>{};
      for (final ham in el) {
        if (ham is! Map) continue;
        final e = ham;
        final t = e['tags'] is Map ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
        final tip = e['type'];
        if (tip == 'way' && t['highway'] != null) {
          final c = _geom(e, y);
          if (c.length < 2) continue;
          final (d, nokta) = cizgiParsel(c, parsel);
          yollar.add(_Yol(t, c, d, nokta));
          continue;
        }
        if (tip == 'node' && t['place'] != null) {
          final ad = (t['name:tr'] ?? t['name'] ?? '').toString();
          if (ad.isEmpty) continue;
          final k = '${t['place']}|$ad';
          if (!gorulen.add(k)) continue;
          final p = _nokta(e, y);
          if (p == null) continue;
          yerler.add({
            'ad': ad,
            'place': t['place'],
            'kusM': noktaParsel(p, parsel),
            'lat': (e['lat'] as num).toDouble(),
            'lon': (e['lon'] as num).toDouble(),
          });
          continue;
        }
        if (tip == 'way' && t['power'] == 'line') {
          final c = _geom(e, y);
          if (c.length >= 2) {
            final (d, _) = cizgiParsel(c, parsel);
            hat = math.min(hat ?? double.infinity, d);
          }
          continue;
        }
        if (tip == 'way' && t['waterway'] != null) {
          final c = _geom(e, y);
          if (c.length >= 2) {
            final (d, _) = cizgiParsel(c, parsel);
            if (dere == null || d < dere) {
              dere = d;
              dereAd = t['name']?.toString();
            }
          }
          continue;
        }
        final p = _nokta(e, y);
        if (p == null) continue;
        final d = noktaParsel(p, parsel);
        if (t['building'] != null && tip == 'way') {
          yapilar.add(_Yapi(t, p, d));
        }
        final kat = _kategori(t);
        if (kat != null) {
          final ll = y.geri(p);
          cevre.add({
            'tur': kat[0],
            'isaret': kat[1],
            'ad': (t['name'] ?? t['operator'] ?? '').toString(),
            'm': d,
            'lat': ll.latitude,
            'lon': ll.longitude,
          });
        }
      }
    } catch (e) {
      hata('Harita verisi (OpenStreetMap) alınamadı: $e');
    }

    yollar.sort((a, b) => a.m.compareTo(b.m));
    yapilar.sort((a, b) => a.m.compareTo(b.m));

    // ------------------------------------------------ 2) Kadastro yoklaması
    durum?.call('2/5  Tapu Kadastro\'dan kadastro yolu kontrol ediliyor...');
    var tkgmCalisti = false;
    final kenarlar = <Map<String, dynamic>>[];
    final kenarAdaylari = <(double, XY, XY)>[]; // uzunluk, kenar ortası, dış nokta
    for (final poly in parsel) {
      for (var i = 0; i < poly.length; i++) {
        final a = poly[i], b = poly[(i + 1) % poly.length];
        final d = b - a;
        final l = d.boy;
        if (l < 6) continue;
        final n = XY(-d.y / l, d.x / l);
        final orta = a + d * 0.5;
        var dis = orta + n * 5;
        if (parselIcinde(dis, parsel)) dis = orta - n * 5;
        kenarAdaylari.add((l, orta, dis));
      }
    }
    kenarAdaylari.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (l, orta, dis) in kenarAdaylari.take(10)) {
      final r = await TkgmNokta.sor(y.geri(dis));
      if (r.durum == Yoklama.parsel) tkgmCalisti = true;
      _Yol? yakinYol;
      var yolMesafe = double.infinity;
      for (final yol in yollar.take(40)) {
        for (var i = 0; i + 1 < yol.cizgi.length; i++) {
          final q = izdusum(orta, yol.cizgi[i], yol.cizgi[i + 1]);
          final dd = (orta - q).boy;
          if (dd < yolMesafe) {
            yolMesafe = dd;
            yakinYol = yol;
          }
        }
      }
      final ll = y.geri(orta);
      kenarlar.add({
        'uzunluk': l,
        'durum': r.durum.name,
        'komsuNitelik': r.nitelik,
        'yolVar': yolMesafe <= 15,
        'yolTuru': (yolMesafe <= 15 && yakinYol != null) ? yolTuru(yakinYol.tags) : null,
        'lat': ll.latitude,
        'lon': ll.longitude,
      });
    }

    final yolKayit = <Map<String, dynamic>>[];
    final yolAnahtar = <String>{};
    for (final yol in yollar) {
      if (yolKayit.length >= 6 || yol.m > 1500) break;
      final ad = (yol.tags['ref'] ?? yol.tags['name'] ?? '').toString();
      final anahtar = '${yolTuru(yol.tags)}|$ad|${(yol.m / 25).round()}';
      if (!yolAnahtar.add(anahtar)) continue;
      final ll = y.geri(yol.yakin);
      final r = await TkgmNokta.sor(ll);
      if (r.durum == Yoklama.parsel) tkgmCalisti = true;
      yolKayit.add({
        'tur': yolTuru(yol.tags),
        'asfalt': asfaltMi(yol.tags),
        'ad': ad,
        'm': yol.m,
        'kadastro': r.durum == Yoklama.bos
            ? true
            : (r.durum == Yoklama.parsel ? false : null),
        'uzerindeNitelik': r.nitelik,
        'lat': ll.latitude,
        'lon': ll.longitude,
        'cizgi': _cizgiKaydi(yol.cizgi, y),
      });
    }

    // ------------------------------------------------ 3) Yapılar
    durum?.call('3/5  Çevredeki yapıların tapu niteliği sorgulanıyor...');
    final yapiKayit = <Map<String, dynamic>>[];
    for (final yp in yapilar.take(8)) {
      final ll = y.geri(yp.merkez);
      final r = yp.m <= 1500 ? await TkgmNokta.sor(ll) : YoklamaSonucu(Yoklama.bilinmiyor);
      if (r.durum == Yoklama.parsel) tkgmCalisti = true;
      yapiKayit.add({
        'm': yp.m,
        'osm': yapiTuru(yp.tags),
        'ad': (yp.tags['name'] ?? '').toString(),
        'nitelik': r.nitelik,
        'lat': ll.latitude,
        'lon': ll.longitude,
      });
    }
    s['yapiSayisi'] = {
      '100': yapilar.where((e) => e.m <= 100).length,
      '250': yapilar.where((e) => e.m <= 250).length,
      '500': yapilar.where((e) => e.m <= 500).length,
      '1000': yapilar.where((e) => e.m <= 1000).length,
    };
    s['yapilar'] = yapiKayit;
    s['tkgmCalisti'] = tkgmCalisti;

    // ------------------------------------------------ erişim özeti
    final erisim = <String, dynamic>{};
    if (!tkgmCalisti) {
      erisim['durum'] = 'bilinmiyor';
      hata('Tapu Kadastro koordinat sorgusu yanıt vermedi; kadastro yolu kontrolü yapılamadı.');
    } else {
      final cepheYol = kenarlar
          .where((k) => k['durum'] == 'bos' && k['yolVar'] == true)
          .fold<double>(0, (a, k) => a + (k['uzunluk'] as double));
      final bosKenar = kenarlar
          .where((k) => k['durum'] == 'bos' && k['yolVar'] != true)
          .fold<double>(0, (a, k) => a + (k['uzunluk'] as double));
      final kadastroYollar = yolKayit.where((k) => k['kadastro'] == true).toList();
      final fiili = yolKayit
          .where((k) => k['kadastro'] == false && (k['m'] as double) <= 15)
          .toList();
      erisim['cepheM'] = cepheYol;
      erisim['bosKenarM'] = bosKenar;
      if (cepheYol > 0) {
        erisim['durum'] = 'kadastro';
        erisim['kadastroYolM'] = 0.0;
        erisim['kadastroYolTur'] = kenarlar
            .firstWhere((k) => k['durum'] == 'bos' && k['yolVar'] == true)['yolTuru'];
      } else {
        if (kadastroYollar.isNotEmpty) {
          final k = kadastroYollar.first;
          erisim['kadastroYolM'] = k['m'];
          erisim['kadastroYolTur'] = k['tur'];
          erisim['kadastroYolAd'] = k['ad'];
        }
        erisim['durum'] = fiili.isNotEmpty ? 'fiili' : 'yok';
      }
    }
    if (yolKayit.isNotEmpty) erisim['enYakinYol'] = yolKayit.first;
    final asfaltlar = yollar.where((e) => asfaltMi(e.tags)).toList();
    if (asfaltlar.isNotEmpty) {
      final a = asfaltlar.first;
      erisim['asfalt'] = {
        'm': a.m,
        'tur': yolTuru(a.tags),
        'ad': (a.tags['ref'] ?? a.tags['name'] ?? '').toString(),
      };
    }
    s['erisim'] = erisim;
    s['kenarlar'] = kenarlar;
    s['yollar'] = yolKayit;

    // ------------------------------------------------ 4) merkezler (resmi adlarla)
    durum?.call('4/5  Köy, ilçe ve il merkezlerine araçla mesafe hesaplanıyor...');
    yerler.sort((a, b) => (a['kusM'] as double).compareTo(b['kusM'] as double));
    final secilen = <Map<String, dynamic>>[];
    void ekle(Map<String, dynamic>? m, String etiket) {
      if (m == null) return;
      if (secilen.any((x) => x['ad'] == m['ad'] && x['place'] == m['place'])) return;
      secilen.add({...m, 'etiket': etiket});
    }

    final mah = adSade(mahalleAd);
    final koy = yerler
        .where((m) => adSade(m['ad'] as String) == mah && (m['kusM'] as double) < 20000)
        .toList();
    if (koy.isNotEmpty) {
      ekle(koy.first, 'Parselin köyü / mahallesi');
    } else {
      final kucuk = yerler
          .where((m) => {'village', 'hamlet', 'neighbourhood', 'suburb'}.contains(m['place']))
          .toList();
      if (kucuk.isNotEmpty) ekle(kucuk.first, 'En yakın köy / mahalle');
    }
    final buyuk = yerler.where((m) => m['place'] == 'town' || m['place'] == 'city').toList();
    final ilce = adSade(ilceAd);
    final il = adSade(ilAd);
    Map<String, dynamic>? bul(String ad) {
      for (final m in buyuk) {
        if (adSade(m['ad'] as String) == ad) return m;
      }
      return null;
    }

    if (ilce != 'merkez') ekle(bul(ilce), 'İlçe merkezi');
    ekle(bul(il), 'İl merkezi');
    final digerIlce = ilceAdlari.map(adSade).where((a) => a != ilce && a != 'merkez').toSet();
    var say = 0;
    for (final m in buyuk) {
      if (say >= 2) break;
      if (digerIlce.contains(adSade(m['ad'] as String))) {
        ekle(m, 'Komşu ilçe merkezi');
        say++;
      }
    }
    final digerIl = ilAdlari.map(adSade).where((a) => a != il).toSet();
    say = 0;
    for (final m in buyuk) {
      if (say >= 2) break;
      if (m['place'] == 'city' && digerIl.contains(adSade(m['ad'] as String))) {
        ekle(m, 'Komşu il merkezi');
        say++;
      }
    }
    if (secilen.isNotEmpty) {
      try {
        await _rota(lat0, lon0, secilen);
      } catch (e) {
        hata('Araçla mesafe (OSRM) alınamadı, kuş uçuşu gösteriliyor: $e');
      }
    }
    s['merkezler'] = secilen;

    // ------------------------------------------------ çevre tesisleri
    cevre.sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));
    final tekil = <String>{};
    final turSay = <String, int>{};
    final cevreSon = <Map<String, dynamic>>[];
    for (final c in cevre) {
      final k = '${c['tur']}|${c['ad']}';
      if ((c['ad'] as String).isNotEmpty && !tekil.add(k)) continue;
      final adet = (turSay[c['tur'] as String] ?? 0) + 1;
      turSay[c['tur'] as String] = adet;
      if (adet > 3) continue;
      cevreSon.add(c);
    }
    s['cevre'] = cevreSon.take(30).toList();
    if (hat != null) s['hat'] = hat;
    if (dere != null) s['dere'] = {'m': dere, if (dereAd != null) 'ad': dereAd};

    // ------------------------------------------------ 5) eğim
    durum?.call('5/5  Eğim hesaplanıyor...');
    try {
      s['egim'] = await _egim(y, parsel, googleAnahtar);
    } catch (e) {
      hata('Eğim hesaplanamadı: $e');
    }

    _uyarilar(s);
    return s;
  }

  static List<List<double>> _cizgiKaydi(List<XY> c, Yerel y) {
    final adim = math.max(1, c.length ~/ 40);
    final l = <List<double>>[];
    for (var i = 0; i < c.length; i += adim) {
      final p = y.geri(c[i]);
      l.add([p.latitude, p.longitude]);
    }
    final son = y.geri(c.last);
    l.add([son.latitude, son.longitude]);
    return l;
  }

  // ------------------------------------------------ Overpass
  static String _sorgu(double lat, double lon) {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    return '''
[out:json][timeout:90];
way[highway~"^(motorway|trunk|primary|secondary|tertiary|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link)\$"](around:6000,$a);
out tags geom qt;
way[highway~"^(unclassified|residential|track|service|road|living_street)\$"](around:1500,$a);
out tags geom qt;
node[place~"^(village|hamlet|suburb|neighbourhood|quarter)\$"](around:20000,$a);
out tags qt;
node[place~"^(city|town)\$"](around:250000,$a);
out tags qt;
(
  nwr[landuse~"^(industrial|quarry|landfill|farmyard|greenhouse_horticulture|cemetery|military)\$"](around:6000,$a);
  nwr[man_made~"^(works|wastewater_plant|silo)\$"](around:6000,$a);
  nwr[industrial](around:6000,$a);
  nwr[power~"^(plant|substation)\$"](around:6000,$a);
  nwr[amenity~"^(school|hospital|clinic|doctors|fuel|marketplace|university|college)\$"](around:6000,$a);
  nwr[shop~"^(supermarket|convenience)\$"](around:6000,$a);
  nwr[historic=archaeological_site](around:3000,$a);
  nwr[aeroway=aerodrome](around:60000,$a);
);
out tags center qt;
way[power=line](around:600,$a);
out tags geom qt;
way[waterway~"^(river|stream|canal)\$"](around:1200,$a);
out tags geom qt;
way[building](around:1500,$a);
out tags center qt;
''';
  }

  static Future<List> _overpassGetir(double lat, double lon) async {
    Object? son;
    for (final adres in _overpass) {
      try {
        final r = await http
            .post(Uri.parse(adres),
                headers: {
                  'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)',
                  'Content-Type': 'application/x-www-form-urlencoded',
                },
                body: {'data': _sorgu(lat, lon)})
            .timeout(const Duration(seconds: 100));
        if (r.statusCode == 200) {
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          if (j is Map && j['elements'] is List) return j['elements'] as List;
        }
        son = 'sunucu yanıtı ${r.statusCode}';
      } catch (e) {
        son = e;
      }
    }
    throw Exception(son ?? 'yanıt yok');
  }

  static List<XY> _geom(Map e, Yerel y) {
    final g = e['geometry'];
    if (g is! List) return [];
    return g
        .whereType<Map>()
        .where((p) => p['lat'] != null && p['lon'] != null)
        .map((p) => y.xy((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
        .toList();
  }

  static XY? _nokta(Map e, Yerel y) {
    if (e['lat'] != null && e['lon'] != null) {
      return y.xy((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble());
    }
    final c = e['center'];
    if (c is Map && c['lat'] != null) {
      return y.xy((c['lat'] as num).toDouble(), (c['lon'] as num).toDouble());
    }
    return null;
  }

  static List<dynamic>? _kategori(Map<String, dynamic> t) {
    final landuse = t['landuse'], manMade = t['man_made'], power = t['power'];
    final amenity = t['amenity'];
    if (landuse == 'landfill') return ['Çöplük / döküm alanı', -1];
    if (landuse == 'quarry') return ['Maden / taş ocağı', -1];
    if (manMade == 'wastewater_plant') return ['Atık su arıtma tesisi', -1];
    if (landuse == 'military') return ['Askeri alan', -1];
    if (t['historic'] == 'archaeological_site') return ['Arkeolojik alan (sit riski)', -1];
    if (landuse == 'cemetery') return ['Mezarlık', 0];
    if (landuse == 'farmyard') return ['Çiftlik / hayvancılık alanı', 0];
    if (landuse == 'greenhouse_horticulture') return ['Seralar', 0];
    if (landuse == 'industrial' || t['industrial'] != null || manMade == 'works') {
      return ['Fabrika / sanayi', 0];
    }
    if (manMade == 'silo') return ['Silo', 0];
    if (power == 'plant') {
      final k = (t['plant:source'] ?? '').toString();
      if (k == 'solar') return ['Güneş enerjisi santrali', 0];
      if (k == 'wind') return ['Rüzgar santrali', 0];
      if (k == 'hydro') return ['Hidroelektrik santrali', 0];
      return ['Enerji santrali', 0];
    }
    if (power == 'substation') return ['Trafo merkezi', 1];
    if (t['aeroway'] == 'aerodrome') return ['Havalimanı', 1];
    if (amenity == 'school') return ['Okul', 1];
    if (amenity == 'university' || amenity == 'college') return ['Üniversite', 1];
    if (amenity == 'hospital') return ['Hastane', 1];
    if (amenity == 'clinic' || amenity == 'doctors') return ['Sağlık ocağı', 1];
    if (amenity == 'fuel') return ['Akaryakıt istasyonu', 1];
    if (amenity == 'marketplace') return ['Pazar yeri', 1];
    if (t['shop'] != null) return ['Market', 1];
    return null;
  }

  // ------------------------------------------------ OSRM
  static Future<void> _rota(double lat, double lon, List<Map<String, dynamic>> yerler) async {
    final koordinat = [
      '${lon.toStringAsFixed(6)},${lat.toStringAsFixed(6)}',
      ...yerler.map((m) =>
          '${(m['lon'] as double).toStringAsFixed(6)},${(m['lat'] as double).toStringAsFixed(6)}'),
    ].join(';');
    final r = await http.get(
        Uri.parse(
            'https://router.project-osrm.org/table/v1/driving/$koordinat?sources=0&annotations=duration,distance'),
        headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
    final j = jsonDecode(r.body);
    final sure = (j['durations'] as List).first as List;
    final mesafe = (j['distances'] as List).first as List;
    for (var i = 0; i < yerler.length; i++) {
      final su = sure[i + 1], me = mesafe[i + 1];
      if (su is num) yerler[i]['dk'] = su / 60.0;
      if (me is num) yerler[i]['yolM'] = me.toDouble();
    }
  }

  // ------------------------------------------------ eğim
  static Future<List<double?>> _opentopo(String veri, List<LatLng> ll) async {
    final loc = ll
        .map((p) => '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}')
        .join('|');
    final r = await http
        .get(Uri.parse('https://api.opentopodata.org/v1/$veri?locations=$loc'))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('OpenTopoData yanıtı ${r.statusCode}');
    final j = jsonDecode(r.body);
    return (j['results'] as List)
        .map((e) => (e['elevation'] as num?)?.toDouble())
        .toList();
  }

  static Future<Map<String, dynamic>> _egim(
      Yerel y, List<List<XY>> parsel, String? googleAnahtar) async {
    final tum = parsel.expand((p) => p).toList();
    double minX = double.infinity, maxX = -double.infinity;
    double minY = double.infinity, maxY = -double.infinity;
    for (final p in tum) {
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.y);
      maxY = math.max(maxY, p.y);
    }
    final genislik = math.max(maxX - minX, maxY - minY);
    final darlik = math.min(maxX - minX, maxY - minY);
    final google = googleAnahtar != null && googleAnahtar.trim().isNotEmpty;
    final cozunurluk = google ? 30.0 : 25.0;

    var noktalar = <XY>[];
    final adim = math.max(8.0, genislik / 9);
    for (var x = minX; x <= maxX + 0.01; x += adim) {
      for (var yy = minY; yy <= maxY + 0.01; yy += adim) {
        final p = XY(x, yy);
        if (parselIcinde(p, parsel)) noktalar.add(p);
      }
    }
    noktalar.addAll(tum);
    if (noktalar.length > 100) {
      final k = (noktalar.length / 100).ceil();
      noktalar = [for (var i = 0; i < noktalar.length; i += k) noktalar[i]];
    }
    final ll = noktalar.map(y.geri).toList();

    List<double?> z;
    String kaynak;
    if (google) {
      final loc = ll
          .map((p) => '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}')
          .join('|');
      final r = await http
          .get(Uri.parse(
              'https://maps.googleapis.com/maps/api/elevation/json?locations=$loc&key=${googleAnahtar!.trim()}'))
          .timeout(const Duration(seconds: 30));
      final j = jsonDecode(r.body);
      if (j['status'] != 'OK') {
        throw Exception('Google: ${j['status']} ${j['error_message'] ?? ''}');
      }
      z = (j['results'] as List).map((e) => (e['elevation'] as num?)?.toDouble()).toList();
      kaynak = 'Google Elevation';
    } else {
      z = await _opentopo('eudem25m', ll);
      kaynak = 'EU-DEM 25 m (OpenTopoData)';
      if (z.any((e) => e == null)) {
        await Future.delayed(const Duration(milliseconds: 1200));
        z = await _opentopo('srtm30m', ll);
        kaynak = 'SRTM 30 m (OpenTopoData)';
      }
    }
    final pts = <XY>[];
    final zz = <double>[];
    for (var i = 0; i < z.length && i < noktalar.length; i++) {
      final v = z[i];
      if (v != null) {
        pts.add(noktalar[i]);
        zz.add(v);
      }
    }
    if (zz.length < 3) throw Exception('yükseklik verisi gelmedi');

    double sxx = 0, sxy = 0, syy = 0, sx = 0, sy = 0, sz = 0, sxz = 0, syz = 0;
    final n = zz.length.toDouble();
    for (var i = 0; i < zz.length; i++) {
      final p = pts[i];
      sxx += p.x * p.x;
      sxy += p.x * p.y;
      syy += p.y * p.y;
      sx += p.x;
      sy += p.y;
      sz += zz[i];
      sxz += p.x * zz[i];
      syz += p.y * zz[i];
    }
    double det3(List<double> m) =>
        m[0] * (m[4] * m[8] - m[5] * m[7]) -
        m[1] * (m[3] * m[8] - m[5] * m[6]) +
        m[2] * (m[3] * m[7] - m[4] * m[6]);
    final d = det3([sxx, sxy, sx, sxy, syy, sy, sx, sy, n]);
    double a = 0, b = 0;
    if (d.abs() > 1e-9) {
      a = det3([sxz, sxy, sx, syz, syy, sy, sz, sy, n]) / d;
      b = det3([sxx, sxz, sx, sxy, syz, sy, sx, sz, n]) / d;
    }
    final yuzde = math.sqrt(a * a + b * b) * 100;
    final azimut = (math.atan2(-a, -b) * 180 / math.pi + 360) % 360;
    const yonler = [
      'kuzey', 'kuzeydoğu', 'doğu', 'güneydoğu',
      'güney', 'güneybatı', 'batı', 'kuzeybatı'
    ];
    final yon = yonler[((azimut + 22.5) % 360 ~/ 45)];
    var iMin = 0, iMax = 0;
    for (var i = 1; i < zz.length; i++) {
      if (zz[i] < zz[iMin]) iMin = i;
      if (zz[i] > zz[iMax]) iMax = i;
    }
    final enAlcak = y.geri(pts[iMin]), enYuksek = y.geri(pts[iMax]);
    String guven;
    if (darlik < cozunurluk * 2) {
      guven = 'Zayıf: parsel bu veri için dar (${cozunurluk.round()} m çözünürlük). Google Earth\'te kontrol et.';
    } else if (darlik < cozunurluk * 5) {
      guven = 'Orta: genel eğimi verir, küçük çukur ve tümsekleri göstermez.';
    } else {
      guven = 'İyi: parsel bu veri için yeterince büyük.';
    }
    return {
      'yuzde': yuzde,
      'baki': yuzde < 2 ? 'düz' : yon,
      'fark': zz[iMax] - zz[iMin],
      'rakim': sz / n,
      'enYuksek': {'z': zz[iMax], 'lat': enYuksek.latitude, 'lon': enYuksek.longitude},
      'enAlcak': {'z': zz[iMin], 'lat': enAlcak.latitude, 'lon': enAlcak.longitude},
      'nokta': zz.length,
      'kaynak': kaynak,
      'guven': guven,
    };
  }

  // ------------------------------------------------ uyarılar
  static void _uyarilar(Map<String, dynamic> s) {
    final u = <String>[];
    final e = s['erisim'] as Map? ?? const {};
    switch (e['durum']) {
      case 'fiili':
        u.add('Parsele giden yol kadastro yolu değil, başkasının parselinden geçiyor (fiili yol). Yol hakkı tapuda yok.');
        break;
      case 'yok':
        u.add('Parselin kadastro yoluna cephesi yok ve yanında haritada yol görünmüyor.');
        break;
    }
    final hat = s['hat'];
    if (hat is num && hat < 50) {
      u.add(hat == 0
          ? 'Parselin üzerinden elektrik hattı geçiyor.'
          : 'Elektrik hattı parsele ${hat.round()} m mesafede.');
    }
    final dere = s['dere'] as Map?;
    if (dere != null && (dere['m'] as num) < 100) {
      u.add('Dere/kanal parsele ${(dere['m'] as num).round()} m mesafede; sel riskine bak.');
    }
    for (final c in (s['cevre'] as List? ?? const [])) {
      final m = (c['m'] as num).toDouble();
      final tur = c['tur'] as String;
      if (tur.startsWith('Arkeolojik') && m < 1000) {
        u.add('${m.round()} m içinde arkeolojik alan var: tapu beyanlarında sit kaydına mutlaka bak.');
      }
      if ((tur.startsWith('Çöplük') || tur.startsWith('Maden') || tur.startsWith('Atık')) && m < 2000) {
        u.add('$tur: ${m.round()} m.');
      }
    }
    final egim = s['egim'] as Map?;
    if (egim != null && (egim['yuzde'] as num) > 15) {
      u.add('Eğim yüksek: yaklaşık %${(egim['yuzde'] as num).round()}.');
    }
    s['uyarilar'] = u;
  }
}
