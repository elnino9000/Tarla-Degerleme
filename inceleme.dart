part of 'main.dart';

String _gun(dynamic s) {
  final d = DateTime.tryParse('$s');
  return d == null ? '—' : '${d.day}.${d.month}.${d.year}';
}

Map<String, String> karsilastir(Map a) {
  final eg = a['egim'] as Map?, e = a['erisim'] as Map?;
  final im = a['imarRapor']?['veri'];
  final liste = <String, String>{
    if (eg?['yuzde'] is num)
      'Eğim':
          '%${sayi(eg!['yuzde'])}${eg['tahmini'] == true ? ' (tahmini)' : ''}',
    if (eg?['rakim'] is num) 'Rakım': '${sayi(eg!['rakim'])} m',
    if (e != null) 'Kadastro yolu': yolOzeti(e),
    if (e?['asfalt']?['m'] is num) 'Asfalt': mesafe(e!['asfalt']['m']),
    if (a['rotaSapma'] is num) 'Rota başlangıcı': mesafe(a['rotaSapma']),
    if (a['konut'] is num) 'Konut': mesafe(a['konut']),
    if (a['dere']?['m'] is num) 'Su yolu': mesafe(a['dere']['m']),
    if (a['hat'] is num) 'Elektrik hattı': mesafe(a['hat']),
    if (a['orman'] is num) 'Ağaçlık alan': mesafe(a['orman']),
    if (im is Map)
      for (final x in im.entries) 'Belediye · ${x.key}': '${x.value}',
    if (a['projeler'] is List && (a['projeler'] as List).isNotEmpty)
      'Proje kayıtları': (a['projeler'] as List)
          .whereType<Map>()
          .map(
            (x) => [
              x['tur'],
              x['ad'],
              x['durum'],
            ].where((s) => s != null && s != '').join(' '),
          )
          .take(4)
          .join(' • '),
    if (a['resmiDuyuru'] is Map) 'Duyuru': a['resmiDuyuru']['baslik'],
    for (final x in (a['altyapi'] as List? ?? []).whereType<Map>())
      if (x['m'] is num) '${x['tur']}': mesafe(x['m']),
  };
  return liste;
}

