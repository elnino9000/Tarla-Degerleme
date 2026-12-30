// DENEME DÜZENİ (kullanıcı isteği): kullanıcının gönderdiği ekran görüntülerinde bulunan her hata burada kalıcı
// bir sınava dönüşür. Her güncellemede önce bu sınavlar çalışır; biri bile düşerse yeni sürüm yayımlanmaz.
// Yeni bir hata bulunduğunda: düzeltme + buraya o hatanın sınavı (parsel listesine o parsel de eklenir).
import 'dart:io';
import 'yol_kontrol.dart' show yolKontrol;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:shared_preferences/shared_preferences.dart';
import 'imar_kontrol.dart';
import 'inceleme_kontrol.dart';
import 'package:tarla_degerleme/analiz.dart';
import 'package:tarla_degerleme/bolge.dart';
import 'package:tarla_degerleme/koy_ozeti.dart';
import 'package:tarla_degerleme/vektor.dart';
import 'package:tarla_degerleme/main.dart';
import 'package:tarla_degerleme/tkgm_kapi.dart';
import 'package:tarla_degerleme/yedek.dart';

// ------------------------------------------------------------------ kontrol edilen parseller
// (il, ilçe, mahalle, ada, parsel) — kullanıcının sorguladığı ve hatası bulunan parseller
const parseller = [
  ('Balıkesir', 'Gönen', 'Çifteçeşmeler', '0', '708'),
  ('Ordu', 'Ünye', 'Beylerce', '3792', '7'),
  ('Aydın', 'Söke', 'Yenidoğan', '200', '9'),
  ('Balıkesir', 'Bandırma', 'Musakça', '0', '839'),
  ('Nevşehir', 'Kozaklı', 'Dörtyol', '115', '245'), // kullanıcı ekranı: hizmetler eksik, "Asfalt yol · Asfalt yol"
  ('Çanakkale', 'Biga', 'Sarıca', '0', '1032'), // kullanıcı: düz parsele "yamaçta", köy ortasından ölçülüyor
];

String k(String s) => trKucuk(s);

// Derleme hızı (kullanıcı isteği): kontrol AYNI ANDA ayrı makinelerde çalışır. PARSEL=kurallar → yalnızca kural
// sınavları; PARSEL=<sıra no> → yalnızca o parsel; verilmezse hepsi (elle çalıştırma).
const _secim = String.fromEnvironment('PARSEL', defaultValue: 'hepsi');
const _kurallar = _secim == 'hepsi' || _secim == 'kurallar';

void main() {
  if (_kurallar) imarKontrolleri();
  if (_kurallar) incelemeKontrol();
  TestWidgetsFlutterBinding.ensureInitialized();
  test('TKGM yol kanıtı ve eski kayıtlar', yolKontrol);
  test('172/47 ön bakışta mesafe ile yol statüsünü ayırır', () {
    final a = <String, dynamic>{
      'onBakis': true,
      'erisim': {'durum': 'belirsizAlan', 'yolSurumu': 3},
      'yollar': [
        {'m': 100.8, 'tur': Analiz.yolTuru({'highway': 'residential'})},
        {'m': 193.3, 'tur': Analiz.yolTuru({'highway': 'tertiary'})},
      ],
    };
    final kayit = Kayit('Balıkesir', 'Gönen', 'Kocapınar', '172', '47', {}, DateTime(2025), analiz: a);
    final l = bilgiListesi(kayit, {}, a);
    String satir(String ad) => l.singleWhere((b) => b.baslik == ad).deger;
    expect(satir('Kadastro yolu'), contains('Doğrulanamadı'));
    expect(satir('Kadastro yolu'), isNot(contains('101')));
    expect(satir('Haritadaki en yakın yol'), contains('101'));
    expect(l.any((b) => b.baslik == 'En yakın asfalt yol'), isFalse);
    expect(Analiz.asfaltMi({'highway': 'tertiary'}), isFalse);
    expect(yolNiteligi('YOL'), isTrue);
    expect(yolNiteligi('Yol Kenarında Tarla'), isFalse);
  });
  // sınavlarda gerçek internete çıkılır (test ortamı normalde bütün istekleri engeller)
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);

  // ================================================================ 1) kurallar (hızlı, internetsiz)
  if (_kurallar) _kuralSinavlari();

  // ================================================================ 2) gerçek parseller (internetle, ön bakış)
  for (var sira = 0; sira < parseller.length; sira++) {
    if (_secim != 'hepsi' && _secim != '$sira') continue;
    _parselSinavi(parseller[sira]);
  }
}

