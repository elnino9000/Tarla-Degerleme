// Harita sunucuları (Overpass) yanıt vermezse yedek kaynak: OpenFreeMap vektör karoları.
// Aynı OpenStreetMap verisi, sorgu çalıştırmadan hazır dosya olarak gelir (önbellekten, yoğunluk sorunu yok).
// Karolar çözülür ve Overpass kaydı biçimine çevrilir: analiz kodu aynı döngüyle işler.
// Bu kaynakta elektrik hatları / boru hatları yoktur; o bilgiler yalnızca harita sunucularından gelir.
import 'dart:convert';
import 'dart:io' show GZipCodec;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class VektorKaro {
  static String? _sablon;

  static Future<String> _adres() async {
    if (_sablon != null) return _sablon!;
    final r = await http
        .get(Uri.parse('https://tiles.openfreemap.org/planet'), headers: const {'User-Agent': 'TarlaAnaliz/1.0'})
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('karo listesi yanıtı ${r.statusCode}');
    final t = ((jsonDecode(r.body) as Map)['tiles'] as List).first as String;
    return _sablon = t;
  }

  // ---------------------------------------------------------------- protobuf (MVT) çözücü
  static (int, int) _varint(Uint8List b, int i) {
    var r = 0, k = 0;
    while (true) {
      final x = b[i++];
      r |= (x & 0x7f) << k;
      if (x < 0x80) return (r, i);
      k += 7;
    }
  }

  /// (alan no, tel tipi, değer): değer varint için int, uzunluklu için Uint8List, sabit için Uint8List
  static List<(int, int, Object)> _alanlar(Uint8List b) {
    final l = <(int, int, Object)>[];
    var i = 0;
    while (i < b.length) {
      final (k, j) = _varint(b, i);
      i = j;
      final f = k >> 3, w = k & 7;
      if (w == 0) {
        final (v, j2) = _varint(b, i);
        i = j2;
        l.add((f, w, v));
      } else if (w == 2) {
        final (n, j2) = _varint(b, i);
        i = j2;
        l.add((f, w, Uint8List.sublistView(b, i, i + n)));
        i += n;
      } else if (w == 1) {
        l.add((f, w, Uint8List.sublistView(b, i, i + 8)));
        i += 8;
      } else if (w == 5) {
        l.add((f, w, Uint8List.sublistView(b, i, i + 4)));
        i += 4;
      } else {
        break;
      }
    }
    return l;
  }

  static List<int> _paket(Uint8List b) {
    final r = <int>[];
    var i = 0;
    while (i < b.length) {
      final (v, j) = _varint(b, i);
      r.add(v);
      i = j;
    }
    return r;
  }

  static Object? _deger(Uint8List b) {
    for (final (f, _, v) in _alanlar(b)) {
      switch (f) {
        case 1:
          return utf8.decode(v as Uint8List, allowMalformed: true);
        case 2:
          return ByteData.sublistView(v as Uint8List).getFloat32(0, Endian.little);
        case 3:
          return ByteData.sublistView(v as Uint8List).getFloat64(0, Endian.little);
        case 4:
        case 5:
          return v as int;
        case 6:
          final n = v as int;
          return (n >> 1) ^ -(n & 1);
        case 7:
          return (v as int) != 0;
      }
    }
    return null;
  }

  /// Bir karonun katmanları: katman adı → [(özellikler, geometri tipi, parçalar [[(x,y)...]], kapsam)]
  static Map<String, List<(Map<String, Object?>, int, List<List<(double, double)>>, int)>> _coz(Uint8List b) {
    final sonuc = <String, List<(Map<String, Object?>, int, List<List<(double, double)>>, int)>>{};
    for (final (f, _, lb) in _alanlar(b)) {
      if (f != 3) continue;
      final katman = _alanlar(lb as Uint8List);
      var ad = '';
      var kapsam = 4096;
      final anahtar = <String>[], degerler = <Object?>[], ozellikler = <Uint8List>[];
      for (final (ff, _, v) in katman) {
        if (ff == 1) ad = utf8.decode(v as Uint8List);
        if (ff == 2) ozellikler.add(v as Uint8List);
        if (ff == 3) anahtar.add(utf8.decode(v as Uint8List));
        if (ff == 4) degerler.add(_deger(v as Uint8List));
        if (ff == 5) kapsam = v as int;
      }
      final liste = sonuc.putIfAbsent(ad, () => []);
      for (final fb in ozellikler) {
        var tip = 0;
        var etiket = <int>[], geo = <int>[];
        for (final (ff, _, v) in _alanlar(fb)) {
          if (ff == 2) etiket = _paket(v as Uint8List);
          if (ff == 3) tip = v as int;
          if (ff == 4) geo = _paket(v as Uint8List);
        }
        final oz = <String, Object?>{
          for (var i = 0; i + 1 < etiket.length; i += 2)
            if (etiket[i] < anahtar.length && etiket[i + 1] < degerler.length) anahtar[etiket[i]]: degerler[etiket[i + 1]]
        };
        // geometri komutları: 1 MoveTo, 2 LineTo, 7 ClosePath; koordinatlar zigzag farklar
        final parcalar = <List<(double, double)>>[];
        var x = 0, y = 0, i = 0;
        List<(double, double)>? simdiki;
        while (i < geo.length) {
          final cmd = geo[i] & 7, adet = geo[i] >> 3;
          i++;
          if (cmd == 1 || cmd == 2) {
            for (var n = 0; n < adet && i + 1 < geo.length; n++) {
              final dx = (geo[i] >> 1) ^ -(geo[i] & 1), dy = (geo[i + 1] >> 1) ^ -(geo[i + 1] & 1);
              i += 2;
              x += dx;
              y += dy;
              if (cmd == 1) {
                simdiki = [];
                parcalar.add(simdiki);
              }
              simdiki?.add((x.toDouble(), y.toDouble()));
            }
          } else if (cmd == 7) {
            if (simdiki != null && simdiki.isNotEmpty) simdiki.add(simdiki.first);
          }
        }
        liste.add((oz, tip, parcalar, kapsam));
      }
    }
    return sonuc;
  }

  // ---------------------------------------------------------------- karo hesapları
  static int _tx(double lon, int z) => ((lon + 180) / 360 * (1 << z)).floor();
  static int _ty(double lat, int z) {
    final r = lat * math.pi / 180;
    return ((1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * (1 << z)).floor();
  }

  static (double, double) _latlon(int z, int tx, int ty, double x, double y, int kapsam) {
    final n = (1 << z).toDouble();
    final px = tx + x / kapsam, py = ty + y / kapsam;
    final lon = px / n * 360 - 180;
    final lat = math.atan(_sinh(math.pi * (1 - 2 * py / n))) * 180 / math.pi;
    return (lat, lon);
  }

  static double _sinh(double v) => (math.exp(v) - math.exp(-v)) / 2;

  static Future<Uint8List?> _karo(String sablon, int z, int x, int y) async {
    for (var deneme = 0; deneme < 2; deneme++) {
      try {
        final r = await http
            .get(Uri.parse(sablon.replaceAll('{z}', '$z').replaceAll('{x}', '$x').replaceAll('{y}', '$y')),
                headers: const {'User-Agent': 'TarlaAnaliz/1.0'})
            .timeout(const Duration(seconds: 25));
        if (r.statusCode == 204 || r.statusCode == 404) return Uint8List(0);
        if (r.statusCode != 200) continue;
        var b = r.bodyBytes;
        if (b.length > 2 && b[0] == 0x1f && b[1] == 0x8b) b = Uint8List.fromList(GZipCodec().decode(b));
        return b;
      } catch (_) {}
    }
    return null;
  }

  /// Bir noktanın çevresindeki karoları indirir (z14: [yakinM] içi her şey; z12: [uzakM] içi ana yollar ve yerleşimler)
  /// ve Overpass kaydı biçiminde döner. Hiç karo inmezse hata verir.
  static Future<List<Map<String, dynamic>>> ogeler(double lat, double lon,
      {double yakinM = 3200, double uzakM = 8500}) async {
    final sablon = await _adres();
    final sonuc = <Map<String, dynamic>>[];
    var inen = 0;
    for (final (z, yaricap, sadeceAna) in [(14, yakinM, false), (12, uzakM, true)]) {
      final dLat = yaricap / 110574.0, dLon = yaricap / (111320.0 * math.cos(lat * math.pi / 180));
      final x0 = _tx(lon - dLon, z), x1 = _tx(lon + dLon, z);
      final y0 = _ty(lat + dLat, z), y1 = _ty(lat - dLat, z);
      final isler = <Future<void>>[];
      for (var x = x0; x <= x1; x++) {
        for (var y = y0; y <= y1; y++) {
          isler.add(() async {
            final b = await _karo(sablon, z, x, y);
            if (b == null) return;
            inen++;
            if (b.isEmpty) return;
            _cevir(_coz(b), z, x, y, sadeceAna, sonuc, lat, lon);
          }());
        }
      }
      await Future.wait(isler);
    }
    if (inen == 0) throw Exception('harita karoları inmedi');
    return sonuc;
  }

  static const _anaYol = {'motorway', 'trunk', 'primary', 'secondary', 'tertiary'};

  static void _cevir(Map<String, List<(Map<String, Object?>, int, List<List<(double, double)>>, int)>> k, int z,
      int tx, int ty, bool sadeceAna, List<Map<String, dynamic>> sonuc, double lat0, double lon0) {
    List<Map<String, double>> noktalar(List<(double, double)> p, int kapsam) => [
          for (final (x, y) in p)
            () {
              final (la, lo) = _latlon(z, tx, ty, x, y, kapsam);
              return {'lat': la, 'lon': lo};
            }()
        ];
    void cizgi(Map<String, dynamic> etiket, List<List<(double, double)>> parcalar, int kapsam) {
      for (final p in parcalar) {
        if (p.length < 2) continue;
        sonuc.add({'type': 'way', 'tags': etiket, 'geometry': noktalar(p, kapsam)});
      }
    }

    void nokta(Map<String, dynamic> etiket, List<List<(double, double)>> parcalar, int kapsam) {
      final p = parcalar.expand((e) => e).toList();
      if (p.isEmpty) return;
      final ort = (p.map((e) => e.$1).reduce((a, b) => a + b) / p.length, p.map((e) => e.$2).reduce((a, b) => a + b) / p.length);
      final (la, lo) = _latlon(z, tx, ty, ort.$1, ort.$2, kapsam);
      sonuc.add({'type': 'node', 'lat': la, 'lon': lo, 'tags': etiket});
    }

    String? ad(Map<String, Object?> o) {
      final a = o['name:tr'] ?? o['name'] ?? o['name:latin'];
      return a == null || '$a'.trim().isEmpty ? null : '$a';
    }

    final adliSinif = <String>{};
    // yol adları / numaraları (ana yollar): aynı yolun adlı kopyası
    for (final (o, tip, p, kp) in k['transportation_name'] ?? const []) {
      final c = '${o['class'] ?? ''}';
      if (!_anaYol.contains(c)) continue;
      final a = ad(o), ref = o['ref'];
      if (a == null && ref == null) continue;
      adliSinif.add(c);
      cizgi({'highway': c, if (a != null) 'name': a, if (ref != null) 'ref': '$ref'}, p, kp);
    }
    // ---- yollar ve demiryolu
    for (final (o, tip, p, kp) in k['transportation'] ?? const []) {
      final c = '${o['class'] ?? ''}';
      if (sadeceAna && !_anaYol.contains(c.replaceAll('_construction', ''))) continue;
      if (c == 'rail' || c == 'transit') {
        if (!sadeceAna) cizgi({'railway': o['subclass'] == 'rail' || c == 'rail' ? 'rail' : 'light_rail'}, p, kp);
        continue;
      }
      if (c == 'path' || c == 'ferry' || c == 'aerialway' || c == 'bridge' || c == 'pier') continue;
      // aynı sınıfın adlı kopyası bu karoda varsa adsız parça yazılmaz (aynı yol iki kez görünmesin)
      if (adliSinif.contains(c)) continue;
      final insaat = c.endsWith('_construction');
      final temel = c.replaceAll('_construction', '');
      final hw = temel == 'minor' ? 'unclassified' : temel;
      final yuzey = '${o['surface'] ?? ''}';
      cizgi({
        if (insaat) 'highway': 'construction' else 'highway': hw,
        if (insaat) 'construction': hw,
        if (yuzey == 'paved') 'surface': 'asphalt',
        if (yuzey == 'unpaved') 'surface': 'unpaved',
      }, p, kp);
    }
    // ---- yerleşimler
    for (final (o, tip, p, kp) in k['place'] ?? const []) {
      final a = ad(o);
      final c = '${o['class'] ?? ''}';
      if (a == null || !const {'village', 'hamlet', 'town', 'city', 'suburb', 'neighbourhood', 'quarter'}.contains(c)) {
        continue;
      }
      nokta({'place': c, 'name': a}, p, kp);
    }
    if (sadeceAna) return;
    // ---- su yolları ve su yüzeyleri
    for (final (o, tip, p, kp) in k['waterway'] ?? const []) {
      final c = '${o['class'] ?? ''}';
      if (!const {'river', 'stream', 'canal', 'ditch', 'drain'}.contains(c)) continue;
      cizgi({'waterway': c, if (ad(o) != null) 'name': ad(o), if (o['intermittent'] == 1) 'intermittent': 'yes'}, p, kp);
    }
    for (final (o, tip, p, kp) in k['water'] ?? const []) {
      final c = '${o['class'] ?? ''}';
      if (c == 'ocean' || c == 'swimming_pool') continue;
      for (final r in p) {
        if (r.length < 4) continue;
        sonuc.add({'type': 'way', 'tags': {'natural': 'water', 'water': c == 'lake' ? 'lake' : c}, 'geometry': noktalar(r, kp)});
      }
    }
    // ---- arazi kullanımı ve örtüsü
    for (final (o, tip, p, kp) in k['landuse'] ?? const []) {
      final c = '${o['class'] ?? ''}';
      final etiket = <String, dynamic>{
        if (const {'industrial', 'quarry', 'landfill', 'cemetery', 'military', 'commercial', 'retail', 'railway'}.contains(c))
          'landuse': c,
        if (c == 'hospital' || c == 'school' || c == 'university' || c == 'college' || c == 'kindergarten') 'amenity': c,
      };
      if (etiket.isEmpty) continue;
      nokta(etiket, p, kp);
    }
    for (final (o, tip, p, kp) in k['landcover'] ?? const []) {
      final c = '${o['class'] ?? ''}', s = '${o['subclass'] ?? ''}';
      if (c != 'wood' && s != 'forest') continue;
      for (final r in p) {
        if (r.length < 4) continue;
        sonuc.add({'type': 'way', 'tags': {'landuse': 'forest'}, 'geometry': noktalar(r, kp)});
      }
    }
    // ---- yerler (hastane, okul, akaryakıt, market, otel...)
    for (final (o, tip, p, kp) in k['poi'] ?? const []) {
      final c = '${o['class'] ?? ''}', s = '${o['subclass'] ?? ''}';
      final a = ad(o);
      final etiket = <String, dynamic>{
        if (a != null) 'name': a,
        if (c == 'place_of_worship') 'amenity': 'place_of_worship' else 'amenity': s,
        if (c == 'place_of_worship' && s == 'muslim') 'religion': 'muslim',
        'shop': s,
        'tourism': s,
        'leisure': s,
        if (c == 'railway') 'railway': s,
        if (s == 'hot_spring' || c == 'hot_spring') 'natural': 'hot_spring',
      };
      nokta(etiket, p, kp);
    }
    // ---- yapılar (sayı ve en yakın yapı için)
    for (final (o, tip, p, kp) in k['building'] ?? const []) {
      final pp = p.expand((e) => e).toList();
      if (pp.isEmpty) continue;
      final ort = (pp.map((e) => e.$1).reduce((a, b) => a + b) / pp.length, pp.map((e) => e.$2).reduce((a, b) => a + b) / pp.length);
      final (la, lo) = _latlon(z, tx, ty, ort.$1, ort.$2, kp);
      sonuc.add({'type': 'way', 'tags': {'building': 'yes'}, 'center': {'lat': la, 'lon': lo}});
    }
    // ---- koruma alanları: parselin noktası sınırın içindeyse (Overpass'taki is_in karşılığı)
    for (final (o, tip, p, kp) in k['park'] ?? const []) {
      if (tip != 3) continue;
      final c0 = '${o['class'] ?? ''}';
      if (c0 == 'park' || c0.isEmpty) continue; // şehir parkı koruma alanı değildir
      final halkalar = [for (final r in p) noktalar(r, kp)];
      var icinde = false;
      for (final h in halkalar) {
        for (var i = 0, j = h.length - 1; i < h.length; j = i++) {
          final a1 = h[i]['lat']!, o1 = h[i]['lon']!, a2 = h[j]['lat']!, o2 = h[j]['lon']!;
          if ((a1 > lat0) != (a2 > lat0) && lon0 < (o2 - o1) * (lat0 - a1) / (a2 - a1) + o1) icinde = !icinde;
        }
      }
      if (!icinde) continue;
      final c = '${o['class'] ?? ''}';
      sonuc.add({
        'type': 'area',
        'tags': {
          if (ad(o) != null) 'name': ad(o),
          if (c == 'national_park') 'boundary': 'national_park' else 'boundary': 'protected_area',
          if (c == 'nature_reserve') 'leisure': 'nature_reserve',
        },
      });
    }
  }
}