List<Bilgi> incelemeSatirlari(Map a, double? alan) {
  final l = <Bilgi>[];
  void sat(
    String grup,
    String bas,
    String metin, {
    IconData ikon = Icons.info_outline,
    Color renk = kMavi,
  }) {
    l.add(Bilgi(grup, ikon, renk, bas, metin));
  }

  final im = a['imarRapor'];
  if (im is Map && im['veri'] is Map) {
    final ad = 'Belediye imar bilgisi · ${im['host']} · ${_gun(im['tarih'])}';
    for (final x in (im['veri'] as Map).entries)
      sat(ad, '${x.key}', '${x.value}', ikon: Icons.account_balance);
  }
  final ilan = a['resmiDuyuru'];
  if (ilan is Map)
    sat(
      'Belediye duyurusu · karar niteliği doğrulanmadı',
      Uri.parse(ilan['adres']).host,
      ilan['baslik'],
    );
  const grup = 'Parsel kontrolü';
  final d = sayiOku(a['rotaSapma']);
  if (d != null)
    sat(
      grup,
      'Araç rotası',
      d > 50
          ? 'Rota parselden ${mesafe(d)} uzakta başlıyor. Sürüş süresi gizlendi.'
          : 'Rota başlangıcı ${mesafe(d)} · geçiş hakkı ve yol açıklığı ayrıca kontrol edilmeli.',
      ikon: Icons.directions_car,
      renk: kKehribar,
    );
  if (a['binaSinir'] != null)
    sat(
      grup,
      'Bina sınırı',
      '${mesafe(a['binaSinir'])} · haritadaki bina dış çizgisine',
    );
  if (a['konut'] != null)
    sat(
      grup,
      'Konut olarak kayıtlı yapı',
      '${mesafe(a['konut'])} · OpenStreetMap',
    );
  if (a['suKot'] is num && (a['sular'] as List).isNotEmpty) {
    final w = a['sular'].first;
    sat(
      grup,
      'Su yolu ve arazi',
      '${w['tur']} · ${mesafe(w['m'])}. Parsel merkezi eksi su yolu zemini ≈ ${sayi(a['suKot'])} m (SRTM 30 m). Su seviyesi veya taşkın sınırı göstermez.',
      ikon: Icons.water,
      renk: kKehribar,
    );
  }
  for (final x in (a['izler'] as Map? ?? {}).entries) {
    sat(
      'Harita kayıtları · resmî sınır değildir',
      '${x.key}',
      x.value == 0
          ? 'Parsel ile kesişme veya temas · OpenStreetMap'
          : '${mesafe(x.value)} · OpenStreetMap',
      renk: kKehribar,
    );
  }
  final ortu = a['bolgeOzeti']?['ortu'];
  if (ortu is Map &&
      ortu['yil'] is int &&
      ortu['ilkYil'] is int &&
      ortu['yil'] > ortu['ilkYil']) {
    final yillar = ortu['yil'] - ortu['ilkYil'];
    for (final pay in Bolge.degisim(ortu).where((x) => x.$1 == 7)) {
      final alan = sayiOku(ortu['karaDonum']);
      if (alan != null) {
        final fark = (pay.$3 - pay.$2) * alan;
        sat(
          'Uydu arazi örtüsü',
          'Yerleşim değişimi',
          '${ortu['ilkYil']}–${ortu['yil']} · yılda ortalama ${sayi((fark / yillar).abs(), ondalik: 1)} dönüm ${fark > 0 ? "artış" : "azalış"} · bina sayısı değildir',
        );
      }
    }
  }
  final g = a['egim'];
  if (g is Map && g['kaynak'] != null) {
    sat(
      'Arazi ölçümü',
      'Yükseklik kaynağı',
      '${g['kaynak']} · ${g['guven'] ?? "Bölgesel veri"}',
    );
    if (g['aster'] is Map)
      sat(
        'Arazi ölçümü',
        'ASTER 30 m',
        'İki uç noktada kaynaklar arası en büyük kot farkı ≈ ${sayi(g['aster']['sapma'])} m',
      );
    final pay = g['dagilim'];
    if (alan != null &&
        alan > 0 &&
        pay is Map &&
        a['analizTarih'] != null &&
        g['tahmini'] == false) {
      for (final e in const {
        'duz': '%6 altı',
        'orta': '%6–12',
        'dik': '%12–20',
        'cokDik': '%20 ve üstü',
      }.entries) {
        final oran = sayiOku(pay[e.key]);
        if (oran != null && oran > 0)
          sat(
            'Eğime göre yaklaşık alan',
            e.value,
            '${sayi(alan * oran / 100)} m²',
          );
      }
    }
  }
  return l;
}

