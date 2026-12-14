// Harita sunucuları (Overpass) yanıt vermezse yedek kaynak: OpenFreeMap vektör karoları.
// Aynı OpenStreetMap verisi, sorgu çalıştırmadan hazır dosya olarak gelir (önbellekten, yoğunluk sorunu yok).
// Karolar çözülür ve Overpass kaydı biçimine çevrilir: analiz kodu aynı döngüyle işler.
// Bu kaynakta elektrik hatları / boru hatları yoktur; o bilgiler yalnızca harita sunucularından gelir.
import 'dart:convert';
import 'dart:io' show GZipCodec;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

typedef _Oge = (Map<String, Object?>, int, List<List<(double, double)>>, int);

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
  static Map<String, List<_Oge>> _coz(Uint8List b) {
    final sonuc = <String, List<_Oge>>{};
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

  static void _cevir(Map<String, List<_Oge>> k, int z,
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
    for (final (o, tip, p, kp) in k['transportation_name'] ?? const <_Oge>[]) {
      final c = '${o['class'] ?? ''}';
      if (!_anaYol.contains(c)) continue;
      final a = ad(o), ref = o['ref'];
      if (a == null && ref == null) continue;
      adliSinif.add(c);
      cizgi({'highway': c, if (a != null) 'name': a, if (ref != null) 'ref': '$ref'}, p, kp);
    }
    // ---- yollar ve demiryolu
    for (final (o, tip, p, kp) in k['transportation'] ?? const <_Oge>[]) {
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
    for (final (o, tip, p, kp) in k['place'] ?? const <_Oge>[]) {
      final a = ad(o);
      final c = '${o['class'] ?? ''}';
      if (a == null || !const {'village', 'hamlet', 'town', 'city', 'suburb', 'neighbourhood', 'quarter'}.contains(c)) {
        continue;
      }
      nokta({'place': c, 'name': a}, p, kp);
    }
    if (sadeceAna) return;
    // ---- su yolları ve su yüzeyleri
    for (final (o, tip, p, kp) in k['waterway'] ?? const <_Oge>[]) {
      final c = '${o['class'] ?? ''}';
      if (!const {'river', 'stream', 'canal', 'ditch', 'drain'}.contains(c)) continue;
      cizgi({'waterway': c, if (ad(o) != null) 'name': ad(o), if (o['intermittent'] == 1) 'intermittent': 'yes'}, p, kp);
    }
    for (final (o, tip, p, kp) in k['water'] ?? const <_Oge>[]) {
      final c = '${o['class'] ?? ''}';
      if (c == 'ocean' || c == 'swimming_pool') continue;
      for (final r in p) {
        if (r.length < 4) continue;
        sonuc.add({'type': 'way', 'tags': {'natural': 'water', 'water': c == 'lake' ? 'lake' : c}, 'geometry': noktalar(r, kp)});
      }
    }
    // ---- arazi kullanımı ve örtüsü
    for (final (o, tip, p, kp) in k['landuse'] ?? const <_Oge>[]) {
      final c = '${o['class'] ?? ''}';
      final etiket = <String, dynamic>{
        if (const {'industrial', 'quarry', 'landfill', 'cemetery', 'military', 'commercial', 'retail', 'railway'}.contains(c))
          'landuse': c,
        if (c == 'hospital' || c == 'school' || c == 'university' || c == 'college' || c == 'kindergarten') 'amenity': c,
      };
      if (etiket.isEmpty) continue;
      nokta(etiket, p, kp);
    }
    for (final (o, tip, p, kp) in k['landcover'] ?? const <_Oge>[]) {
      final c = '${o['class'] ?? ''}', s = '${o['subclass'] ?? ''}';
      if (c != 'wood' && s != 'forest') continue;
      for (final r in p) {
        if (r.length < 4) continue;
        sonuc.add({'type': 'way', 'tags': {'landuse': 'forest'}, 'geometry': noktalar(r, kp)});
      }
    }
    // ---- yerler (hastane, okul, akaryakıt, market, otel...)
    for (final (o, tip, p, kp) in k['poi'] ?? const <_Oge>[]) {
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
    for (final (o, tip, p, kp) in k['building'] ?? const <_Oge>[]) {
      final pp = p.expand((e) => e).toList();
      if (pp.isEmpty) continue;
      final ort = (pp.map((e) => e.$1).reduce((a, b) => a + b) / pp.length, pp.map((e) => e.$2).reduce((a, b) => a + b) / pp.length);
      final (la, lo) = _latlon(z, tx, ty, ort.$1, ort.$2, kp);
      sonuc.add({'type': 'way', 'tags': {'building': 'yes'}, 'center': {'lat': la, 'lon': lo}});
    }
    // ---- koruma alanları: parselin noktası sınırın içindeyse (Overpass'taki is_in karşılığı)
    for (final (o, tip, p, kp) in k['park'] ?? const <_Oge>[]) {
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

// ======================================================================================================
// Overture Maps yerler (Meta, Microsoft, Foursquare, AllThePlaces kaynaklı ~90 milyon işletme / kurum).
// Anahtarsız, ücretsiz: aylık yayımlanan PMTiles arşivinden yalnızca parselin çevresindeki karolar okunur
// (HTTP aralık isteğiyle; dosyanın tamamı inmez). Hizmet yedeği olarak kullanılır.
class OvertureYer {
  // tema başına (places / buildings) arşiv adresi, başlığı ve dizinleri
  static final _adresler = <String, String>{};
  static final _basliklar = <String, Uint8List>{};
  static final _dizinler = <String, List<(int, int, int, int)>>{}; // "url|dizin konumu" → girdiler

  static const _ua = {'User-Agent': 'TarlaAnaliz/1.0'};

  static Future<Uint8List> _aralik(String url, int bas, int uzunluk) async {
    for (var deneme = 0; deneme < 2; deneme++) {
      try {
        final r = await http
            .get(Uri.parse(url), headers: {..._ua, 'Range': 'bytes=$bas-${bas + uzunluk - 1}'})
            .timeout(const Duration(seconds: 25));
        if (r.statusCode == 206 || r.statusCode == 200) return r.bodyBytes;
      } catch (_) {}
    }
    throw Exception('Overture dosyası okunamadı');
  }

  /// En güncel yayın: Overture'ın yayın kataloğundan (bulunamazsa bilinen son yayın)
  static Future<String> _arsiv([String tema = 'places']) async {
    final hazir = _adresler[tema];
    if (hazir != null) return hazir;
    Uint8List? baslik;
    var surum = '2026-11-18.0';
    try {
      final r = await http
          .get(Uri.parse('https://stac.overturemaps.org/catalog.json'), headers: _ua)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final bulunan = RegExp(r'(20\d\d-\d\d-\d\d\.\d+)').allMatches(r.body).map((m) => m.group(1)!).toList()..sort();
        // en yeni sürümün karoları henüz yayımlanmamış olabilir: yeniden eskiye denenir
        for (final s in bulunan.reversed.take(3)) {
          final u = 'https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com/tiles/$s/$tema.pmtiles';
          try {
            final b = await _aralik(u, 0, 127);
            if (b.length >= 7 && String.fromCharCodes(b.sublist(0, 7)) == 'PMTiles') {
              surum = s;
              baslik = b;
              break;
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
    final adres = 'https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com/tiles/$surum/$tema.pmtiles';
    baslik ??= await _aralik(adres, 0, 127);
    _basliklar[tema] = baslik;
    return _adresler[tema] = adres;
  }

  static int _u64(Uint8List b, int o) => ByteData.sublistView(b, o, o + 8).getUint64(0, Endian.little);

  static Uint8List _ac(Uint8List b, int sikistirma) =>
      sikistirma == 2 ? Uint8List.fromList(GZipCodec().decode(b)) : b;

  static List<(int, int, int, int)> _dizinCoz(Uint8List b) {
    var (n, i) = VektorKaro._varint(b, 0);
    final id = <int>[], uz = <int>[], boy = <int>[], ofs = <int>[];
    var son = 0;
    for (var k = 0; k < n; k++) {
      final (v, j) = VektorKaro._varint(b, i);
      i = j;
      son += v;
      id.add(son);
    }
    for (var k = 0; k < n; k++) {
      final (v, j) = VektorKaro._varint(b, i);
      i = j;
      uz.add(v);
    }
    for (var k = 0; k < n; k++) {
      final (v, j) = VektorKaro._varint(b, i);
      i = j;
      boy.add(v);
    }
    for (var k = 0; k < n; k++) {
      final (v, j) = VektorKaro._varint(b, i);
      i = j;
      ofs.add(v == 0 && k > 0 ? ofs[k - 1] + boy[k - 1] : v - 1);
    }
    return [for (var k = 0; k < n; k++) (id[k], uz[k], boy[k], ofs[k])];
  }

  static int _karoNo(int z, int x, int y) {
    var acc = 0;
    for (var t = 0; t < z; t++) {
      acc += 1 << (2 * t);
    }
    final n = 1 << z;
    var d = 0, xx = x, yy = y;
    for (var s = n >> 1; s > 0; s >>= 1) {
      final rx = (xx & s) > 0 ? 1 : 0, ry = (yy & s) > 0 ? 1 : 0;
      d += s * s * ((3 * rx) ^ ry);
      if (ry == 0) {
        if (rx == 1) {
          xx = s - 1 - xx;
          yy = s - 1 - yy;
        }
        final t = xx;
        xx = yy;
        yy = t;
      }
    }
    return acc + d;
  }

  static Future<List<(int, int, int, int)>> _dizin(String url, int konum, int uzunluk, int sik) async {
    final d = _dizinler['$url|$konum'];
    if (d != null) return d;
    final b = _dizinCoz(_ac(await _aralik(url, konum, uzunluk), sik));
    _dizinler['$url|$konum'] = b;
    return b;
  }

  static Future<Uint8List?> _karo(int z, int x, int y, [String tema = 'places']) async {
    final url = await _arsiv(tema);
    final h = _basliklar[tema]!;
    final kokOfs = _u64(h, 8), kokUz = _u64(h, 16), yaprakOfs = _u64(h, 40), veriOfs = _u64(h, 56);
    final dizinSik = h[97], karoSik = h[98];
    final no = _karoNo(z, x, y);
    var d = await _dizin(url, kokOfs, kokUz, dizinSik);
    for (var derinlik = 0; derinlik < 4; derinlik++) {
      (int, int, int, int)? e;
      var lo = 0, hi = d.length - 1;
      while (lo <= hi) {
        final orta = (lo + hi) >> 1;
        if (d[orta].$1 <= no) {
          e = d[orta];
          lo = orta + 1;
        } else {
          hi = orta - 1;
        }
      }
      if (e == null) return null;
      if (e.$2 > 0) {
        if (no >= e.$1 + e.$2) return null;
        return _ac(await _aralik(url, veriOfs + e.$4, e.$3), karoSik);
      }
      d = await _dizin(url, yaprakOfs + e.$4, e.$3, dizinSik);
    }
    return null;
  }

  // Overture türü → harita etiketi (uygulamanın hizmet sınıflandırması aynı kurallarla çalışır)
  static (String, String)? _etiket(String tur, String ad) {
    bool var_(String s) => tur.contains(s);
    if (var_('hospital') || var_('emergency_department')) return ('amenity', 'hospital');
    // kaplıca / termal (Kozaklı kontrolü: Overture'da "hot_springs" ve adında termal geçen oteller vardı, alınmıyordu)
    if (var_('hot_spring')) return ('natural', 'hot_spring');
    if ((var_('hotel') || var_('lodging') || var_('resort') || var_('spa') || var_('wellness')) &&
        RegExp('termal|thermal|kaplıca|kaplica|ılıca|ilica', caseSensitive: false).hasMatch(ad)) {
      return ('tourism', 'hotel');
    }
    if (var_('pharmacy')) return ('amenity', 'pharmacy');
    if (var_('veterinar')) return ('amenity', 'veterinary');
    if (var_('university') || var_('college')) return ('amenity', 'university');
    if (var_('school') || var_('kindergarten') || var_('preschool')) return ('amenity', 'school');
    if (var_('gas_station') || var_('fuel')) return ('amenity', 'fuel');
    if (var_('police')) return ('amenity', 'police');
    if (var_('post_office')) return ('amenity', 'post_office');
    if (var_('fire_department') || var_('fire_station')) return ('amenity', 'fire_station');
    if (var_('bus_station')) return ('amenity', 'bus_station');
    if (var_('supermarket') || var_('hypermarket')) return ('shop', 'supermarket');
    if (var_('grocery') || var_('convenience')) return ('shop', 'convenience');
    if (var_('bank') && !var_('atm') && !var_('blood_bank')) return ('amenity', 'bank');
    // tesisler (iki kaynakla doğrulama için): santral, maden / taş ocağı, çöplük, geri dönüşüm, fabrika, askerî alan
    if (var_('power_plant') || var_('power_station') || (var_('energy') && var_('plant'))) return ('power', 'plant');
    if (var_('quarry') || var_('mining') || var_('mine')) return ('landuse', 'quarry');
    if (var_('landfill') || var_('waste_management') || var_('waste_disposal')) return ('landuse', 'landfill');
    if (var_('recycling')) return ('amenity', 'recycling');
    if (var_('slaughterhouse') || var_('abattoir')) return ('industrial', 'slaughterhouse');
    if (var_('military')) return ('landuse', 'military');
    if (var_('factory') || var_('manufactur') || var_('industrial')) return ('man_made', 'works');
    // sağlık merkezi / klinik türünden yalnızca ASM, sağlık ocağı, sağlık merkezi (özel muayenehane değil)
    if ((var_('medical') || var_('clinic') || var_('health') || var_('doctor') || var_('family_practice')) &&
        RegExp(r'asm|aile sağlığı|aile sagligi|sağlık ocağı|saglik ocagi|sağlık merkezi|saglik merkezi|sağlık evi',
                caseSensitive: false)
            .hasMatch(ad)) {
      return ('amenity', 'clinic');
    }
    return null;
  }

  /// Kaydın geldiği bağımsız veri kümeleri (Meta, Microsoft, Foursquare, AllThePlaces, Uberall...). Overture'ın
  /// kendi hesapladığı güven kaydı ("Overture") veri kümesi sayılmaz.
  static List<String> veriKumeleri(dynamic s) {
    try {
      final l = s is String ? jsonDecode(s) : s;
      if (l is! List) return const [];
      return {
        for (final x in l)
          if (x is Map && '${x['dataset'] ?? ''}'.isNotEmpty && trKucukAscii('${x['dataset']}') != 'overture')
            trKucukAscii('${x['dataset']}')
      }.toList();
    } catch (_) {
      return const [];
    }
  }

  static String trKucukAscii(String s) => s.toLowerCase();

  /// Teşhis: okunan ham kayıtlar (yalnızca teşhis çalışmasında okunur)
  static final List<Map<String, dynamic>> ham = [];

  /// Binalar (Overture "buildings": OpenStreetMap + Microsoft + Google uydu çizimleri). [lat],[lon] merkezli [km]
  /// yarıçaplı kare içindeki binaların merkez noktaları. Köyün ilk evini ve parsele en yakın binayı bulmak için.
  static Future<List<(double, double)>> binalar(double lat, double lon, {double km = 2}) async {
    await _arsiv('buildings');
    // buildings arşivinin en ayrıntılı yakınlığı (başlıktaki en büyük yakınlık; çoğunlukla 14)
    final int z = _basliklar['buildings']![101].clamp(12, 15).toInt();
    final dLat = km * 1000 / 110574.0, dLon = km * 1000 / (111320.0 * math.cos(lat * math.pi / 180));
    final x0 = VektorKaro._tx(lon - dLon, z), x1 = VektorKaro._tx(lon + dLon, z);
    final y0 = VektorKaro._ty(lat + dLat, z), y1 = VektorKaro._ty(lat - dLat, z);
    final karolar = [for (var x = x0; x <= x1; x++) for (var y = y0; y <= y1; y++) (x, y)];
    if (karolar.length > 120) throw Exception('bina alanı çok geniş');
    final sonuc = <(double, double)>[];
    var i = 0, hata = 0;
    Future<void> isci() async {
      while (i < karolar.length) {
        final (x, y) = karolar[i++];
        Uint8List? b;
        try {
          b = await _karo(z, x, y, 'buildings');
        } catch (_) {
          hata++;
        }
        if (b == null || b.isEmpty) continue;
        for (final katman in VektorKaro._coz(b).entries) {
          if (!katman.key.contains('building')) continue;
          for (final (_, _, parcalar, kapsam) in katman.value) {
            if (parcalar.isEmpty || parcalar.first.isEmpty) continue;
            final h = parcalar.first;
            var sx = 0.0, sy = 0.0;
            for (final (px, py) in h) {
              sx += px;
              sy += py;
            }
            final (la, lo) = VektorKaro._latlon(z, x, y, sx / h.length, sy / h.length, kapsam);
            sonuc.add((la, lo));
          }
        }
      }
    }

    await Future.wait([for (var k = 0; k < 10; k++) isci()]);
    if (hata > karolar.length ~/ 2) throw Exception('Overture bina karoları okunamadı');
    return sonuc;
  }

  /// Overture "base" teması, altyapı katmanı: elektrik hatları, direkler, trafo merkezleri, boru hatları
  /// (harita kaydı biçiminde). Harita sunucuları yanıt vermediğinde OpenFreeMap karolarında olmayan altyapının
  /// yedeği (kullanıcı: "birçok yedek istiyorum").
  static Future<List<Map<String, dynamic>>> altyapi(double lat, double lon, {double km = 2}) async {
    await _arsiv('base');
    final int z = _basliklar['base']![101].clamp(10, 14).toInt();
    final dLat = km * 1000 / 110574.0, dLon = km * 1000 / (111320.0 * math.cos(lat * math.pi / 180));
    final x0 = VektorKaro._tx(lon - dLon, z), x1 = VektorKaro._tx(lon + dLon, z);
    final y0 = VektorKaro._ty(lat + dLat, z), y1 = VektorKaro._ty(lat - dLat, z);
    final karolar = [for (var x = x0; x <= x1; x++) for (var y = y0; y <= y1; y++) (x, y)];
    if (karolar.length > 64) throw Exception('altyapı alanı çok geniş');
    const sinif = {
      'power_line': {'power': 'line'},
      'minor_line': {'power': 'minor_line'},
      'cable': {'power': 'cable'},
      'power_tower': {'power': 'tower'},
      'power_pole': {'power': 'pole'},
      'substation': {'power': 'substation'},
      'transformer': {'power': 'transformer'},
      'pipeline': {'man_made': 'pipeline'},
      'water_tower': {'man_made': 'water_tower'},
      'storage_tank': {'man_made': 'storage_tank'},
      'reservoir_covered': {'man_made': 'reservoir_covered'},
    };
    final sonuc = <Map<String, dynamic>>[];
    var hata = 0;
    await Future.wait([
      for (final (x, y) in karolar)
        () async {
          Uint8List? b;
          try {
            b = await _karo(z, x, y, 'base');
          } catch (_) {
            hata++;
          }
          if (b == null || b.isEmpty) return;
          for (final katman in VektorKaro._coz(b).entries) {
            if (!katman.key.contains('infrastructure')) continue;
            for (final (oz, _, parcalar, kapsam) in katman.value) {
              final s = sinif['${oz['class'] ?? oz['subtype'] ?? ''}'];
              if (s == null || parcalar.isEmpty) continue;
              final ad = '${oz['@name'] ?? oz['name'] ?? ''}';
              final tags = {...s, if (ad.isNotEmpty) 'name': ad};
              final noktalar = [
                for (final (px, py) in parcalar.first)
                  () {
                    final (la, lo) = VektorKaro._latlon(z, x, y, px, py, kapsam);
                    return {'lat': la, 'lon': lo};
                  }()
              ];
              if (noktalar.length == 1) {
                sonuc.add({'type': 'node', 'lat': noktalar.first['lat'], 'lon': noktalar.first['lon'], 'tags': tags});
              } else {
                sonuc.add({'type': 'way', 'tags': tags, 'geometry': noktalar});
              }
            }
          }
        }()
    ]);
    if (hata > karolar.length ~/ 2) throw Exception('Overture altyapı karoları okunamadı');
    return sonuc;
  }

  /// Parselin [km] çevresindeki hizmet niteliğindeki yerler (harita kaydı biçiminde).
  static Future<List<Map<String, dynamic>>> hizmetler(double lat, double lon, {double km = 10}) async {
    await _arsiv();
    const z = 14;
    final dLat = km * 1000 / 110574.0, dLon = km * 1000 / (111320.0 * math.cos(lat * math.pi / 180));
    final x0 = VektorKaro._tx(lon - dLon, z), x1 = VektorKaro._tx(lon + dLon, z);
    final y0 = VektorKaro._ty(lat + dLat, z), y1 = VektorKaro._ty(lat - dLat, z);
    final karolar = [for (var x = x0; x <= x1; x++) for (var y = y0; y <= y1; y++) (x, y)]
      // önce parsele yakın karolar
      ..sort((a, b) {
        final cx = VektorKaro._tx(lon, z), cy = VektorKaro._ty(lat, z);
        return ((a.$1 - cx).abs() + (a.$2 - cy).abs()).compareTo((b.$1 - cx).abs() + (b.$2 - cy).abs());
      });
    final sonuc = <Map<String, dynamic>>[];
    var i = 0;
    Future<void> isci() async {
      while (i < karolar.length) {
        final (x, y) = karolar[i++];
        Uint8List? b;
        try {
          b = await _karo(z, x, y);
        } catch (_) {}
        if (b == null || b.isEmpty) continue;
        for (final (oz, _, parcalar, kapsam) in VektorKaro._coz(b)['place'] ?? const <_Oge>[]) {
          final ad = '${oz['@name'] ?? ''}'.trim();
          if (ad.isEmpty || parcalar.isEmpty || parcalar.first.isEmpty) continue;
          if ('${oz['operating_status'] ?? ''}'.contains('closed')) continue;
          if (ham.length < 600) ham.add(Map<String, dynamic>.from(oz));
          final guven = oz['confidence'];
          if (guven is num && guven < 0.6) continue;
          final tur = '${oz['basic_category'] ?? ''} ${oz['taxonomy'] ?? ''}'.toLowerCase();
          final et = _etiket(tur, ad);
          if (et == null) continue;
          final (px, py) = parcalar.first.first;
          final (la, lo) = VektorKaro._latlon(z, x, y, px, py, kapsam);
          sonuc.add({
            'type': 'node',
            'lat': la,
            'lon': lo,
            'tags': {'name': ad, et.$1: et.$2, if ('${oz['basic_category'] ?? ''}'.isNotEmpty) 'overture_tur': '${oz['basic_category']}'},
            'veriler': veriKumeleri(oz['sources']),
          });
        }
      }
    }

    await Future.wait([for (var k = 0; k < 12; k++) isci()]);
    return sonuc;
  }
}
