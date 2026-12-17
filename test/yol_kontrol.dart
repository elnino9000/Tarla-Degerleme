import 'package:tarla_degerleme/yol.dart';

void yolKontrol() {
  void kontrol(bool sonuc, String ad) {
    if (!sonuc) throw StateError(ad);
  }

  const bos = {'durum': 'bos', 'yolVar': true};
  const yol = {...bos, 'yolParsel': true};
  kontrol(!yolKenari(bos), 'Harita yakınlığı cephe değildir');
  kontrol(yolKenari(yol), 'Yol parseli');
  kontrol(!yolKenari({...yol, 'dere': true}), 'Dere');
  kontrol(!yolKenari({...yol, 'durum': 'bilinmiyor'}), 'Yanıtsız kenar');
  kontrol(yolNoktasi(baskaParsel: false, yol: false) == null, 'Boş sorgu');
  kontrol(yolNoktasi(baskaParsel: true, yol: false) == false, 'Diğer parsel');
  kontrol(yolNoktasi(baskaParsel: true, yol: true) == true, 'Yol noktası');
  const ornek = {'durum': 'bos', 'dere': false, 'yolVar': false};
  const yerlesim = {'m': 100.8, 'kadastro': null};
  kontrol(
    yolDurumu([ornek], [yerlesim]) == 'belirsizAlan',
    '172/47 · 101 m harita yoludur',
  );
  kontrol(
    yolDurumu([
          {'durum': 'bilinmiyor'},
        ], []) ==
        'bilinmiyor',
    'Eksik tarama',
  );
  kontrol(
    yolDurumu([yol], []) == 'yolParseli',
    'Yol parseli tek başına cephe değildir',
  );
  kontrol(
    yolDurumu([
          {...yol, 'ortakSinir': true},
        ], []) ==
        'kadastro',
    'Ortak sınır',
  );
  kontrol(!ortakYolSiniri(10, 0, 2) && ortakYolSiniri(10, 0, 0), 'Köşe teması');
  kontrol(
    yolDurumu([
          {...bos, 'yolM': 3.0},
        ], []) ==
        'olasi',
    'Harita ipucu',
  );
  kontrol(
    yolDurumu([
          {...bos, 'yolM': 3.0, 'dere': true},
        ], []) ==
        'bilinmiyor',
    'Dere ile yol karışmamalı',
  );
  kontrol(
    yolDurumu([], [
          {'kadastro': false, 'm': 6},
        ]) ==
        'fiili',
    'Örtüşme',
  );
  kontrol(
    !asfaltKaydi({'highway': 'tertiary'}),
    '172/47 · 193 m asfalt kanıtı değil',
  );
  for (final tur in ['concrete', 'paved', 'gravel', 'dirt', 'paving_stones']) {
    final t = {'highway': 'primary', 'surface': tur};
    kontrol(!asfaltKaydi(t) && !haritaYolu(t).contains('asfalt'), tur);
  }
  kontrol(asfaltKaydi({'surface': 'asphalt'}), 'Asfalt etiketi');
  final eski = yolKaydiniOku({
    'erisim': {
      'durum': 'kadastro',
      'cepheM': 50,
      'asfalt': {'m': 193},
    },
    'yollar': [
      {'kadastro': true, 'm': 10},
    ],
  })!;
  kontrol(
    eski['erisim']['cepheM'] == null &&
        eski['erisim']['asfalt'] == null &&
        eski['yollar'][0]['kadastro'] == null &&
        eski['yollar'][0]['m'] == 10,
    'Eski kayıt',
  );
  final yeni = yolKaydiniOku({
    'erisim': {'yolSurumu': 3, 'cepheM': 50},
  })!;
  kontrol(yeni['erisim']['cepheM'] == 50, 'Yeni kayıt');
}

void main() => yolKontrol();
