// Sunucuda (GitHub) analiz motorunu gerçek parsellerde çalıştırır: sonuçları ve adım adım tapu
// sorgusu sayısını kaydeder. Uygulamaya girmez; yalnızca eski / yeni karşılaştırması içindir.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tarla_degerleme/analiz.dart';

const _h = {
  'Origin': 'https://parselsorgu.tkgm.gov.tr',
  'Referer': 'https://parselsorgu.tkgm.gov.tr/',
  'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
};
const _a = 'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/';

String _sade(String s) => s
    .replaceAll('İ', 'i')
    .replaceAll('I', 'ı')
    .toLowerCase()
    .replaceAll('ı', 'i')
    .replaceAll('ğ', 'g')
    .replaceAll('ü', 'u')
    .replaceAll('ş', 's')
    .replaceAll('ö', 'o')
    .replaceAll('ç', 'c');

Future<dynamic> _j(String u) async => jsonDecode(utf8.decode((await http.get(Uri.parse(u), headers: _h)).bodyBytes));

Future<(int, String)> _bul(String u, String ad) async {
  final l = (await _j(u))['features'] as List;
  for (final tam in [true, false]) {
    for (final f in l) {
      final t = _sade('${f['properties']['text']}');
      final k = _sade(ad);
      if (tam ? (t == k || t.split(' ').first == k) : t.startsWith(k)) {
        return ((f['properties']['id'] as num).toInt(), '${f['properties']['text']}');
      }
    }
  }
  throw 'bulunamadı: $ad';
}

dynamic _yuvarla(dynamic v) {
  if (v is double) return (v * 10).round() / 10;
  if (v is Map) return {for (final e in v.entries) '${e.key}': _yuvarla(e.value)};
  if (v is List) return v.map(_yuvarla).toList();
  return v;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);
  final liste = (Platform.environment['PARSELLER'] ?? '').split(';').where((x) => x.contains('/')).toList();
  for (final p in liste) {
    test(p, () async {
      final q = p.split('/');
      final il = await _bul('${_a}idariYapi/ilListe', q[0]);
      final ilce = await _bul('${_a}idariYapi/ilceListe/${il.$1}', q[1]);
      final mah = await _bul('${_a}idariYapi/mahalleListe/${ilce.$1}', q[2]);
      final veri = await _j('${_a}parsel/${mah.$1}/${q[3]}/${q[4]}');
      final rings = halkalar(veri['geometry']);
      final a = await Analiz.calistir(
          rings: rings,
          ilAd: il.$2,
          ilceAd: ilce.$2,
          mahalleAd: mah.$2,
          ada: q[3],
          parselNo: q[4]);
      final teshis = a['teshis'] as Map? ?? {};
      final sonuc = Map<String, dynamic>.from(a)
        ..remove('zaman')
        ..remove('sureler')
        ..remove('teshis')
        ..remove('hatalar');
      // dış servislerden (harita, nüfus, iklim...) gelen ve tapuyla ilgisi olmayan kısımlar ayrıca yazılır
      print('OLCUM ${jsonEncode({'parsel': p, 'tkgm': a['sureler']?['tkgmSorgu'], 'asama': teshis['tkgmAsama'], 'sure': a['sureler']?['toplam'], 'hatalar': a['hatalar']})}');
      for (final k in ['komsular', 'kenarlar', 'erisim', 'yollar', 'yapilar', 'yapiParselleri', 'koyYerlesim', 'tkgmCalisti']) {
        if (sonuc.containsKey(k)) print('SONUC $p $k ${jsonEncode(_yuvarla(sonuc[k]))}');
      }
      print('ANAHTARLAR $p ${sonuc.keys.toList()}');
    }, timeout: const Timeout(Duration(minutes: 15)));
  }
}
