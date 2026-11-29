// Parsel çevre analizi: yol, yerleşim, merkezler, çevre, eğim.
// Veri: OpenStreetMap (Overpass), OSRM rota servisi, Open-Meteo / Google yükseklik.
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

// ---------------------------------------------------------------- yardımcı
String trKucuk(String s) =>
    s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();

/// GeoJSON geometrisinden dış halkaları çıkarır.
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

class XY {
  final double x, y;
  const XY(this.x, this.y);
}

/// Parsel merkezine göre yerel metre koordinatı.
class Yerel {
  final double lat0, lon0, kx, ky;
  Yerel(this.lat0, this.lon0)
      : kx = 111320.0 * math.cos(lat0 * math.pi / 180),
        ky = 110574.0;
  XY xy(double lat, double lon) => XY((lon - lon0) * kx, (lat - lat0) * ky);
  XY p(LatLng l) => xy(l.latitude, l.longitude);
  LatLng geri(XY p) => LatLng(lat0 + p.y / ky, lon0 + p.x / kx);
}

double _uzak(XY a, XY b) =>
    math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

double noktaDogruParcasi(XY p, XY a, XY b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final l2 = dx * dx + dy * dy;
  if (l2 < 1e-9) return _uzak(p, a);
  var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2;
  t = t.clamp(0.0, 1.0);
  return _uzak(p, XY(a.x + t * dx, a.y + t * dy));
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

/// Noktanın parsel(ler)e uzaklığı; içindeyse 0.
double noktaParsel(XY p, List<List<XY>> parsel) {
  var enKucuk = double.infinity;
  for (final poly in parsel) {
    if (poly.length < 3) continue;
    if (icinde(p, poly)) return 0;
    for (var i = 0; i < poly.length; i++) {
      enKucuk = math.min(
          enKucuk, noktaDogruParcasi(p, poly[i], poly[(i + 1) % poly.length]));
    }
  }
  return enKucuk;
}

/// Çizginin (yol, hat, dere) parsele uzaklığı.
double cizgiParsel(List<XY> cizgi, List<List<XY>> parsel) {
  var enKucuk = double.infinity;
  for (final p in cizgi) {
    enKucuk = math.min(enKucuk, noktaParsel(p, parsel));
    if (enKucuk == 0) return 0;
  }
  for (final poly in parsel) {
    for (final q in poly) {
      for (var i = 0; i + 1 < cizgi.length; i++) {
        enKucuk = math.min(enKucuk, noktaDogruParcasi(q, cizgi[i], cizgi[i + 1]));
      }
    }
  }
  return enKucuk;
}

/// Alanın (yerleşik alan) parsele uzaklığı.
double alanParsel(List<XY> alan, List<List<XY>> parsel) {
  if (alan.length < 3) return cizgiParsel(alan, parsel);
  for (final poly in parsel) {
    for (final q in poly) {
      if (icinde(q, alan)) return 0;
    }
  }
  final kapali = [...alan, alan.first];
  return cizgiParsel(kapali, parsel);
}

// ---------------------------------------------------------------- şekil
/// Şekli tek satırda değerlendirir.
Map<String, dynamic> sekilOzeti(List<List<LatLng>> rings) {
  final tum = rings.expand((r) => r).toList();
  if (tum.length < 3) return {};
  final lat0 = tum.map((p) => p.latitude).reduce((a, b) => a + b) / tum.length;
  final lon0 =
      tum.map((p) => p.longitude).reduce((a, b) => a + b) / tum.length;
  final y = Yerel(lat0, lon0);
  double alan = 0;
  final noktalar = <XY>[];
  for (final r in rings) {
    final pts = r.map(y.p).toList();
    if (pts.length > 1 &&
        pts.first.x == pts.last.x &&
        pts.first.y == pts.last.y) {
      pts.removeLast();
    }
    if (pts.length < 3) continue;
    double a = 0;
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i], q = pts[(i + 1) % pts.length];
      a += p.x * q.y - q.x * p.y;
    }
    alan += a.abs() / 2;
    noktalar.addAll(pts);
  }
  if (noktalar.length < 3 || alan <= 0) return {};
  // dışbükey örtü
  final s = [...noktalar]
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  double cross(XY o, XY a, XY b) =>
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  final alt = <XY>[], ust = <XY>[];
  for (final p in s) {
    while (alt.length >= 2 && cross(alt[alt.length - 2], alt.last, p) <= 0) {
      alt.removeLast();
    }
    alt.add(p);
  }
  for (final p in s.reversed) {
    while (ust.length >= 2 && cross(ust[ust.length - 2], ust.last, p) <= 0) {
      ust.removeLast();
    }
    ust.add(p);
  }
  final ortu = [
    ...alt.sublist(0, alt.length - 1),
    ...ust.sublist(0, ust.length - 1)
  ];
  double enKucuk = double.infinity, uzun = 0, kisa = 0;
  for (var i = 0; i < ortu.length; i++) {
    final p = ortu[i], q = ortu[(i + 1) % ortu.length];
    final dx = q.x - p.x, dy = q.y - p.y;
    final l = math.sqrt(dx * dx + dy * dy);
    if (l < 1e-9) continue;
    final ux = dx / l, uy = dy / l;
    double minU = double.infinity, maxU = -double.infinity;
    double minV = double.infinity, maxV = -double.infinity;
    for (final r in ortu) {
      final u = r.x * ux + r.y * uy;
      final v = -r.x * uy + r.y * ux;
      minU = math.min(minU, u);
      maxU = math.max(maxU, u);
      minV = math.min(minV, v);
      maxV = math.max(maxV, v);
    }
    final w = maxU - minU, h = maxV - minV;
    if (w * h < enKucuk) {
      enKucuk = w * h;
      uzun = math.max(w, h);
      kisa = math.min(w, h);
    }
  }
  final dolgu = enKucuk > 0 ? alan / enKucuk : 0.0;
  final oran = kisa > 0 ? uzun / kisa : 99.0;
  String etiket;
  int seviye; // 3 iyi, 2 orta, 1 zayıf
  if (dolgu >= 0.85 && oran <= 3) {
    etiket = 'Düzgün, dikdörtgene yakın';
    seviye = 3;
  } else if (dolgu >= 0.85) {
    etiket = 'Düzgün ama ince uzun';
    seviye = 2;
  } else if (dolgu >= 0.7) {
    etiket = oran > 3 ? 'Biraz düzensiz ve ince uzun' : 'Biraz düzensiz';
    seviye = 2;
  } else {
    etiket = 'Düzensiz, girintili çıkıntılı';
    seviye = 1;
  }
  return {
    'etiket': etiket,
    'seviye': seviye,
    'uzun': uzun,
    'kisa': kisa,
    'alan': alan,
    'merkezLat': lat0,
    'merkezLon': lon0,
  };
}

