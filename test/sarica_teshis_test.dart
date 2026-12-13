// Teşhis: kullanıcının ekran görüntüsündeki parselin bütün çıktısı (sınav değil; yalnızca elle çalıştırılır).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/analiz.dart';
import 'package:tarla_degerleme/koy_ozeti.dart';
import 'package:tarla_degerleme/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);
  const il = String.fromEnvironment('IL', defaultValue: 'Çanakkale');
  const ilce = String.fromEnvironment('ILCE', defaultValue: 'Biga');
  const mah = String.fromEnvironment('MAH', defaultValue: 'Sarıca');
    const no = String.fromEnvironment('NO', defaultValue: '1032');
  for (final onBakis in [false]) {
    test('teşhis ${onBakis ? 'ön bakış' : 'tam analiz'}', () async {
      final iller = await Tkgm.iller();
      final ilI = iller.firstWhere((x) => Analiz.slug(x.ad) == Analiz.slug(il));
      final ilceI = (await Tkgm.ilceler(ilI.id)).firstWhere((x) => Analiz.slug(x.ad) == Analiz.slug(ilce));
      final mahI = (await Tkgm.mahalleler(ilceI.id)).firstWhere((x) => Analiz.slug(x.ad).startsWith(Analiz.slug(mah)));
      print('mahalleler: ${(await Tkgm.mahalleler(ilceI.id)).map((m) => m.ad).where((x) => Analiz.slug(x).contains('sar')).toList()}');
      Map<String, dynamic>? veri0;
      var ada = '0';
      for (final aday in ['0', ...List.generate(40, (i) => '${101 + i}')]) {
        try {
          veri0 = await Tkgm.parsel(mahI.id, aday, no);
          ada = aday;
          print('BULUNDU ada $aday: ${veri0['properties']}');
          break;
        } catch (e) {
          print('ada $aday yok: $e');
        }
      }
      final veri = veri0!;
      final t0 = DateTime.now();
      final a = await Analiz.calistir(
        rings: halkalar(veri['geometry']),
        ilAd: ilI.ad,
        ilceAd: ilceI.ad,
        mahalleAd: mahI.ad,
        ada: ada,
        parselNo: no,
        ilAdlari: iller.map((e) => e.ad).toList(),
        onBakis: onBakis,
      );
      final kayit = Kayit(ilI.ad, ilceI.ad, mahI.ad, ada, no, veri, DateTime.now(), analiz: a);
      final p = Map<String, dynamic>.from((veri['properties'] as Map?) ?? const {});
      print('==== ${onBakis ? 'ÖN BAKIŞ' : 'TAM ANALİZ'} · ${DateTime.now().difference(t0).inSeconds} sn');
      for (final b in bilgiListesi(kayit, p, a)) {
        print('[${b.bolum}] ${b.baslik} · ${b.deger}${b.not == null ? '' : ' · ${b.not}'}');
      }
      print('-- erisim: ${a['erisim']}');
      print('-- egim: ${a['egim']}');
      print('-- bolge: ${a['bolgeOzeti']}');
      print('-- sular: ${a['sular']}');
      print('-- golDeniz: ${a['golDeniz']}');
      print('-- altyapi: ${a['altyapi']}');
      print('-- yapilar: ${a['yapilar']} sayi ${a['yapiSayisi']}');
      print('-- koyYerlesim: ${a['koyYerlesim']}');
      print('-- yapiParselleri: ${(a['yapiParselleri'] as List? ?? const []).take(8).toList()}');
      print('-- yollar: ${(a['yollar'] as List? ?? const []).map((y) => '${y['tur']} ${y['m']} kad=${y['kadastro']}').join(' | ')}');
      print('-- hizmet adayları (${Analiz.hizmetTeshis.length}):');
      for (final s in Analiz.hizmetTeshis) {
        print('   $s');
      }
      print('-- merkezler: ${(a['merkezler'] as List? ?? const []).map((m) => '${m['ad']} ${m['grup']} ${m['km']}').join(' | ')}');
      print('-- teşhis: ${a['teshis']}');
      print('-- süreler: ${a['sureler']}');
      print('-- hatalar: ${a['hatalar']}');
      if (!onBakis) {
        final mk = halkalar(veri['geometry']).expand((r) => r).toList();
        final la = mk.map((e) => e.latitude).reduce((x, y) => x + y) / mk.length;
        final lo = mk.map((e) => e.longitude).reduce((x, y) => x + y) / mk.length;
        final o = KoyOzeti.baslat(il: ilI.ad, ilce: ilceI.ad, koy: mahI.ad, lat: la, lon: lo, koyNufus: a['koyNufus'] as Map?);
        final s0 = DateTime.now();
        while (!o.bitti && DateTime.now().difference(s0).inMinutes < 20) {
          await Future.delayed(const Duration(seconds: 5));
        }
        print('==== KÖY · ${DateTime.now().difference(s0).inSeconds} sn · bitti=${o.bitti} · ${o.biten}/${o.toplam} · bekleyen ${o.bekleyenler}');
        print('-- kaynak süreleri: ${o.sureler}');
        for (final k in o.kartlar) {
          print('[KÖY] ${k.etiket} · ${k.baslik} · ${k.aciklama ?? ''} · ${k.satirlar.map((s) => s.metin).join(' / ')}');
        }
      }
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