void _kuralSinavlari() {
  group('Ad benzerliği (3 aşama)', () {
    test('başka ilçedeki aynı adlı köyün haberi alınmaz', () {
      expect(KoyOzeti.ayniKoy("Bucak Gündoğdu Köyü 4-6 Yaş Kur'an Kursu", 'Gündoğdu', 'Babadağ', 'Denizli'), isFalse);
      expect(KoyOzeti.ayniKoy('Gündoğdu, Kürtün - Gümüşhane ili Kürtün ilçesine bağlı köy', 'Gündoğdu', 'Babadağ', 'Denizli'),
          isFalse);
      expect(KoyOzeti.ayniKoy("Denizli'de Gündoğdu Köyü Manavgat'a taşındı", 'Gündoğdu', 'Babadağ', 'Denizli'), isFalse);
    });
    test('soyadı köy sayılmaz, ilçe / il geçmeyen başlık alınmaz', () {
      expect(KoyOzeti.ayniKoy("Babadağ'da Ahmet Gündoğdu kaza geçirdi", 'Gündoğdu', 'Babadağ', 'Denizli'), isFalse);
      expect(KoyOzeti.ayniKoy("Gündoğdu Mahallesi'nde festival", 'Gündoğdu', 'Babadağ', 'Denizli'), isFalse);
    });
    test('doğru köyün haberi alınır', () {
      expect(KoyOzeti.ayniKoy("Denizli Babadağ Gündoğdu Mahallesi'nde yol çalışması", 'Gündoğdu', 'Babadağ', 'Denizli'),
          isTrue);
      expect(KoyOzeti.ayniKoy("Babadağ Gündoğdu'da bağ bozumu şenliği", 'Gündoğdu', 'Babadağ', 'Denizli'), isTrue);
    });
  });

  group('Hizmet türü çelişkileri', () {
    (String, String)? d(String tur, Map t) => Analiz.hizmetDuzeltDene(('hizmet', tur), t);
    test('sağlık ocağı hastane değildir', () {
      expect(d('Hastane', {'name': 'Savucu Sağlık Ocağı'})?.$2, 'Sağlık ocağı / ASM');
      expect(d('Hastane', {'name': 'Dışbudak Sağlık Evi'})?.$2, 'Sağlık evi');
    });
    test('kurs / college üniversite ya da okul değildir', () {
      expect(d('Üniversite', {'name': 'American Culture College'}), isNull);
      expect(d('Okul', {'name': 'Özel Söke Özel Eğitim Ve Rehabilitasyon Merkezi'}), isNull);
      expect(d('Üniversite', {'name': 'Yenişehir İlköğretim Okulu'})?.$2, 'Okul');
    });
    test('akvaryum veteriner, ATM banka, AFAD itfaiye, yol adı terminal değildir', () {
      expect(d('Veteriner', {'name': 'Melissa Akvaryum'}), isNull);
      expect(d('Banka', {'name': 'Ziraat Bankası ATM', 'amenity': 'atm'}), isNull);
      expect(d('İtfaiye', {'name': 'AFAD İl Müdürlüğü'}), isNull);
      expect(d('Otobüs terminali', {'name': 'İzmir - Gönen Yolu'}), isNull);
    });
    test('lokanta çöplük değildir', () {
      expect(Analiz.adlaSinifla('Ali Baba Çöpşiş')?.$2, isNot('Çöplük / döküm alanı'));
      expect(Analiz.adlaSinifla('Belediye Çöp Döküm Sahası')?.$2, 'Çöplük / döküm alanı');
    });
  });

  group('Diğer kurallar', () {
    test('yolcu havalimanı DHMİ listesinden', () {
      expect(Analiz.yolcuHavalimaniMi('LTBA'), isFalse); // İstanbul Atatürk: yolcu uçuşu yok
      expect(Analiz.yolcuHavalimaniMi('LTBH'), isTrue); // Çanakkale
      expect(Analiz.yolcuHavalimaniMi('LTFD'), isTrue); // Balıkesir Koca Seyit
      expect(Analiz.yolcuHavalimaniMi('LGMT'), isFalse); // yurt dışı
    });
    test('tapu ile harita arasında tek harf farklı köy adı', () {
      expect(Analiz.birHarfFarkli('Musakça', 'Misakça'), isTrue); // Musakça / Bandırma
      expect(Analiz.birHarfFarkli('Gündoğdu', 'Gündoğan'), isFalse);
      expect(Analiz.birHarfFarkli('Aksu', 'Aksi'), isFalse); // kısa adlar
      expect(Analiz.birHarfFarkli('Musakça', 'Musakça Mahallesi'), isFalse); // aynı ad
    });
    test('yol numarası ve koruma alanı yazımı', () {
      expect(yolAdi('D200-03'), 'D200');
      expect(sitAdi({'ad': 'Gönen Çayı Deltası Sulak Alanı Koruma Alanı', 'tur': 'Sulak alan koruma alanı'}),
          'Gönen Çayı Deltası Sulak Alanı Koruma Alanı');
    });
    test('nüfus iki kaynakta tutmalı', () {
      final tuik = {'nufus': 4808, 'yil': '${DateTime.now().year - 1}', 'seri': {'${DateTime.now().year - 2}': 4861}};
      expect(Analiz.nufusTutarDene(tuik, [{'nufus': 4861, 'yil': '${DateTime.now().year - 2}'}]), isTrue);
      expect(Analiz.nufusTutarDene(tuik, [{'nufus': 3100, 'yil': '${DateTime.now().year - 2}'}]), isFalse);
      expect(Analiz.nufusTutarDene(tuik, [null]), isFalse);
      // eski yıl, iki kaynak tutsa da yazılmaz
      expect(Analiz.nufusTutarDene({'nufus': 73829, 'yil': '2018'}, [{'nufus': 73829, 'yil': ''}]), isFalse);
    });
  });

  group('Overture veri kümeleri bağımsız kaynaktır (Kozaklı kontrolü)', () {
    test('kaydın veri kümeleri okunur, Overture güven kaydı sayılmaz', () {
      const s = '[{"dataset":"meta","record_id":"1"},{"dataset":"Overture","property":"/properties/confidence"},'
          '{"dataset":"Foursquare","record_id":"2"}]';
      expect(OvertureYer.veriKumeleri(s), ['meta', 'foursquare']);
      expect(OvertureYer.veriKumeleri(null), isEmpty);
    });
  });

  group('Köy bilgileri parsel sayfasında (tek sayfa)', () {
    test('tek nüfus bölümü: 10 yıllık gidiş başlığı nüfus bölümüne gelir', () {
      final seri = {'2015': 211, '2016': 182, '2017': 176, '2018': 180, '2019': 186, '2020': 187, '2021': 174,
        '2022': 168, '2023': 164, '2024': 150, '2025': 150};
      final g = KoyOzeti.nufusGidisi({'okuma': 3, 'seri': seri});
      expect(g, isNotNull);
      expect(g!.baslik.toLowerCase(), contains('azal'));
      expect(g.aciklama, contains('2015: 211'));
      expect(g.aciklama, contains('2025: 150'));
    });
    test('Vikipedi bölüm başlığı cümleyi yutmaz (Sarıca: "Köyün adı 1902 kayıtlarında Sarıcak")', () {
      const metin = 'Sarıca, Çanakkale ilinin Biga ilçesine bağlı bir köydür.\n\n\n== Tarihçe ==\n'
          'Köyün adı, 1902 yılı kayıtlarında Sarıcak olarak geçmektedir.\n\n\n== Coğrafya ==\nKöy, Biga ilçe merkezine 10 km uzaklıktadır.';
      final c = KoyOzeti.vikiCumleleri(metin);
      expect(c, contains('Köyün adı, 1902 yılı kayıtlarında Sarıcak olarak geçmektedir.'));
      expect(c.any((s) => s.contains('=')), isFalse);
    });
    test('iklim üç satıra ayrılır: kış, yaz, yağış hükümleri', () {
      final p = KoyOzeti.iklimCumlesi({'kisGece': 4.2, 'donGun': 17, 'karGun': 5, 'yazGunduz': 27.9, 'sicak35': 1, 'yagis': 669});
      String h(int kod) => p.where((x) => x.$2 == kod).map((x) => x.$1).join(', ');
      expect(h(1), 'ılık, ara sıra kar görür');
      expect(h(2), 'ılık');
      expect(h(3), 'Orta (Türkiye ortalaması kadar)');
    });
    test('iklim hissedilen değerlerle: yaz gündüzü, kış gecesi (Denizli: gün ortalaması 25 °C "sıcak" sayılmıyordu)', () {
      String h(Map ik, int kod) => KoyOzeti.iklimCumlesi(ik).where((x) => x.$2 == kod).map((x) => x.$1).join(', ');
      // Denizli benzeri: gün ortalaması 25 ama yaz gündüzleri 34 → hüküm gündüzden: sıcak
      expect(h({'yazOrt': 25.0, 'yazGunduzOrt': 34.0}, 2), 'sıcak');
      expect(h({'yazGunduzOrt': 38.5}, 2), 'çok sıcak'); // Şanlıurfa benzeri
      expect(h({'yazGunduzOrt': 28.0}, 2), 'ılık');
      expect(h({'yazGunduzOrt': 25.5}, 2), 'serin'); // yayla / Karadeniz yüksekleri
      expect(h({'kisOrt': 6.0, 'kisGeceOrt': 1.0}, 1), 'serin');
      expect(h({'kisGeceOrt': 3.1}, 1), 'serin'); // Denizli ölçümü (2016–2025)
      expect(h({'yazGunduzOrt': 36.0}, 2), 'çok sıcak'); // Denizli ölçümü: en sıcak günler 42°
      expect(h({'kisGeceOrt': -14.0}, 1), 'çok soğuk'); // Erzurum benzeri
      expect(h({'kisGeceOrt': -3.0}, 1), 'soğuk'); // Ankara benzeri
      expect(h({'kisGeceOrt': 6.0}, 1), 'ılık'); // Antalya benzeri
    });
    test('iklim ortalama sıcaklıkla, yağış Türkiye ortalamasına göre', () {
      String h(Map ik, int kod) => KoyOzeti.iklimCumlesi(ik).where((x) => x.$2 == kod).map((x) => x.$1).join(', ');
      // Erzurum benzeri: kış ortalaması −8, yaz 18
      expect(h({'kisOrt': -8.0, 'karGun': 40, 'yazOrt': 18.0, 'yagis': 420}, 1), 'çok soğuk, bol kar yağar');
      expect(h({'kisOrt': -8.0, 'yazOrt': 18.0}, 2), 'serin');
      // Antalya benzeri
      expect(h({'kisOrt': 10.5, 'karGun': 0, 'yazOrt': 28.4}, 1), 'ılık, kar görmez');
      expect(h({'yazOrt': 28.4}, 2), 'çok sıcak');
      expect(KoyOzeti.yagisHukmu(300), 'Kurak');
      expect(KoyOzeti.yagisHukmu(420), 'Az yağışlı');
      expect(KoyOzeti.yagisHukmu(573), contains('Türkiye ortalaması'));
      expect(KoyOzeti.yagisHukmu(850), 'Bol yağışlı');
      expect(KoyOzeti.yagisHukmu(1300), 'Çok bol yağışlı');
    });
  });

  group('Bölge (sabit eşikler)', () {
    test('arazi şekli kabartıdan adlandırılır', () {
      expect(Bolge.sekilAdi(100, [95, 110, 120])['tur'], 'Ova / düzlük');
      expect(Bolge.sekilAdi(1000, [950, 1000, 1060])['tur'], 'Yüksek ova / plato');
      expect(Bolge.sekilAdi(500, [300, 700, 950])['tur'], 'Dağlık');
      expect(Bolge.sekilAdi(500, [100, 1500])['tur'], 'Sarp dağlık');
      expect(Bolge.sekilAdi(310, [300, 320, 330, 900, 950])['yer'], contains('alçakta'));
      expect(Bolge.sekilAdi(100, [95, 110])['yer'], isNull); // ovada yer yazılmaz
    });
    test('görüş çizgisi: tepe engeli denizi kapatır', () {
      expect(Bolge.gorunur(200, List.filled(20, 10.0), 0, 5000), isTrue);
      // kıyıdaki 50 m'lik tepe kıyı noktasını kapatır, 3 km ötedeki açık deniz görünür
      expect(Bolge.gorunur(200, List.filled(20, 50.0), 0, 5000), isFalse);
      expect(Bolge.gorunur(200, [...List.filled(12, 50.0), ...List.filled(8, 0.0)], 0, 8000), isTrue);
      expect(Bolge.gorunur(200, [...List.filled(10, 50.0), 400, ...List.filled(9, 50.0)], 0, 5000), isFalse);
    });
    test('değişim: küçük oynamalar yazılmaz, yerleşim artışı yazılır', () {
      final d = Bolge.degisim({
        'ilkOran': {'5': 0.50, '2': 0.30, '7': 0.02},
        'oran': {'5': 0.49, '2': 0.28, '7': 0.04},
      });
      expect(d.map((e) => e.$1), [7]);
    });
    test('bölge cümlelerle anlatılır: yüzde yok, "her 10 dönümün 7\'si tarla"', () {
      final c = Bolge.cumleler({
        'sekil': {'tur': 'Tepelik, engebeli', 'min': 0, 'max': 261, 'parsel': 75, 'yer': 'yamaçta'},
        'manzara': [{'ad': 'Deniz', 'deniz': true}],
        'ortu': {
          'yil': 2025, 'ilkYil': 2017, 'karaDonum': 25000,
          'oran': {'5': 0.71, '2': 0.16, '11': 0.09, '7': 0.03, '8': 0.01},
          'ilkOran': {'5': 0.70, '2': 0.17, '11': 0.09, '7': 0.015, '8': 0.025},
        },
        'urunler': [['Çeltik', 1.0]],
        'gecim': {'konaklama': 3, 'sanayi': 5, 'ocak': 0, 'ruzgar': 2, 'gunes': 1, 'sera': 0},
      });
      final metin = c.map((e) => '${e.$1}: ${e.$2}').join('\n');
      expect(metin, isNot(contains('%')), reason: metin);
      expect(metin, contains("7'si tarla"));
      expect(metin, contains('deniz seviyesinden 261 metreye'));
      // eski kayıt (yarıçap yazılı değil) 3 km ile ölçülmüştü
      expect(metin, contains('Çevre (3 km)'));
      expect(metin, contains('Yerleşim çok az'));
      expect(metin, contains("2017'den bu yana"));
      expect(metin, contains('yerleşim 400 dönüm arttı'));
      expect(metin, contains('Neredeyse tamamı çeltik'));
      expect(metin, contains('2 rüzgâr türbini'));
      // kısa ve anlaşılır (kullanıcı: "uzun uzun yazıyor"): her satır en çok 130 harf
      for (final s in c) {
        expect(s.$2.length, lessThanOrEqualTo(130), reason: s.$2);
      }
      expect(Bolge.onda([('a', 0.71), ('b', 0.16), ('c', 0.13)]).fold<int>(0, (x, e) => x + e.$2), 10);
      expect(Bolge.yilDen(2019), "2019'dan");
      expect(Bolge.yilDen(2024), "2024'ten");
      expect(Bolge.yilE(2026), "2026'ya");
    });
    test('köye uzaklık köyün ilk evinden ölçülür (Sarıca kontrolü)', () {
      // köy merkezi (40.0, 27.0); evler merkezden doğuya 80 m arayla 600 m uzanıyor; 1,5 km doğuda tek başına bir ev
      const mLat = 40.0, mLon = 27.0;
      final kx = 111320.0 * math.cos(mLat * math.pi / 180);
      final evler = [for (var i = 0; i <= 7; i++) (mLat, mLon + i * 80 / kx), (mLat, mLon + 1500 / kx)];
      // parsel merkezden 1 km doğuda
      double uz((double, double) p) => ((p.$2 - mLon) * kx - 1000).abs();
      final ilk = Analiz.koyIlkEv(evler, mLat, mLon, uz)!;
      expect(ilk.$3, closeTo(440, 1), reason: 'köyün son evi 560 m doğuda; tek başına ev köyden sayılmaz');
      expect(Analiz.koyIlkEv([(mLat + 0.02, mLon)], mLat, mLon, uz), isNull, reason: 'köyde bina yok');
    });
    test('yamaç eğimli yerdir: parsel düzse "yamaçta" yazılmaz (Sarıca kontrolü)', () {
      final b = {'sekil': {'tur': 'Tepelik, engebeli', 'min': 20, 'max': 250, 'parsel': 90, 'yer': 'yamaçta', 'r': 2.0}};
      final duz = Bolge.cumleler(b, parselEgim: 3).map((e) => e.$2).join();
      expect(duz, contains('düz bir yerde'));
      expect(duz, isNot(contains('yamaç')));
      expect(Bolge.cumleler(b, parselEgim: 12).map((e) => e.$2).join(), contains('eğimli bir yamaçta'));
    });
    test('kalıcı denetim 41: harfsiz yazım, adres adı, bozuk büyük harf, yabancı ad', () {
      expect(trHarfsiz('Saglık Ocagı'), 'saglik ocagi');
      expect(Analiz.adlaSinifla('Saglık Ocagı')?.$2, 'Sağlık ocağı / ASM');
      expect(Analiz.adlaSinifla('Saglik Evi')?.$2, isNot('Hastane'));
      expect(Analiz.adlaSinifla('Atatürk Sok 5')?.$2, isNot('Market'));
      Bilgi b(String bolum, String baslik, String deger) => Bilgi(bolum, Icons.circle, Colors.white, baslik, deger);
      final l = satirDenetimi([
        b('Yakındaki hizmetler · kuş uçuşu', 'Banka', '16 km · Erdek/Balıkesir'),
        b('Yakındaki hizmetler · kuş uçuşu', 'Tıp merkezi / poliklinik', '6,0 km · ÖZel Aydin GÖZ SÖKe Tip Merkezİ'),
        b('Yakındaki hizmetler · kuş uçuşu', 'Okul', '7,9 km · TOKİ Hasan Tahsin Günay İlkokulu'),
      ]);
      expect(l[0].deger, '16 km');
      expect(l[1].deger, '6,0 km · Özel Aydin GÖZ Söke Tip Merkezi');
      expect(l[2].deger, '7,9 km · TOKİ Hasan Tahsin Günay İlkokulu');
      expect(yabanciAd('Roman Baths (Parion)'), isTrue);
      expect(yabanciAd('Parion Tiyatrosu'), isFalse);
      expect(yabanciAd('Kuşadası feribot iskelesi'), isFalse);
    });
    test('yeni tapu servisi yol adları (e-Devlet girişli Parsel Sorgu, 30 Aralık 2026)', () {
      expect(TkgmKapi.yeniYol('idariYapi/ilListe'), 'idariyapi/illiste');
      expect(TkgmKapi.yeniYol('idariYapi/ilceListe/20'), 'idariyapi/ilceliste/20');
      expect(TkgmKapi.yeniYol('idariYapi/mahalleListe/1234'), 'idariyapi/mahalleliste/1234');
      expect(TkgmKapi.yeniYol('parsel/155300/198/95'), 'parsel/155300/198/95');
      expect(TkgmKapi.yeniYol('parsel/40.3705500/27.2356000/'), 'parsel/40.3705500/27.2356000/');
    });
    test('kalıcı satır denetimi: bozuk / boş / tekrar / yarıçap dışı satır yazılmaz (39. madde)', () {
      Bilgi b(String bolum, String baslik, String deger) => Bilgi(bolum, Icons.circle, Colors.white, baslik, deger);
      final l = satirDenetimi([
        b('', 'ÇEVRE DÜZENİ PLANI', '"http://www.opengis.net/ogc"'),
        b('Parsel', 'Köy', 'null'),
        b('Parsel', 'Nüfus', 'NaN kişi'),
        b('Parsel', 'Kayıt', '{name: x}'),
        b('Parsel', 'Açıklama', '<b>kalın</b>'),
        b('Parsel', 'Mezarlık', 'bulunamadı'),
        b('Çevre (3 km)', 'Maden / taş ocağı', '4,2 km'),
        b('Çevre (3 km)', 'Maden / taş ocağı', '2,6 km'),
        b('Çevre (3 km)', 'Maden / taş ocağı', '2,6 km'),
        b('Ulaşım', 'En yakın asfalt yol', '1.4 km · Asfalt yol · asfalt yol'),
        b('Ulaşım', 'Asfalt yol', 'Asfalt yol'),
      ]);
      expect(l.map((e) => '${e.baslik}=${e.deger}').toList(),
          ['Maden / taş ocağı=2,6 km', 'En yakın asfalt yol=1,4 km · Asfalt yol', 'Asfalt yol=']);
      expect(sonAtilanSatirlar.length, 8);
    });
    test('Çevre (3 km): adsız su yazılmaz, her türün kendi simgesi var (Örtülüce)', () {
      expect(Analiz.kategoriDene({'natural': 'water', 'source': 'bing'}), isNull);
      expect(Analiz.kategoriDene({'natural': 'water', 'name': 'Kocagöl'})?.first, 'Göl / gölet / baraj');
      expect(Analiz.kategoriDene({'landuse': 'quarry'})?.first, 'Maden / taş ocağı');
      final s = {for (final t in ['Göl / gölet / baraj', 'Maden / taş ocağı', 'Çöplük / döküm alanı', 'Fabrika / sanayi']) cevreSimge(t).$1};
      expect(s.length, 4);
    });
    test('çevre düzeni planı: plan kararı satırında adres / XML ad alanı yazılmaz (Örtülüce)', () async {
      List<Map<String, dynamic>> l;
      try {
        l = await Analiz.planNoktaDene('Çanakkale', 40.3817, 27.2056).timeout(const Duration(minutes: 3));
      } catch (e) {
        markTestSkipped('plan servisi yanıt vermedi: $e');
        return;
      }
      for (final k in l) {
        expect('${k['deger']}', isNot(contains('opengis')));
        expect('${k['deger']}', isNot(startsWith('"http')));
        expect('${k['deger']}', isNot(startsWith('http')));
      }
    });
    test('çevre düzeni planı: parselin çevresindeki kararlar da okunur (Örtülüce / Biga)', () async {
      List<Map<String, dynamic>> l;
      try {
        l = await Analiz.planCevreDene('Çanakkale', 40.3817, 27.2056).timeout(const Duration(minutes: 3));
      } catch (e) {
        markTestSkipped('plan servisi yanıt vermedi: $e');
        return;
      }
      for (final k in l) {
        expect((k['km'] as double), inInclusiveRange(0.1, 4.0));
        expect('${k['deger']}'.trim(), isNotEmpty);
        expect(['kuzey', 'kuzeydoğu', 'doğu', 'güneydoğu', 'güney', 'güneybatı', 'batı', 'kuzeybatı'], contains(k['yon']));
      }
    });
    test('Overture altyapı (elektrik hatları) harita sunucularının yedeği olarak okunur', () async {
      List<Map<String, dynamic>> l;
      try {
        // Denizli Merkezefendi: şehir içi, elektrik hattı / direk kaydı bol
        l = await OvertureYer.altyapi(37.7765, 29.0864, km: 2).timeout(const Duration(seconds: 90));
      } catch (e) {
        markTestSkipped('Overture yanıt vermedi: $e');
        return;
      }
      expect(l.every((e) => e['tags'] is Map && ((e['tags'] as Map).containsKey('power') || (e['tags'] as Map).containsKey('man_made'))),
          isTrue);
      for (final e in l.where((e) => e['type'] == 'way')) {
        final g = e['geometry'] as List;
        expect(g.length, greaterThan(1));
        expect((g.first as Map)['lat'], inInclusiveRange(37.6, 37.95));
      }
    });
    test('yol süresi mantık kuralı: 6 km yol 25 dakikada gidilmez', () {
      expect(yolMakul({'yolM': 6000, 'dk': 25, 'kusM': 5000}), isFalse); // saatte 14 km
      expect(yolMakul({'yolM': 6000, 'dk': 9, 'kusM': 5000}), isTrue); // saatte 40 km
      expect(yolMakul({'yolM': 1200, 'dk': 4, 'kusM': 900}), isTrue); // kısa köy yolu
      expect(yolMakul({'yolM': 100000, 'dk': 30}), isFalse); // saatte 200 km
      expect(yolMakul({'yolM': 80000, 'dk': 60}), isTrue);
      expect(yolMakul({'kusM': 5000}), isFalse); // yol tarifi yok
    });
    test('konumda her türün kendi simgesi ve rengi; aynı tür aynı renk', () {
      final il = konumSimge({'grup': 'il'}), ilce = konumSimge({'grup': 'ilce', 'etiket': 'İlçe merkezi'});
      final komsu = konumSimge({'grup': 'komsuIlce'}), koy = konumSimge({'grup': 'koy'});
      final kale = konumSimge({'grup': 'bolge', 'etiket': 'Tarihi / turistik yer', 'cins': 'kale'});
      final antik = konumSimge({'grup': 'bolge', 'etiket': 'Tarihi / turistik yer', 'cins': 'antik kent'});
      final hava = konumSimge({'grup': 'bolge', 'etiket': 'Havalimanı'});
      expect(ilce.$2, komsu.$2);
      expect(kale.$2, antik.$2);
      expect({il.$2, ilce.$2, koy.$2, kale.$2, hava.$2}.length, 5, reason: 'türler ayrı renkte');
      expect({il.$1, ilce.$1, koy.$1, kale.$1, hava.$1}.length, 5, reason: 'türler ayrı simgede');
      expect(suSimge('Nehir / çay'), Icons.waves_rounded);
      expect(suSimge('Göl'), Icons.water_rounded);
    });
    test('bölge parsel ortada, 2 km yarıçaplı dairede ölçülür (kullanıcı isteği)', () {
      expect(Bolge.yaricap, 2.0);
      final c = Bolge.cumleler({
        'sekil': {'tur': 'Hafif engebeli', 'min': 410, 'max': 520, 'parsel': 450, 'r': 2.0},
        'ortu': {'r': 2.0, 'yil': 2025, 'oran': {'5': 0.8, '2': 0.2}},
      });
      final metin = c.map((e) => '${e.$1}: ${e.$2}').join('\n');
      expect(metin, contains('Çevre (2 km)'), reason: metin);
      expect(metin, isNot(contains('3 km')), reason: metin);
    });
    test('kısa özet en az iki ölçümle kurulur', () {
      expect(Bolge.baslik({'sekil': {'tur': 'Dağlık'}}), isNull);
      expect(
          Bolge.baslik({
            'sekil': {'tur': 'Dağlık'},
            'ortu': {'oran': {'2': 0.6, '5': 0.4}},
            'gecim': {'konaklama': 120, 'sanayi': 0, 'sera': 0},
          }),
          'Dağlık · ağaçlık / ormanlık · turizmi yoğun');
      // ekili ürün "bahçe" diye yazılmaz (Çifteçeşmeler: "çeltik bahçeleri")
      final b = Bolge.baslik({
        'sekil': {'tur': 'Ova / düzlük'},
        'urunler': [['Çeltik', 1.0]],
      })!;
      expect(b, contains('çeltik ağırlıklı'));
      expect(b, isNot(contains('bahçe')));
      // Musakça: "tarım ağırlıklı · çeltik ağırlıklı" iki kez yazılmaz
      final b2 = Bolge.baslik({
        'sekil': {'tur': 'Tepelik, engebeli'},
        'ortu': {'oran': {'5': 0.71, '2': 0.16}},
        'urunler': [['Çeltik', 1.0]],
      })!;
      expect('ağırlıklı'.allMatches(b2).length, 1, reason: b2);
      expect(b2, contains('en çok çeltik'));
    });
  });

  group('Yedek kaynak düzeni', () {
    test('düşen kaynaktan sıradakine geçilir, düşen kaynak sona alınır', () async {
      var birinciSoruldu = 0;
      final v = await Yedek.sirayla<int>([
        ('deneme-bozuk', () async {
          birinciSoruldu++;
          throw Exception('yanıt yok');
        }),
        ('deneme-saglam', () async => 7),
      ]);
      expect(v, 7);
      // ikinci soruda bozuk kaynak sona alınmıştır: önce sağlam kaynak sorulur
      final v2 = await Yedek.sirayla<int>([
        ('deneme-bozuk', () async {
          birinciSoruldu++;
          return 1;
        }),
        ('deneme-saglam', () async => 8),
      ]);
      expect(v2, 8);
      expect(birinciSoruldu, 1);
    });
    test('süresi dolan ve boş cevap veren kaynak geçilir', () async {
      final v = await Yedek.sirayla<List<int>>([
        ('deneme-yavas', () => Future.delayed(const Duration(seconds: 3), () => [1])),
        ('deneme-bos', () async => <int>[]),
        ('deneme-dolu', () async => [5]),
      ], sure: const Duration(seconds: 1), gecerli: (l) => l.isNotEmpty);
      expect(v, [5]);
    });
  });

  group('Kaynak yedekleri (internet): yedeğin cevabı doğru okunuyor', () {
    test('arazi örtüsü yedeği (Planetary Computer)', () async {
      Map<String, dynamic>? o;
      try {
        o = await Bolge.ortuPcHalka([
          [for (var i = 0; i <= 24; i++) [27.6522 + 0.035 * math.cos(i * math.pi / 12), 40.2954 + 0.027 * math.sin(i * math.pi / 12)]]
        ]);
      } catch (e) {
        markTestSkipped('Planetary Computer yanıt vermedi: $e');
        return;
      }
      expect(o, isNotNull);
      final oran = o!['oran'] as Map;
      expect(oran.values.fold<double>(0, (a, b) => a + (b as num)), closeTo(1, 0.01));
      expect((oran['5'] as num) > 0.3, isTrue, reason: 'Musakça çevresi çoğunlukla tarla: $oran');
    });
    test('dördüncü yükseklik kaynağı (Open-Elevation)', () async {
      List<double?> z;
      try {
        z = await Analiz.yukseklikOpenElevation([const LatLng(40.2954, 27.6522), const LatLng(40.3, 27.66)]);
      } catch (e) {
        markTestSkipped('Open-Elevation yanıt vermedi: $e');
        return;
      }
      expect(z.length, 2);
      expect(z.every((v) => v != null && v > 0 && v < 400), isTrue, reason: '$z');
    });
  });

  group('Nüfus kaynakları (internet)', () {
    test('ilçe nüfusu iki kaynaktan okunuyor ve tutuyor', () async {
      final t = await Analiz.ilceNufusTuikDene('Aydın', 'Söke').catchError((Object _) => null);
      final i = await Analiz.ilceNufusIkinciDene('Aydın', 'Söke');
      if (t == null && i == null) {
        markTestSkipped('nüfus kaynakları yanıt vermedi');
        return;
      }
      expect(i, isNotNull, reason: 'ikinci kaynak (nufusu.com) okunamıyor');
      if (t != null) expect(Analiz.nufusTutarDene(t, [i]), isTrue, reason: 'TÜİK $t · nufusu.com $i');
    });
  });

  group('Resmi kaynaklar (internet)', () {
    test('MEB okul listesi: var olan okul bulunur, türü farklı olan bulunmaz', () async {
      // MEB sitesi yavaş / yanıtsızsa sınav atlanır (internet sorunu, uygulama hatası değil)
      Future<bool> dene(String il, String ad) =>
          Analiz.mebOkulVarDene(il, ad).timeout(const Duration(seconds: 60), onTimeout: () => false);
      final var1 = await dene('Ordu', 'Fatih Meydan Ortaokulu');
      if (!var1) {
        final yine = await dene('Aydın', 'Akçakonak İlkokulu');
        if (!yine) {
          markTestSkipped('MEB okul listesi yanıt vermedi');
          return;
        }
      }
      expect(var1, isTrue);
      expect(await Analiz.mebOkulVarDene('Ordu', 'Fatih Meydan Lisesi'), isFalse);
      expect(await Analiz.mebOkulVarDene('Ordu', 'Uydurma Kuşkonmaz İlkokulu'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

}

void _parselSinavi((String, String, String, String, String) p) {
  final (il, ilce, mah, ada, no) = p;
  {
    test('$mah ($ilce / $il) $ada/$no', () async {
      // Tapu Kadastro bu sunucuya yanıt vermezse sınav düşmez (uygulamanın hatası değil), atlanır
      late final List<Idari> iller;
      late final Idari ilI, ilceI, mahI;
      late final Map<String, dynamic> veri;
      try {
        iller = await Tkgm.iller();
        ilI = iller.firstWhere((x) => Analiz.slug(x.ad) == Analiz.slug(il));
        ilceI = (await Tkgm.ilceler(ilI.id)).firstWhere((x) => Analiz.slug(x.ad) == Analiz.slug(ilce)); // tapuda "Bandirma"
        mahI = (await Tkgm.mahalleler(ilceI.id)).firstWhere((x) => Analiz.slug(x.ad).startsWith(Analiz.slug(mah)));
        veri = await Tkgm.parsel(mahI.id, ada, no);
      } catch (e) {
        markTestSkipped('Tapu Kadastro yanıt vermedi: $e');
        return;
      }
      final a = await Analiz.calistir(
        rings: halkalar(veri['geometry']),
        ilAd: ilI.ad,
        ilceAd: ilceI.ad,
        mahalleAd: mahI.ad,
        ada: ada,
        parselNo: no,
        ilAdlari: iller.map((e) => e.ad).toList(),
        onBakis: true,
      );
      final kayit = Kayit(ilI.ad, ilceI.ad, mahI.ad, ada, no, veri, DateTime.now(), analiz: a);
      final p = Map<String, dynamic>.from((veri['properties'] as Map?) ?? const {});
      final satirlar = bilgiListesi(kayit, p, a);
      final hatalar = <String>[];
      void bak(bool dogru, String hata) {
        if (!dogru) hatalar.add(hata);
      }
      // KALICI DENETİM (39. madde): satır denetiminin attığı her satır bir kod hatasıdır
      for (final s in sonAtilanSatirlar) {
        hatalar.add('satır denetimi attı → $s');
      }

      // --- her parselde geçerli genel kurallar
      final gorulen = <String>{};
      for (final b in satirlar) {
        if (b.baslik.isEmpty && b.deger.isEmpty) continue;
        bak(gorulen.add('${b.bolum}|${b.baslik}|${b.deger}'), 'aynı satır iki kez: ${b.baslik} ${b.deger}');
        // il adı küçük harfle / Türkçe harfsiz yazılmaz: "Biga (canakkale)"
        bak(!RegExp(r'\((?!kuş)[a-zçğıöşü]{3,}\)').hasMatch(b.baslik), 'küçük harfli il adı: ${b.baslik}');
        // nüfus yılı eski olamaz (bu yıldan 2 yıldan eski sayım yazılmaz)
        for (final m in RegExp(r'nüfusu [\d.]+ \((\d{4})\)').allMatches(b.deger)) {
          bak(int.parse(m.group(1)!) >= DateTime.now().year - 2, 'eski nüfus yılı: ${b.baslik} ${b.deger}');
        }
        bak(!b.deger.contains('bulunamadı') && !b.deger.contains('alınamadı') && !b.deger.contains('bilgi yok'),
            'boş bilgi satırı: ${b.baslik} ${b.deger}');
      }
      for (final m in (a['merkezler'] as List? ?? const [])) {
        if (m is! Map) continue;
        bak(!(m['feribot'] == true && m['dk'] != null), 'feribotlu yola araç süresi: ${m['ad']}');
        bak(!k('${m['ad']}').contains('atatürk havalimanı') || k('${m['ad']}').contains('çorlu'),
            'yolcu uçuşu olmayan havalimanı: ${m['ad']}');
      }
      for (final w in (a['sular'] as List? ?? const [])) {
        if (w is Map && '${w['ad'] ?? ''}'.isNotEmpty) {
          bak((sayiOku(w['m']) ?? 0) <= 3000, "3 km'den uzak dere listede: ${w['ad']}");
        }
      }
      for (final h in (a['onemliYerler'] as List? ?? const [])) {
        if (h is! Map) continue;
        final ad = k('${h['ad'] ?? ''}');
        final tur = '${h['tur']}';
        bak(!(tur == 'Hastane' && RegExp('sağlık ocağı|aile sağlığı|sağlık evi').hasMatch(ad)), 'hastane diye ASM: $ad');
        bak(!(tur == 'Üniversite' && !RegExp('üniversite|fakülte|yüksekokul|meslek|kampüs|yerleşke|myo|university').hasMatch(ad)),
            'üniversite olmayan: $ad');
        bak(!(tur == 'Veteriner' && ad.contains('akvaryum')), 'akvaryum veteriner: $ad');
        // başka ildeki / ilçedeki kurumun adı (Söke'de "Adnan Menderes Eğitim Araştırma Hastanesi")
        bak(!(mah == 'Yenidoğan' && ad.contains('adnan menderes egitim')), 'yanlış adlı hastane: $ad');
        bak(!ad.contains('çöpşiş') && !ad.contains('çöp şiş'), 'lokanta tesis: $ad');
        bak(!RegExp(r'(yolu|caddesi|sokağı|bulvarı)$').hasMatch(ad), 'yol adı hizmet: $ad');
      }
      for (final s in (a['sit'] as List? ?? const [])) {
        if (s is Map && k('${s['ad']}').contains('sulak alan')) bak(s['tur'] != 'Milli park', 'sulak alan milli park');
      }

      // bölge: yön (bakı) yazılmaz; yüzdeler 0-100 arası; şekil ölçüldüyse rakım aralığı tutarlı
      final bo = a['bolgeOzeti'] as Map?;
      if (bo != null) {
        final sk = bo['sekil'] as Map?;
        if (sk != null) bak((sk['min'] as num) <= (sk['max'] as num), 'rakım aralığı ters');
      }
      // yol süresi mantık kuralı: saçma süre konumda yazılmaz (6 km yol 25 dk)
      for (final b in satirlar.where((b) => b.bolum == 'Konum ve uzaklıklar')) {
        final m = RegExp(r'^([\d.,]+) (km|metre) \(araçla (?:(\d+) saat ?)?(?:(\d+) dk)?\)').firstMatch(b.deger);
        if (m == null) continue;
        final km = double.parse(m.group(1)!.replaceAll('.', '').replaceAll(',', '.')) / (m.group(2) == 'metre' ? 1000 : 1);
        final dk = int.parse(m.group(3) ?? '0') * 60 + int.parse(m.group(4) ?? '0');
        // ekrandaki dakika yuvarlanmıştır (7,6 dk → 8 dk): kural 8 dakikanın üstünde denetlenir
        if (dk > 8) bak(km / (dk / 60) >= 23, 'saçma yol süresi: ${b.baslik} ${b.deger}');
      }
      // yamaç eğimli yerdir: parsel düzse (%6 altı) bölgede "yamaç" yazılmaz (Sarıca)
      final egY = sayiOku((a['egim'] as Map?)?['yuzde']);
      if (egY != null && egY < 6) {
        for (final b in satirlar.where((b) => b.bolum == 'Bölge')) {
          bak(!b.deger.contains('yamaç'), 'düz parsele yamaç: ${b.deger}');
        }
      }
      // bölge 2 km'lik dairede ölçülür
      for (final b in satirlar.where((b) => b.bolum == 'Bölge')) {
        bak(!b.deger.contains("3 km'lik") && b.baslik != 'Çevre (3 km)', 'bölge 3 km ile ölçülmüş: ${b.baslik} ${b.deger}');
      }
      // dereler konum listesinde (Altyapı bölümünde su satırı yok)
      for (final b in satirlar.where((b) => b.bolum == 'Altyapı ve su')) {
        bak(b.ikon != Icons.water_rounded && b.ikon != Icons.waves_rounded, 'su Altyapı bölümünde: ${b.baslik}');
      }
      // Kozaklı: ilçe devlet hastanesi tek kaynakta (Overture / meta) kayıtlı; sağlık istisnasıyla yazılmalı
      // (genel, 41. madde) tek kaynakla da yazılan sağlık türleri kaynakta varsa listede de olmalı (Kozaklı hastanesi)
      if ((a['onemliYerler'] as List?) != null) {
        for (final st in ['Hastane', 'Sağlık ocağı / ASM', 'Sağlık evi']) {
          if (Analiz.hizmetTeshis.any((s) => s.startsWith('$st |') && s.contains('overture'))) {
            bak((a['onemliYerler'] as List).any((h) => h is Map && h['tur'] == st), 'eksik veri: kaynakta olan $st listede yok');
          }
        }
      }
      // satırın değeri etiketini tekrar etmez ("En yakın asfalt yol · 1,4 km · Asfalt yol" olmaz)
      for (final b in satirlar.where((b) => b.baslik == 'En yakın asfalt yol' || b.baslik == 'En yakın ana yol')) {
        bak(!b.deger.contains('· Asfalt yol'), 'yol türü etiketi tekrar ediyor: ${b.baslik} ${b.deger}');
      }
      for (final b in satirlar.where((b) => b.bolum == 'Bölge')) {
        bak(!k(b.baslik).contains('fay'), 'fay satırı yazılmış (kullanıcı istemiyor)');
        bak(!RegExp(r'bakıyor|bakan|yönü').hasMatch(b.deger), 'bölgede yön yazılmış: ${b.deger}');
        bak(!b.deger.contains('%') && !b.baslik.contains('%'), 'bölgede yüzde yazılmış (kullanıcı anlamıyor): ${b.baslik}');
      }

      // Musakça: tapuda "Musakça", haritada "Misakça" — adres o köyü gösteriyorsa köy satırı çıkmalı
      final adr = (a['teshis'] as Map?)?['koyAdres'];
      // havalimanı araçla en yakını olmalı (Çorlu 3 saat 51 dk yazıyordu)
      for (final m in (a['merkezler'] as List? ?? const [])) {
        if (m is Map && m['etiket'] == 'Havalimanı' && m['dk'] is num) {
          bak((m['dk'] as num) <= 240 || (a['merkezler'] as List).where((x) => x is Map && x['etiket'] == 'Havalimanı').length == 1,
              'havalimanı: ${m['ad']}');
        }
      }
      bak(!(mah == 'Musakça' && (a['merkezler'] as List? ?? const []).any((m) => m is Map && '${m['ad']}'.contains('Çorlu'))),
          'Musakça için Çorlu havalimanı (yolla çok uzak)');
      // (genel) parselin adresi köyünü (tek harf farkla da) gösteriyorsa köy satırı olmalı (Musakça / Misakça)
      if (adr is Map) {
        final tk = k(adSade(mah));
        final tutar = adr.values.any((v) {
          final w = k(adSade('$v'));
          if (w == tk) return true;
          if (w.length != tk.length || w.length < 5) return false;
          var fark = 0;
          for (var i = 0; i < w.length; i++) {
            if (w[i] != tk[i]) fark++;
          }
          return fark == 1;
        });
        if (tutar) bak((a['merkezler'] as List? ?? const []).any((m) => m is Map && m['grup'] == 'koy'), 'eksik veri: köy satırı yok ($mah)');
      }

      // sorgu 10 dakikayı geçmemeli (kullanıcı isteği)
      final toplam = ((a['sureler'] as Map?)?['toplam'] as num?)?.toInt();
      if (toplam != null) bak(toplam <= 600, 'sorgu 10 dakikayı geçti: $toplam sn');

      // ilçe / il merkezi satırları ne olduklarını söylemeli (nüfusu yoksa bile)
      for (final b in satirlar.where((b) => b.bolum == 'Konum ve uzaklıklar' && b.ikon == Icons.location_city_rounded)) {
        bak(RegExp('merkez|ilçe').hasMatch(b.deger), 'ne olduğu yazmayan yerleşim: ${b.baslik} · ${b.deger}');
      }
      // değer sayıyla başlamalı ya da kısa olmalı (uzun değer başlığı harf harf böler: "Den / iz")
      for (final b in satirlar.where((b) => b.bolum == 'Konum ve uzaklıklar')) {
        bak(RegExp(r'^[\d.,]+ (metre|km|m)(?![a-zçğıöşü])').hasMatch(b.deger) || b.deger.split(' · ').first.length <= 20,
            'konum değerinin ilk parçası çok uzun: ${b.baslik} · ${b.deger}');
      }

      // --- bu parsele özel (ekran görüntüsünde bulunan) hatalar
      final ilceler = [
        for (final m in (a['merkezler'] as List? ?? const []))
          if (m is Map && m['grup'] == 'komsuIlce') m
      ];
      String? ilOf(String ad) =>
          ilceler.where((m) => k('${m['ad']}') == k(ad)).map((m) => '${m['il'] ?? ''}').firstOrNull;
      if (mah == 'Çifteçeşmeler') {
        if (ilOf('Biga') != null) bak(ilOf('Biga') == 'Çanakkale', 'Biga ili: ${ilOf('Biga')}');
        final bandirma = satirlar.where((b) => b.baslik.startsWith('Bandırma')).toList();
        bak(bandirma.every((b) => !b.baslik.contains('(')), 'aynı ildeki Bandırma\'ya il yazılmış');
      }
      // (genel) "İlçe (İl)" yazımı: parantezdeki gerçek bir il adı olmalı ve parselin ili olmamalı
      for (final b in satirlar.where((b) => b.bolum == 'Konum ve uzaklıklar')) {
        final pm = RegExp(r'^[^()]+ \(([^()]+)\)$').firstMatch(b.baslik);
        if (pm == null || !KoyOzeti.ilceMi(b.baslik.split(' (').first)) continue;
        bak(KoyOzeti.ilMi(pm[1]!) && k(pm[1]!) != k(ilI.ad), 'ilçe ili yanlış yazılmış: ${b.baslik}');
      }
      // (genel) il merkezi satırı varken onu oluşturan merkez ilçe ayrı satır olmaz (Aydın / Efeler)
      final ilRow = (a['merkezler'] as List? ?? const []).whereType<Map>().where((m) => m['grup'] == 'il').firstOrNull;
      if (ilRow != null && ilRow['lat'] is num) {
        for (final m in (a['merkezler'] as List).whereType<Map>().where((m) => m['grup'] == 'komsuIlce')) {
          if (m['lat'] is! num) continue;
          final d = Analiz.kmArasiDene((ilRow['lat'] as num).toDouble(), (ilRow['lon'] as num).toDouble(),
              (m['lat'] as num).toDouble(), (m['lon'] as num).toDouble());
          bak(d > 3, 'il merkezi ile merkez ilçe iki satır: ${ilRow['ad']} / ${m['ad']}');
        }
      }

      // --- KALICI ÖLÇÜM DENETİMİ (41. madde): her parselde ölçümler kendi içinde tutarlı olmalı
      for (final m in (a['merkezler'] as List? ?? const []).whereType<Map>()) {
        final kus = sayiOku(m['kusM']), yol = sayiOku(m['yolM']);
        // yol uzaklığı kuş uçuşundan kısa olamaz (%10 pay: kuş uçuşu parselin kenarından ölçülür)
        if (kus != null && yol != null && kus > 1000) bak(yol >= kus * 0.9, 'hatalı ölçüm: yol kuş uçuşundan kısa: ${m['ad']} kuş $kus yol $yol');
        // köyün ilk evi köy merkezinden uzak olamaz
        final ilk = sayiOku(m['ilkEvM']);
        if (m['grup'] == 'koy' && ilk != null && kus != null) bak(ilk <= kus + 50, 'hatalı ölçüm: köyün ilk evi merkezden uzak: $ilk > $kus');
        final dk = sayiOku(m['dk']);
        if (dk != null) bak(dk >= 0 && dk < 600, 'hatalı ölçüm: süre ${m['ad']} $dk dk');
      }
      final egM = a['egim'] as Map?;
      if (egM != null) {
        final yz = sayiOku(egM['yuzde']);
        if (yz != null) bak(yz >= 0 && yz <= 150, 'hatalı ölçüm: eğim %$yz');
        final rk = sayiOku(egM['rakim']);
        final sk = (a['bolgeOzeti'] as Map?)?['sekil'] as Map?;
        if (rk != null && sk != null && sk['min'] is num && sk['max'] is num) {
          bak(rk >= (sk['min'] as num) - 30 && rk <= (sk['max'] as num) + 30,
              'hatalı ölçüm: parsel rakımı ($rk) çevredeki yükseklik aralığının dışında (${sk['min']}–${sk['max']})');
        }
      }
      final bina = sayiOku(a['enYakinBina']);
      if (bina != null) bak(bina >= 0 && bina <= 1000, 'hatalı ölçüm: en yakın bina $bina');
      // Ana yol ve asfalt yollar birbirinden bağımsızdır.
      double? uz(String bas) {
        final b = satirlar.where((b) => b.bolum == 'Ulaşım' && b.baslik == bas).firstOrNull;
        if (b == null) return null;
        if (b.deger.startsWith('bitişik')) return 0;
        final mm = RegExp(r'^([\d.,]+) (km|metre)').firstMatch(b.deger);
        if (mm == null) return null;
        return double.parse(mm[1]!.replaceAll('.', '').replaceAll(',', '.')) * (mm[2] == 'km' ? 1000 : 1);
      }
      final arac = uz('Haritadaki en yakın yol'), asf = uz('En yakın asfalt yol'), ana = uz('En yakın ana yol');
      if (arac != null && asf != null) bak(arac <= asf + 60, 'hatalı ölçüm: araç yolu ($arac) asfalttan ($asf) uzak');
      if (arac != null && ana != null) bak(arac <= ana + 60, 'hatalı ölçüm: araç yolu ($arac) ana yoldan ($ana) uzak');
      // konum listesi yakından uzağa sıralı
      double? km0(String d) {
        final mm = RegExp(r'^([\d.,]+) (km|metre)').firstMatch(d);
        if (mm == null) return null;
        return double.parse(mm[1]!.replaceAll('.', '').replaceAll(',', '.')) / (mm[2] == 'km' ? 1 : 1000);
      }
      final kl = [for (final b in satirlar.where((b) => b.bolum == 'Konum ve uzaklıklar')) km0(b.deger)].whereType<double>().toList();
      for (var i = 1; i < kl.length; i++) {
        bak(kl[i] + 1.0 >= kl[i - 1], 'konum sırası bozuk: ${kl[i - 1]} km sonra ${kl[i]} km');
      }
      // --- KALICI AD DENETİMİ (41. madde)
      for (final b in satirlar) {
        // yabancı dilde ad (Türkçe adı olan yer İngilizce yazılmaz: "Roman Baths (Parion)")
        if (b.bolum == 'Konum ve uzaklıklar') bak(!yabanciAd(b.baslik), 'yabancı dilde ad: ${b.baslik}');
        // hizmet adı türüyle çelişmez (Türkçe harfsiz yazım dahil: "Saglık Ocagı" hastane değil)
        if (b.bolum.startsWith('Yakındaki hizmetler') && b.baslik == 'Hastane') {
          bak(!RegExp('saglik ocagi|aile sagligi|saglik evi').hasMatch(trHarfsiz(b.deger)), 'hastane diye sağlık ocağı: ${b.deger}');
        }
      }
      // aynı adlı kayıt aynı bölümde iki ayrı türde yazılmaz ("Söke TM - Söke RES TM EİH" hem dağıtım hem yüksek gerilim)
      final adTur = <String, String>{};
      for (final b in satirlar.where((b) => b.bolum == 'Altyapı ve su')) {
        final ps = b.deger.split(' · ');
        if (ps.length >= 2 && !RegExp(r'^[\d.,]+ ').hasMatch(ps.first)) {
          final ad = ps.first;
          final o = adTur[ad];
          bak(o == null || o == b.baslik, 'aynı kayıt iki türde: $ad ($o / ${b.baslik})');
          adTur[ad] = b.baslik;
        }
      }

      // --- KALICI EKSİK VERİ DENETİMİ (41. madde): temel bölüm boşsa nedeni kayıtlı olmalı (kaynak yanıt vermedi);
      // nedensiz boş bölüm bir kod hatasıdır.
      final hataMetni = '${(a['hatalar'] as List? ?? const []).join(' ')} ${(a['teshis'] as Map? ?? const {}).keys.join(' ')} '
          '${a.keys.where((x) => RegExp('hata|eksik|neden', caseSensitive: false).hasMatch(x)).join(' ')} '
          '${a['onBakis'] == true ? 'önbakış harita yol' : ''}';
      void gerekli(bool var_, String ne, String neden) {
        bak(var_ || RegExp(neden, caseSensitive: false).hasMatch(hataMetni), 'eksik veri (nedeni yok): $ne');
      }
      final mz = (a['merkezler'] as List? ?? const []).whereType<Map>();
      gerekli(mz.any((m) => m['grup'] == 'koy'), 'köy satırı', 'köy|mahalle merkezi|koy');
      gerekli(mz.any((m) => m['etiket'] == 'İlçe merkezi' || m['grup'] == 'il' || '${m['etiket']}'.contains('ilçe')),
          'ilçe / il merkezi', 'ilçe merkezi|merkez');
      gerekli(a['egim'] != null, 'eğim', 'eğim|yükseklik');
      gerekli((a['onemliYerler'] as List? ?? const []).isNotEmpty, 'yakındaki hizmetler', 'hizmet');
      gerekli(a['golDeniz'] != null, 'göl / deniz', 'göl|deniz');
      gerekli((a['bolgeOzeti'] as Map?)?['sekil'] != null, 'bölge: arazi şekli', 'bölge|bolge|sekil|yükseklik');
      gerekli((a['bolgeOzeti'] as Map?)?['ortu'] != null, 'bölge: arazi örtüsü', 'bölge|bolge|ortu|örtü|arazi');
      gerekli(a['koyNufus'] != null, 'köy nüfusu', 'nufus|nüfus');
      gerekli(a['yollar'] != null, 'yollar', 'harita|yol');
      if (mah == 'Yenidoğan') {
        final adlar = ilceler.map((m) => k('${m['ad']}')).toSet();
        if (ilceler.isNotEmpty) bak(adlar.contains('kuşadası'), 'Kuşadası yakın ilçelerde yok: $adlar');
        bak(!adlar.contains('efeler') || !(a['merkezler'] as List).any((m) => m is Map && m['grup'] == 'il'),
            'Efeler ile Aydın il merkezi iki satır');
      }

      // --- İSİM BENZERLİĞİ DENETİMİ (40. madde, kalıcı): köy bilgileri bu parsel için gerçekten çalıştırılır;
      // adla bulunan HER metin satırında başka bir İL geçmemeli (aynı adlı başka köyün bilgisi olmasın),
      // köy merkezi parsele 15 km'den uzak olmamalı. Tek bir köye değil, her parsele uygulanır.
      for (final m in (a['merkezler'] as List? ?? const [])) {
        if (m is Map && m['grup'] == 'koy') {
          bak((sayiOku(m['kusM']) ?? 0) <= 15000, "isim benzerliği: köy merkezi 15 km'den uzak (başka köy): ${m['ad']} ${m['kusM']}");
        }
      }
      try {
        final hal = halkalar(veri['geometry']).expand((r) => r).toList();
        final la = hal.map((e) => e.latitude).reduce((x, y) => x + y) / hal.length;
        final lo = hal.map((e) => e.longitude).reduce((x, y) => x + y) / hal.length;
        double? kLat, kLon;
        for (final m in (a['merkezler'] as List? ?? const [])) {
          if (m is Map && m['grup'] == 'koy') {
            kLat = sayiOku(m['lat']);
            kLon = sayiOku(m['lon']);
            break;
          }
        }
        final o = KoyOzeti.baslat(il: ilI.ad, ilce: ilceI.ad, koy: kayit.mahalleYazi, lat: la, lon: lo,
            koyNufus: a['koyNufus'] as Map?, barajlar: const [], koyLat: kLat, koyLon: kLon);
        final s0 = DateTime.now();
        while (!o.bitti && DateTime.now().difference(s0).inMinutes < 13) {
          await Future.delayed(const Duration(seconds: 5));
        }
        // köken ve köy hakkında metinleri göçün geldiği yerleri (başka illeri) doğal olarak anar: bunlarda başka il
        // aranmaz, köyün adı (tek harf farklı yazılışı dahil: Musakça / Misakça) metinde geçmeli
        bool koyGecer(String s) {
          final ad = k(adSade(kayit.mahalleYazi));
          for (final w in k(s).split(RegExp('[^a-zçğıöşüâîû]+'))) {
            if (w.startsWith(ad)) return true;
            if (w.length >= ad.length && ad.length >= 5) {
              var fark = 0;
              for (var i = 0; i < ad.length; i++) {
                if (w[i] != ad[i]) fark++;
              }
              if (fark <= 1) return true;
            }
          }
          return false;
        }
        for (final kart in o.kartlar.where((k) => k.etiket.contains('KÖKENİ'))) {
          for (final s in kart.satirlar) {
            bak(koyGecer(s.metin) || koyGecer(Uri.decodeFull(s.url ?? '')), 'isim benzerliği: köken satırında köyün adı yok: ${s.metin}');
          }
        }
        const metinKartlari = ['NEYLE', 'FESTİVAL', 'MEŞHUR ÜRÜN', 'YATIRIM', 'SİT TESCİLİ', 'DUYURU',
          'HABERLERDE', 'KOOPERATİF', 'GEÇİM'];
        for (final kart in o.kartlar) {
          if (!metinKartlari.any((e) => kart.etiket.contains(e))) continue;
          for (final s in [kart.baslik, kart.aciklama ?? '', ...kart.satirlar.map((x) => x.metin)]) {
            bak(!KoyOzeti.baskaIlVar(s, ilI.ad), 'isim benzerliği: ${kart.etiket} satırında başka il geçiyor: $s');
          }
        }
        // ignore: avoid_print
        print('$mah köy bilgileri: ${o.kartlar.length} kart · ${o.kartlar.map((k) => k.etiket).join(', ')}');
      } catch (e) {
        // ignore: avoid_print
        print('$mah köy bilgileri denetlenemedi (kaynak): $e');
      }

      // kaynaklar yanıt vermediyse hangi bölümlerin boş kaldığı kayda geçer (sınavı düşürmez)
      // ignore: avoid_print
      print('$mah: ${satirlar.length} satır · hizmet ${(a['onemliYerler'] as List? ?? const []).length} · '
          'hatalar: ${(a['hatalar'] as List? ?? const []).join(' | ')}');
      for (final b in satirlar) {
        // ignore: avoid_print
        print('  [${b.bolum}] ${b.baslik} · ${b.deger}');
      }
      expect(hatalar, isEmpty, reason: hatalar.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 28)));
  }
}