// ---------------------------------------------------------------- analiz
typedef DurumBildir = void Function(String);

class Analiz {
  static const _overpass = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
  ];

  static const _anaYol = {
    'motorway', 'trunk', 'primary', 'secondary', 'tertiary',
    'motorway_link', 'trunk_link', 'primary_link', 'secondary_link',
    'tertiary_link',
  };
  static const _asfaltYuzey = {'asphalt', 'paved', 'concrete'};

  static const _yolAdi = {
    'motorway': 'Otoyol',
    'trunk': 'Devlet yolu',
    'primary': 'Ana yol',
    'secondary': 'İl yolu',
    'tertiary': 'Bağlantı yolu',
    'unclassified': 'Köy yolu',
    'residential': 'Mahalle sokağı',
    'track': 'Tarla yolu',
    'service': 'Servis yolu',
    'road': 'Yol',
    'living_street': 'Sokak',
  };

  static Future<Map<String, dynamic>> calistir({
    required List<List<LatLng>> rings,
    required String ilAd,
    required String ilceAd,
    String? googleAnahtar,
    DurumBildir? durum,
  }) async {
    final sonuc = <String, dynamic>{
      'zaman': DateTime.now().toIso8601String(),
      'hatalar': <String>[],
    };
    final tum = rings.expand((r) => r).toList();
    if (tum.length < 3) {
      (sonuc['hatalar'] as List).add('Parsel çizimi yok, analiz yapılamadı.');
      return sonuc;
    }
    final lat0 = tum.map((p) => p.latitude).reduce((a, b) => a + b) / tum.length;
    final lon0 = tum.map((p) => p.longitude).reduce((a, b) => a + b) / tum.length;
    final y = Yerel(lat0, lon0);
    final parsel = rings.map((r) => r.map(y.p).toList()).toList();

    // 1) OpenStreetMap
    durum?.call('Yollar, köyler ve çevre haritadan alınıyor...');
    List<Map<String, dynamic>> yerlesimler = [];
    try {
      final el = await _overpassGetir(lat0, lon0);
      yerlesimler = _isle(el, y, parsel, sonuc, ilAd, ilceAd);
    } catch (e) {
      (sonuc['hatalar'] as List)
          .add('Harita verisi alınamadı (OpenStreetMap): $e');
    }

    // 2) Araçla mesafe
    if (yerlesimler.isNotEmpty) {
      durum?.call('Araçla mesafeler hesaplanıyor...');
      try {
        await _rota(lat0, lon0, yerlesimler);
      } catch (e) {
        (sonuc['hatalar'] as List)
            .add('Araçla mesafe alınamadı, kuş uçuşu gösteriliyor: $e');
      }
      sonuc['merkezler'] = yerlesimler;
    }

    // 3) Eğim
    durum?.call('Eğim hesaplanıyor...');
    try {
      sonuc['egim'] = await _egim(y, parsel, googleAnahtar);
    } catch (e) {
      (sonuc['hatalar'] as List).add('Eğim hesaplanamadı: $e');
    }

    _uyarilar(sonuc);
    return sonuc;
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
node[place~"^(village|hamlet|town|suburb|neighbourhood|quarter|isolated_dwelling)\$"](around:25000,$a);
out tags qt;
node[place~"^(city|town)\$"](around:200000,$a);
out tags qt;
(
  nwr[landuse~"^(industrial|quarry|landfill|farmyard|greenhouse_horticulture|cemetery|military)\$"](around:6000,$a);
  nwr[man_made~"^(works|wastewater_plant|silo)\$"](around:6000,$a);
  nwr[industrial](around:6000,$a);
  nwr[power~"^(plant|substation)\$"](around:6000,$a);
  nwr[amenity~"^(school|hospital|clinic|doctors|fuel|marketplace|university|college)\$"](around:6000,$a);
  nwr[shop~"^(supermarket|convenience)\$"](around:6000,$a);
  nwr[historic=archaeological_site](around:3000,$a);
  nwr[building~"^(farm_auxiliary|barn|cowshed|stable|sty|greenhouse|industrial|warehouse)\$"](around:3000,$a);
  nwr[aeroway=aerodrome](around:60000,$a);
  nwr[landuse~"^(orchard|vineyard)\$"](around:2000,$a);
);
out tags center qt;
way[power=line](around:600,$a);
out tags geom qt;
way[waterway~"^(river|stream|canal)\$"](around:1200,$a);
out tags geom qt;
way[building](around:1000,$a);
out center qt;
way[landuse=residential](around:4000,$a);
out geom qt;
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
        .map((p) =>
            y.xy((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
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

  static List<Map<String, dynamic>> _isle(List el, Yerel y,
      List<List<XY>> parsel, Map<String, dynamic> sonuc, String ilAd,
      String ilceAd) {
    Map<String, dynamic>? asfalt, herhangi;
    final yerler = <Map<String, dynamic>>[];
    final cevre = <Map<String, dynamic>>[];
    var b250 = 0, b500 = 0, b1000 = 0;
    var enYakinBina = double.infinity;
    var yerlesikAlan = double.infinity;
    var hat = double.infinity, dere = double.infinity;
    String? dereAd;
    final gorulenYer = <String>{};

    for (final ham in el) {
      if (ham is! Map) continue;
      final e = ham;
      final tags = (e['tags'] is Map) ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
      final tip = e['type'];

      // yollar
      final hw = tags['highway'];
      if (tip == 'way' && hw is String) {
        final cizgi = _geom(e, y);
        if (cizgi.isEmpty) continue;
        final d = cizgiParsel(cizgi, parsel);
        final ad = (tags['ref'] ?? tags['name'] ?? '').toString();
        final yuzey = (tags['surface'] ?? '').toString();
        final kayit = {
          'm': d,
          'ad': ad,
          'tur': _yolAdi[hw] ?? 'Yol',
          'yuzey': yuzey,
        };
        final asfaltMi = _anaYol.contains(hw) || _asfaltYuzey.contains(yuzey);
        if (asfaltMi && (asfalt == null || d < (asfalt['m'] as double))) {
          asfalt = kayit;
        }
        if (herhangi == null || d < (herhangi['m'] as double)) {
          herhangi = kayit;
        }
        continue;
      }

      // yerleşim noktaları
      final place = tags['place'];
      if (tip == 'node' && place is String) {
        final ad = (tags['name:tr'] ?? tags['name'] ?? '').toString();
        if (ad.isEmpty) continue;
        final anahtar = '$place|$ad';
        if (gorulenYer.contains(anahtar)) continue;
        gorulenYer.add(anahtar);
        final p = _nokta(e, y);
        if (p == null) continue;
        yerler.add({
          'ad': ad,
          'place': place,
          'kusM': noktaParsel(p, parsel),
          'lat': (e['lat'] as num).toDouble(),
          'lon': (e['lon'] as num).toDouble(),
          'nufus': tags['population'],
        });
        continue;
      }

      // enerji hattı
      if (tags['power'] == 'line' && tip == 'way') {
        final c = _geom(e, y);
        if (c.isNotEmpty) hat = math.min(hat, cizgiParsel(c, parsel));
        continue;
      }
      // dere
      if (tags['waterway'] is String && tip == 'way') {
        final c = _geom(e, y);
        if (c.isNotEmpty) {
          final d = cizgiParsel(c, parsel);
          if (d < dere) {
            dere = d;
            dereAd = tags['name']?.toString();
          }
        }
        continue;
      }
      // yerleşik alan
      if (tags['landuse'] == 'residential' && tip == 'way' && e['geometry'] is List) {
        final a = _geom(e, y);
        if (a.isNotEmpty) yerlesikAlan = math.min(yerlesikAlan, alanParsel(a, parsel));
        continue;
      }

      final p = _nokta(e, y);
      if (p == null) continue;
      final d = noktaParsel(p, parsel);

      // binalar
      final bina = tags['building'];
      if (tip == 'way' && bina != null) {
        if (d <= 250) b250++;
        if (d <= 500) b500++;
        if (d <= 1000) b1000++;
        if (d < enYakinBina) enYakinBina = d;
      }

      final kat = _kategori(tags);
      if (kat != null) {
        final ad = (tags['name'] ?? tags['operator'] ?? '').toString();
        cevre.add({'tur': kat[0], 'isaret': kat[1], 'ad': ad, 'm': d});
      }
    }

    sonuc['yol'] = {
      if (asfalt != null) 'asfalt': asfalt,
      if (herhangi != null) 'herhangi': herhangi,
    };
    sonuc['binalar'] = {
      '250': b250,
      '500': b500,
      '1000': b1000,
      if (enYakinBina.isFinite) 'enYakin': enYakinBina,
    };
    if (yerlesikAlan.isFinite) sonuc['yerlesikAlan'] = yerlesikAlan;
    if (hat.isFinite) sonuc['hat'] = hat;
    if (dere.isFinite) {
      sonuc['dere'] = {'m': dere, if (dereAd != null) 'ad': dereAd};
    }

    // çevre: aynı tür+ad tekrarlarını at, yakından uzağa sırala
    cevre.sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));
    final tekil = <String>{};
    final cevreSon = <Map<String, dynamic>>[];
    final turSayisi = <String, int>{};
    for (final c in cevre) {
      final k = '${c['tur']}|${c['ad']}';
      if (c['ad'] != '' && tekil.contains(k)) continue;
      tekil.add(k);
      final n = (turSayisi[c['tur']] ?? 0) + 1;
      turSayisi[c['tur'] as String] = n;
      if (n > 4) continue; // her türden en yakın 4
      cevreSon.add(c);
    }
    sonuc['cevre'] = cevreSon.take(30).toList();

    // merkezler: köy, ilçe merkezi, il merkezi, en yakın şehirler
    final secilen = <Map<String, dynamic>>[];
    void ekle(Map<String, dynamic>? m, String etiket) {
      if (m == null) return;
      if (secilen.any((s) => s['ad'] == m['ad'] && s['place'] == m['place'])) return;
      secilen.add({...m, 'etiket': etiket});
    }

    yerler.sort((a, b) => (a['kusM'] as double).compareTo(b['kusM'] as double));
    final koyler = yerler
        .where((m) => {'village', 'hamlet', 'suburb', 'neighbourhood', 'quarter', 'isolated_dwelling'}.contains(m['place']))
        .toList();
    if (koyler.isNotEmpty) ekle(koyler.first, 'En yakın yerleşim');
    final buyuk = yerler.where((m) => m['place'] == 'town' || m['place'] == 'city').toList();
    final ilce = trKucuk(ilceAd);
    final il = trKucuk(ilAd);
    Map<String, dynamic>? ilceMerkez, ilMerkez;
    for (final m in buyuk) {
      final ad = trKucuk(m['ad'] as String);
      if (ilceMerkez == null && ilce != 'merkez' && ad == ilce) ilceMerkez = m;
      if (ilMerkez == null && ad == il) ilMerkez = m;
    }
    ekle(ilceMerkez, 'İlçe merkezi');
    ekle(ilMerkez, 'İl merkezi');
    final kasabalar = buyuk.where((m) => m['place'] == 'town').toList();
    if (kasabalar.isNotEmpty) ekle(kasabalar.first, 'En yakın ilçe/kasaba');
    final sehirler = buyuk.where((m) => m['place'] == 'city').toList();
    for (final s in sehirler.take(3)) {
      ekle(s, 'Büyük şehir');
    }
    return secilen;
  }

  /// [tür etiketi, işaret: 1 artı, -1 eksi, 0 nötr]
  static List<dynamic>? _kategori(Map<String, dynamic> t) {
    final landuse = t['landuse'], manMade = t['man_made'], power = t['power'];
    final amenity = t['amenity'], building = t['building'];
    if (landuse == 'landfill') return ['Çöplük / döküm alanı', -1];
    if (landuse == 'quarry') return ['Maden / taş ocağı', -1];
    if (manMade == 'wastewater_plant') return ['Atık su arıtma', -1];
    if (landuse == 'military') return ['Askeri alan', -1];
    if (t['historic'] == 'archaeological_site') return ['Arkeolojik alan (sit riski)', -1];
    if (landuse == 'cemetery') return ['Mezarlık', 0];
    if ({'cowshed', 'stable', 'sty', 'barn'}.contains(building) || landuse == 'farmyard') {
      return ['Hayvancılık / çiftlik', 0];
    }
    if (building == 'greenhouse' || landuse == 'greenhouse_horticulture') return ['Sera', 0];
    if (landuse == 'orchard') return ['Meyve bahçesi / zeytinlik', 0];
    if (landuse == 'vineyard') return ['Bağ', 0];
    if (landuse == 'industrial' || t['industrial'] != null || manMade == 'works' ||
        building == 'industrial' || building == 'warehouse') {
      return ['Sanayi / fabrika', 0];
    }
    if (manMade == 'silo') return ['Silo', 0];
    if (power == 'plant') {
      final kaynak = (t['plant:source'] ?? '').toString();
      if (kaynak == 'solar') return ['Güneş enerjisi santrali', 0];
      if (kaynak == 'wind') return ['Rüzgar santrali', 0];
      return ['Enerji santrali', 0];
    }
    if (power == 'substation') return ['Trafo merkezi', 1];
    if (t['aeroway'] == 'aerodrome') return ['Havalimanı', 1];
    if (amenity == 'school') return ['Okul', 1];
    if (amenity == 'university' || amenity == 'college') return ['Üniversite / yüksekokul', 1];
    if (amenity == 'hospital') return ['Hastane', 1];
    if (amenity == 'clinic' || amenity == 'doctors') return ['Sağlık ocağı', 1];
    if (amenity == 'fuel') return ['Akaryakıt', 1];
    if (amenity == 'marketplace') return ['Pazar yeri', 1];
    if (t['shop'] != null) return ['Market', 1];
    return null;
  }

  // ------------------------------------------------ OSRM
  static Future<void> _rota(
      double lat, double lon, List<Map<String, dynamic>> yerler) async {
    final koordinat = [
      '${lon.toStringAsFixed(6)},${lat.toStringAsFixed(6)}',
      ...yerler.map((m) =>
          '${(m['lon'] as double).toStringAsFixed(6)},${(m['lat'] as double).toStringAsFixed(6)}'),
    ].join(';');
    final url =
        'https://router.project-osrm.org/table/v1/driving/$koordinat?sources=0&annotations=duration,distance';
    final r = await http.get(Uri.parse(url), headers: {
      'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'
    }).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
    final j = jsonDecode(r.body);
    final sure = (j['durations'] as List).first as List;
    final mesafe = (j['distances'] as List).first as List;
    for (var i = 0; i < yerler.length; i++) {
      final s = sure[i + 1], m = mesafe[i + 1];
      if (s is num) yerler[i]['dk'] = s / 60.0;
      if (m is num) yerler[i]['yolM'] = m.toDouble();
    }
  }

  // ------------------------------------------------ Eğim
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
    final kullanGoogle = googleAnahtar != null && googleAnahtar.trim().isNotEmpty;
    final cozunurluk = kullanGoogle ? 30.0 : 90.0;

    var noktalar = <XY>[];
    final adim = math.max(cozunurluk / 3, genislik / 9);
    for (var x = minX; x <= maxX + 0.01; x += adim) {
      for (var yy = minY; yy <= maxY + 0.01; yy += adim) {
        final p = XY(x, yy);
        if (parsel.any((poly) => poly.length >= 3 && icinde(p, poly))) {
          noktalar.add(p);
        }
      }
    }
    noktalar.addAll(tum);
    var cevreEgimi = false;
    if (genislik < cozunurluk * 2 || noktalar.length < 9) {
      // parsel çok küçük: çevresindeki arazinin eğimi ölçülür
      cevreEgimi = true;
      final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
      final a = cozunurluk;
      noktalar = [
        for (var i = -1; i <= 1; i++)
          for (var j = -1; j <= 1; j++) XY(cx + i * a, cy + j * a)
      ];
    }
    if (noktalar.length > 100) {
      final k = (noktalar.length / 100).ceil();
      noktalar = [for (var i = 0; i < noktalar.length; i += k) noktalar[i]];
    }
    final ll = noktalar.map(y.geri).toList();

    List<double> z;
    String kaynak;
    if (kullanGoogle) {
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
      z = (j['results'] as List)
          .map((e) => (e['elevation'] as num).toDouble())
          .toList();
      kaynak = 'Google yükseklik verisi';
    } else {
      final lat = ll.map((p) => p.latitude.toStringAsFixed(6)).join(',');
      final lon = ll.map((p) => p.longitude.toStringAsFixed(6)).join(',');
      final r = await http
          .get(Uri.parse(
              'https://api.open-meteo.com/v1/elevation?latitude=$lat&longitude=$lon'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
      final j = jsonDecode(r.body);
      z = (j['elevation'] as List).map((e) => (e as num).toDouble()).toList();
      kaynak = 'Copernicus 90 m (Open-Meteo)';
    }
    if (z.length != noktalar.length || z.length < 3) {
      throw Exception('yükseklik verisi eksik geldi');
    }

    // düzlem uydur: z = a*x + b*y + c
    double sxx = 0, sxy = 0, syy = 0, sx = 0, sy = 0, sz = 0, sxz = 0, syz = 0;
    final n = z.length.toDouble();
    for (var i = 0; i < z.length; i++) {
      final p = noktalar[i];
      sxx += p.x * p.x;
      sxy += p.x * p.y;
      syy += p.y * p.y;
      sx += p.x;
      sy += p.y;
      sz += z[i];
      sxz += p.x * z[i];
      syz += p.y * z[i];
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
    final minZ = z.reduce(math.min), maxZ = z.reduce(math.max);
    return {
      'yuzde': yuzde,
      'baki': yuzde < 2 ? 'düz' : yon,
      'fark': maxZ - minZ,
      'rakim': sz / n,
      'kaynak': kaynak,
      'cevreEgimi': cevreEgimi,
    };
  }

  // ------------------------------------------------ uyarılar
  static void _uyarilar(Map<String, dynamic> s) {
    final u = <String>[];
    final yol = s['yol'] as Map?;
    final herhangi = yol?['herhangi'] as Map?;
    if (herhangi == null) {
      u.add('1,5 km içinde haritada kayıtlı yol yok.');
    } else if ((herhangi['m'] as double) > 30) {
      u.add('Parsele bitişik yol görünmüyor (en yakın yol ${(herhangi['m'] as double).round()} m). Kadastro yolu var mı kontrol et.');
    }
    final hat = s['hat'];
    if (hat is double && hat < 50) {
      u.add(hat == 0
          ? 'Parselin üzerinden elektrik hattı geçiyor.'
          : 'Elektrik hattı parsele ${hat.round()} m mesafede.');
    }
    final dere = s['dere'] as Map?;
    if (dere != null && (dere['m'] as double) < 100) {
      u.add('Dere/kanal parsele ${(dere['m'] as double).round()} m mesafede; sel riskine bak.');
    }
    for (final c in (s['cevre'] as List? ?? const [])) {
      final m = c['m'] as double;
      final tur = c['tur'] as String;
      if (tur.startsWith('Arkeolojik') && m < 1000) {
        u.add('${m.round()} m içinde arkeolojik alan var: tapu beyanlarında sit kaydına mutlaka bak.');
      }
      if ((tur.startsWith('Çöplük') || tur.startsWith('Maden') || tur.startsWith('Atık')) && m < 2000) {
        u.add('$tur ${m.round()} m mesafede.');
      }
      if (tur.startsWith('Hayvancılık') && m < 300) {
        u.add('Hayvancılık/çiftlik ${m.round()} m mesafede (koku, sinek).');
      }
    }
    final egim = s['egim'] as Map?;
    if (egim != null && (egim['yuzde'] as double) > 15) {
      u.add('Eğim yüksek: yaklaşık %${(egim['yuzde'] as double).round()}.');
    }
    s['uyarilar'] = u;
  }
}