class ParselInceleme extends StatelessWidget {
  final Kayit k;
  final Widget Function() fiyat;
  const ParselInceleme(this.k, this.fiyat);
  @override
  Widget build(BuildContext context) {
    final a = k.analiz!;
    final eski = a['oncekiOzet'] as Map? ?? {};
    final yeni = karsilastir(a);
    final fark = [
      for (final e in yeni.entries)
        if (eski.containsKey(e.key) && eski[e.key] != e.value)
          '${e.key} · ${eski[e.key]} → ${e.value}',
    ];
    final duyuru = a['resmiDuyuru'];
    final satirlar = [
      if (a['erisim'] is Map) 'Kadastro · ${yolOzeti(a['erisim'])}',
      if (a['konut'] != null) 'Konut kaydı · ${mesafe(a['konut'])}',
      if (a['izler']?['Taşkın işareti'] != null)
        'Taşkın işareti · ${mesafe(a['izler']['Taşkın işareti'])}',
      if (a['tkgmEksik'] == true) 'Tapu sorgusu eksik',
      if ((sayiOku(a['rotaSapma']) ?? 0) > 50)
        'Araç rotası parselden uzakta başlıyor',
      if (a['hat'] == 0) 'Elektrik hattı sınırla temas ediyor',
      if ((sayiOku(a['dere']?['m']) ?? 9999) <= 50) '50 m içinde su yolu kaydı',
      if (a['egim']?['tahmini'] == true) 'Eğim yaklaşık',
    ];
    return _Kart(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${a['onBakis'] == true ? "Ön bakış" : "Analiz"} · ${_gun(a['analizTarih'] ?? k.tarih)}',
            style: const TextStyle(color: kYesil, fontWeight: FontWeight.bold),
          ),
          if (a['tamamlamaTarih'] != null)
            Text(
              'Eksikler tamamlandı · ${_gun(a['tamamlamaTarih'])}',
              style: const TextStyle(color: kSoluk),
            ),
          for (final s in satirlar)
            Text(s, style: const TextStyle(color: kKehribar)),
          if (fark.isNotEmpty)
            ExpansionTile(
              title: Text(
                'Önceki sorgudan farklar · ${_gun(a['oncekiTarih'])}',
              ),
              children: [
                for (final f in fark) ListTile(title: Text(f)),
                const Text('Kaynak veya ölçüm farkı da olabilir.'),
              ],
            ),
          if (duyuru is Map)
            TextButton(
              onPressed: () => launchUrl(
                Uri.parse(duyuru['adres']),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Belediye duyurusunu aç'),
            ),
          TextButton.icon(
            icon: const Icon(Icons.compare_arrows),
            label: const Text('Kayıtlı parsellerle karşılaştır'),
            onPressed: () async {
              final liste = await Gecmis.oku();
              if (!context.mounted) return;
              final kayitlar = [k, ...liste.where((x) => !x.ayni(k))];
              final veriler = [
                for (final x in kayitlar)
                  <String, String>{
                    'İl / ilçe': '${x.il} · ${x.ilce}',
                    'Mahalle': x.mahalle,
                    'Sorgu': _gun(x.analiz?['analizTarih'] ?? x.tarih),
                    'Nitelik': _nitelik(x) ?? '—',
                    if (x.alan != null) 'Alan': '${sayi(x.alan!)} m²',
                    if (x.fiyat != null) 'İlan': '${sayi(x.fiyat!)} TL',
                    'Birim': _m2Fiyat(x) ?? '—',
                    ...karsilastir(x.analiz ?? {}),
                  },
              ];
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Parsel karşılaştırma')),
                    body: kayitlar.length == 1
                        ? const Center(
                            child: Text(
                              'Karşılaştırma için ikinci parsel gerekir.',
                            ),
                          )
                        : SingleChildScrollView(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                columnSpacing: 14,
                                dataRowMaxHeight: double.infinity,
                                columns: [
                                  const DataColumn(label: Text('Kayıt')),
                                  for (final x in kayitlar)
                                    DataColumn(
                                      label: Text('${x.ada}/${x.parsel}'),
                                    ),
                                ],
                                rows: [
                                  for (final key
                                      in veriler.expand((v) => v.keys).toSet())
                                    DataRow(
                                      cells: [
                                        for (final deger in [
                                          key,
                                          for (final v in veriler)
                                            v[key] ?? '—',
                                        ])
                                          DataCell(
                                            SizedBox(
                                              width: 124,
                                              child: Text(deger),
                                            ),
                                          ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              );
            },
          ),
          ExpansionTile(
            title: const Text('İlan fiyatı ve emsaller'),
            children: [fiyat()],
          ),
          ExpansionTile(
            title: const Text('Veri ve erişim kontrolleri'),
            children: [
              const Text(
                'Haritadaki hatlar bağlantı hakkını, kuleler çekim seviyesini, kanallar sulama hakkını göstermez. Eksik kayıt, sahada bulunmadığı anlamına gelmez.',
              ),
              Text(
                a['teshis']?['haritaYedek'] != null
                    ? 'Yedek harita · OpenFreeMap / Overture'
                    : 'Harita · OpenStreetMap${a['ekAltyapi'] != null ? " ve Overture" : ""}',
              ),
              if (a['teshis']?['sureDoldu'] is List)
                Text('Zaman aşımı · ${a['teshis']['sureDoldu'].join(", ")}'),
              if (a['hatalar'] is List)
                Text('Kayıtlı analiz hatası · ${a['hatalar'].length}'),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(
                    'https://www.turkiye.gov.tr/mobil-kapsama-sorgu-7289',
                  ),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('BTK mobil kapsama · e-Devlet girişi'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
