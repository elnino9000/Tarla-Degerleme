import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:tarla_degerleme/yol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/analiz.dart';
import 'package:tarla_degerleme/imar.dart';
import 'package:tarla_degerleme/main.dart';

void incelemeKontrol() {
  test('En özel taşıt izni kullanılır', () {
    expect(yolKisiti({'access': 'private', 'motorcar': 'yes'}), isNull);
    expect(yolKisiti({'motor_vehicle': 'no'}), contains('yasak'));
  });
  testWidgets('Parseller yan yana açılır', (tester) async {
    final a = Kayit(
      'Balıkesir',
      'Gönen',
      'Kocapınar',
      '172',
      '47',
      {},
      DateTime.now(),
      analiz: {
        'egim': {'yuzde': 19, 'tahmini': true},
      },
    );
    final b = Kayit('Bursa', 'İnegöl', 'A', '12', '6', {}, DateTime.now());
    SharedPreferences.setMockInitialValues({
      'gecmis_v1': jsonEncode([a.toJson(), b.toJson()]),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ParselInceleme(a, () => const SizedBox()),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Kayıtlı parsellerle karşılaştır'));
    await tester.pumpAndSettle();
    expect(find.text('12/6'), findsOneWidget);
    expect(find.text('%19 (tahmini)'), findsOneWidget);
  });
  test('Dışarıdan geçen ve kesen hatlar', () {
    const kare = [
      [XY(0, 0), XY(0, 10), XY(10, 10), XY(10, 0)],
    ];
    expect(cizgiParsel([const XY(-4, 5), const XY(14, 5)], kare).$1, 0);
    expect(cizgiParsel([const XY(-4, 13), const XY(14, 13)], kare).$1, 3);
    expect(
      parselParsel(kare, [
        [const XY(-1, 4), const XY(15, 4), const XY(15, 6), const XY(-1, 6)],
      ]),
      0,
    );
  });
  test('Yola oturmayan rota süresi verilmez', () {
    final rota = rotaNoktasi({'lat': 40.101572, 'lon': 27.603985}, 40.1, 27.6);
    expect(rota['distance'], inInclusiveRange(370, 390));
    expect(rotaYakin(rota['distance']), isFalse);
    expect(rotaYakin(50), isTrue);
    for (final x in [51, -1, null, double.nan]) expect(rotaYakin(x), isFalse);
  });
  test('Belediye ilanı aynı mahalle ada ve parsel içerir', () {
    const p = ImarParsel('Balıkesir', 'Altıeylül', 'Pamukçu', '229', '633');
    final ana = Uri.parse('https://www.balikesir.bel.tr/');
    const html =
        '<a href="/duyurular/plan">Altıeylül İlçesi Pamukçu Mahallesi 229 Ada 632, 633, 634 Parsellere ait imar planı teklifi</a>';
    expect(ImarDizini.ilan(html, ana, p), isNotNull);
    for (final kelime in ['Altıeylül', 'Pamukçu', '229', '633'])
      expect(
        ImarDizini.ilan(html.replaceAll(kelime, '1$kelime'), ana, p),
        isNull,
      );
    expect(
      ImarDizini.ilan(html.replaceAll('/duyurular', 'https://x.com'), ana, p),
      isNull,
    );
  });
  test('Geçmişte bozuk satır ve farklı ilde aynı numara', () async {
    final k = Kayit('Bursa', 'Merkez', 'A', '1', '2', {}, DateTime.now());
    final h = Kayit('Ordu', 'Merkez', 'A', '1', '2', {}, DateTime.now());
    expect(k.ayni(h), isFalse);
    SharedPreferences.setMockInitialValues({
      'gecmis_v1': jsonEncode([
        k.toJson(),
        null,
        {'veri': false},
        h.toJson(),
      ]),
    });
    expect(await Gecmis.oku(), hasLength(2));
  });
  test('Eğim güveni ve belediye bilgisi paylaşımda korunur', () {
    final a = {
      'analizTarih': '2026-01-01',
      'egim': {
        'kaynak': 'SRTM',
        'tahmini': true,
        'dagilim': {'duz': 70},
      },
      'imarRapor': {
        'host': 'x.bel.tr',
        'veri': {'Plan kararı': 'Park'},
      },
    };
    final sat = incelemeSatirlari(a, 1000);
    expect(sat.any((x) => x.deger == 'Park'), isTrue);
    expect(sat.any((x) => x.deger.contains('700 m²')), isFalse);
    expect(incelemeSatirlari({}, 1000), isEmpty);
  });
}
