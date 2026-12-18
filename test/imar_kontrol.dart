import 'package:flutter_test/flutter_test.dart';
import 'package:tarla_degerleme/imar.dart';

void imarKontrolleri() {
  const p = ImarParsel(
    'Balıkesir',
    'Bandırma',
    'Musakça Mahallesi',
    '0',
    '839',
  );
  final kimlik = [
    ['İl', 'BALIKESİR'],
    ['İlçe', 'BANDIRMA'],
    ['Tapu Kütüğü', 'MUSAKÇA'],
    ['Ada/Parsel', '0 / 839'],
  ];
  test('İmar için tek tapu eşleşmesi gerekir', () {
    expect(p.sec(['0/839 Başka', '0/839\nMUSAKÇA']), 1);
    expect(p.sec(['0/839 Musakça', '0/839 MUSAKÇA']), isNull);
    expect(p.sec(['0/83 Musakça']), isNull);
  });
  test('İmar raporunda eksik veya çelişkili kimlik ve boş plan gizlenir', () {
    final veri = [
      ...kimlik,
      ['Plan Fonksiyonu', 'Konut'],
      ['TAKS', '0.3'],
    ];
    expect(p.rapor(veri)?['TAKS'], '0.3');
    for (final satir in kimlik) {
      expect(p.rapor([...veri]..remove(satir)), isNull);
      expect(
        p.rapor([
          ...veri,
          [satir.first, 'X'],
        ]),
        isNull,
      );
    }
    expect(
      p.rapor([
        ...kimlik,
        ['Plan Fonksiyonu', '-'],
        ['Kat Adedi', '2'],
      ]),
      isNull,
    );
    expect(
      p.rapor([
        ...kimlik,
        ['Plan Fonksiyonu', '1/1000 plan mevcut değildir'],
        ['Kat Adedi', '2'],
      ])?.keys,
      ['Plan kararı'],
    );
  });
  test('İmar formu başka siteye veya HTTP adresine yönlenmez', () {
    final ana = Uri.parse('https://www.bandirma.bel.tr');
    for (final link in [
      'https://baska.bel.tr/imar',
      'http://bandirma.bel.tr/imar',
      'https://bandirma.bel.tr.example.org/imar',
    ]) {
      expect(ImarDizini.form('<a href="$link">İmar</a>', ana), isNull);
    }
    expect(ImarDizini.form('<a href="/eimar/">İmar</a>', ana)?.path, '/eimar/');
  });
}
