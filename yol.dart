// TKGM nokta sorgusunun boş dönmesi kamu yolu kanıtı değildir.
bool yolKenari(Map k) =>
    k['durum'] == 'bos' && k['dere'] != true && k['yolParsel'] == true;

bool? yolNoktasi({required bool baskaParsel, required bool yol}) =>
    baskaParsel ? yol : null;

Map<String, dynamic>? yolKaydiniOku(dynamic veri) {
  if (veri is! Map) return null;
  final a = Map<String, dynamic>.from(veri);
  final e = a['erisim'];
  if (e is! Map) return a;
  if (e['yolSurumu'] == 3) {
    for (final y in [a['anaYol'], e['asfalt'], ...?a['yollar'] as List?]) {
      if (y is Map && y['tur'] is String) {
        y['tur'] = (y['tur'] as String).replaceAll(
          RegExp(r' \(kaplama[^)]*\)'),
          '',
        );
      }
    }
    return a;
  }
  // Eski sürümde boş TKGM yanıtı "kadastro" olarak saklanabiliyordu.
  a['erisim'] = <String, dynamic>{'durum': 'bilinmiyor', 'eski': true};
  if (a['anaYol'] is Map) {
    a['anaYol'] = {...a['anaYol'] as Map, 'tur': 'Ana yol'};
  }
  if (a['uyarilar'] is List) {
    a['uyarilar'] = (a['uyarilar'] as List)
        .where(
          (u) =>
              !u.toString().startsWith('Parselin yanındaki yol') &&
              !u.toString().startsWith(
                "Tapu Kadastro'ya göre parselin kenarlarının",
              ),
        )
        .toList();
  }
  if (a['yollar'] is List) {
    a['yollar'] = [
      for (final y in (a['yollar'] as List).whereType<Map>())
        <String, dynamic>{
          ...Map<String, dynamic>.from(y),
          'kadastro': null,
          'asfalt': false,
          'tur': 'Yol',
        },
    ];
  }
  return a;
}

bool asfaltKaydi(Map t) => t['surface'] == 'asphalt';

String haritaYolu(Map t) {
  final sinif = (t['highway'] ?? '').toString().replaceFirst(
    RegExp(r'_link$'),
    '',
  );
  final ad =
      const {
        'motorway': 'Otoyol',
        'trunk': 'Ana yol',
        'primary': 'Ana yol',
        'secondary': 'İkincil yol',
        'tertiary': 'Yerel yol',
        'track': 'Tarla yolu',
        'residential': 'Yerleşim yolu',
        'living_street': 'Yerleşim yolu',
      }[sinif] ??
      'Yol';
  if (asfaltKaydi(t)) return '$ad (asfalt)';
  if (t['surface'] == 'concrete') return '$ad (beton)';
  if (t['surface'] == 'gravel') return '$ad (çakıl)';

  if (t['surface'] == 'paving_stones') return '$ad (parke)';
  if (const {'earth', 'ground', 'dirt'}.contains(t['surface']))
    return '$ad (toprak)';
  return ad;
}

// Tek başına tescilsiz alan, geçiş hakkını veya yol varlığını göstermez.
String yolDurumu(Iterable<Map> kenarlar, Iterable<Map> yollar) {
  if (kenarlar.any((k) => yolKenari(k) && k['ortakSinir'] == true))
    return 'kadastro';
  if (kenarlar.any(yolKenari)) return 'yolParseli';
  if (yollar.any(
    (y) => y['kadastro'] == false && y['m'] is num && (y['m'] as num) <= 15,
  ))
    return 'fiili';
  final bos = kenarlar.where((k) => k['durum'] == 'bos' && k['dere'] != true);
  if (bos.any(
    (k) => k['yolVar'] == true && (k['yolM'] as num? ?? double.infinity) <= 5,
  ))
    return 'olasi';
  if (bos.isNotEmpty) return 'belirsizAlan';
  return 'bilinmiyor';
}

String yolOzeti(Map? e) {
  if (e?['eski'] == true) return 'Yenile · Eski yol verisi';
  switch (e?['durum']) {
    case 'bekliyor':
      return 'Sorgulanıyor';
    case 'kadastro':
      return 'Cephesi var';
    case 'yolParseli':
      return 'Yakında yol var · Cephe doğrulanamadı';
    case 'fiili':
      return 'Başka parselde · Geçiş hakkı belirsiz';
    case 'olasi':
      return 'Olası yol · Kadastro doğrulanamadı';
    case 'belirsizAlan':
      return 'Doğrulanamadı';
    default:
      return 'Doğrulanamadı';
  }
}

// Bir köşenin değmesi yeterli değildir. İki ayrı uç, aynı sınır parçasında olmalı.
bool ortakYolSiniri(double uzunluk, double uzaklikA, double uzaklikB) =>
    uzunluk >= 3 && uzaklikA < 0.01 && uzaklikB < 0.01;

String? yolKisiti(Map t) {
  final izin =
      t['motorcar'] ?? t['motor_vehicle'] ?? t['vehicle'] ?? t['access'];
  return const {
    'no': 'Araç geçişi yasak',
    'private': 'Özel erişim',
    'agricultural': 'Tarımsal araçlarla sınırlı',
    'destination': 'Yalnız hedefe erişim',
    'permit': 'İzin gerekli',
    'forestry': 'Ormancılık araçlarıyla sınırlı',
  }[izin];
}
