import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/analiz.dart';
import 'package:tarla_degerleme/main.dart';

String k(String s) => trKucuk(s);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);
  test('musakca', () async {
    final iller = await Tkgm.iller();
    final ilI = iller.firstWhere((x) => k(x.ad) == k('Balıkesir'));
    final ilceler = await Tkgm.ilceler(ilI.id);
    print('ILCELER ${ilceler.map((e) => e.ad).join(',')}');
    final ilceI = ilceler.firstWhere((x) => Analiz.slug(x.ad) == Analiz.slug('Bandırma'));
    final mahler = await Tkgm.mahalleler(ilceI.id);
    print('MAH ${mahler.map((e) => e.ad).where((a) => Analiz.slug(a).startsWith('mus')).join(',')}');
    final mahI = mahler.firstWhere((x) => Analiz.slug(x.ad).startsWith(Analiz.slug('Musakça')));
    final veri = await Tkgm.parsel(mahI.id, '0', '839');
    final a = await Analiz.calistir(
        rings: halkalar(veri['geometry']), ilAd: ilI.ad, ilceAd: ilceI.ad, mahalleAd: mahI.ad,
        ada: '0', parselNo: '839', ilAdlari: iller.map((e) => e.ad).toList(), onBakis: true);
    print('TESHIS ${jsonEncode(a['teshis'])}');
    print('SURE ${jsonEncode(a['sureler'])}');
    print('HATA ${a['hatalar']}');
    print('BOLGE ${jsonEncode(a['bolgeOzeti'])}');
    print('ILCENUFUS ${a['ilceNufus']}');
    final kayit = Kayit(ilI.ad, ilceI.ad, mahI.ad, '0', '839', veri, DateTime.now(), analiz: a);
    for (final b in bilgiListesi(kayit, Map<String, dynamic>.from((veri['properties'] as Map?) ?? {}), a)) {
      print('  [${b.bolum}] ${b.baslik} · ${b.deger}');
    }
  }, timeout: const Timeout(Duration(minutes: 15)));
}
