// Köy bilgileri teşhisi: Vikipedi / haber kaynakları neden boş dönüyor
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/koy_ozeti.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);
  test('köy kaynakları', () async {
    for (final ua in ['TarlaAnaliz/1.0 (kisisel uygulama)', 'TarlaAnaliz/1.0 (https://github.com/elnino9000/Tarla-Degerleme; tarla analiz)']) {
      for (final u in [
        'https://tr.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=6&srsearch=sar%C4%B1ca%20biga',
        'https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q=Sar%C4%B1ca%20Biga',
        'https://www.wikidata.org/w/api.php?action=wbsearchentities&language=tr&format=json&search=Sar%C4%B1ca',
      ]) {
        try {
          final r = await http.get(Uri.parse(u), headers: {'User-Agent': ua}).timeout(const Duration(seconds: 30));
          print('[$ua] ${r.statusCode} ${r.body.length} $u :: ${r.body.substring(0, r.body.length < 300 ? r.body.length : 300).replaceAll('\n', ' ')}');
        } catch (e) {
          print('[$ua] HATA $e $u');
        }
      }
    }
    for (final (il, ilce, koy, la, lo) in [
      ('Çanakkale', 'Biga', 'Sarıca', 40.2010, 27.1420),
      ('Nevşehir', 'Kozaklı', 'Dörtyol', 39.1596, 34.8654),
      ('Balıkesir', 'Gönen', 'Çifteçeşmeler', 40.1, 27.65),
    ]) {
      final o = KoyOzeti.baslat(il: il, ilce: ilce, koy: koy, lat: la, lon: lo);
      final s0 = DateTime.now();
      while (!o.bitti && DateTime.now().difference(s0).inMinutes < 14) {
        await Future.delayed(const Duration(seconds: 5));
      }
      print('==== $koy bitti=${o.bitti} ${o.biten}/${o.toplam} süreler ${o.sureler}');
      for (final k in o.kartlar) {
        print('  [${k.etiket}] ${k.baslik} · ${(k.aciklama ?? '').replaceAll('\n', ' ')}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 50)));
}
