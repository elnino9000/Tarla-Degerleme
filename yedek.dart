// YEDEK KAYNAK DÜZENİ (kullanıcı kuralı, Aralık 2026 — CLAUDE.md 29. madde)
// Her bilgi en az iki bağımsız, çalıştığı denenmiş kaynaktan sorulabilir. Bir kaynak süresi içinde cevap vermezse,
// hata ya da boş / bozuk cevap verirse sıradaki kaynağa KENDİLİĞİNDEN geçilir. Düşen kaynak bir süre (5 dk) sıranın
// sonuna alınır: sonraki sorular önce çalışan kaynağa gider, bozuk kaynak her seferinde yeniden beklenmez.
// Kaynakların çalıştığı her sürümde `test/kontrol_test.dart` "Kaynak yedekleri" sınavında ve her gün GitHub'daki
// "kaynak denetimi" çalışmasında gerçek istekle denetlenir.

import 'dart:async';

class Yedek {
  static final _hata = <String, DateTime>{};
  static final _basari = <String, DateTime>{};
  static const ceza = Duration(minutes: 5);

  /// Son durum (analiz süresi kartı / teşhis için): kaynak adı → "çalışıyor" / "düştü hh:mm".
  static Map<String, String> durum() => {
        for (final e in _basari.entries) e.key: 'çalışıyor',
        for (final e in _hata.entries)
          e.key: 'düştü ${e.value.hour.toString().padLeft(2, '0')}:${e.value.minute.toString().padLeft(2, '0')}',
      };

  static bool _saglam(String ad) {
    final h = _hata[ad];
    return h == null || DateTime.now().difference(h) > ceza;
  }

  /// [adaylar] sırayla denenir (son 5 dk'da düşenler sona). Her deneme en çok [sure] beklenir. [gecerli] verilirse
  /// cevabın işe yarar olduğu da denetlenir (boş liste / boş adres → sıradaki kaynak). Hepsi düşerse hata fırlatır.
  static Future<T> sirayla<T>(
    List<(String, Future<T> Function())> adaylar, {
    Duration sure = const Duration(seconds: 25),
    bool Function(T)? gecerli,
  }) async {
    final sira = [...adaylar.where((a) => _saglam(a.$1)), ...adaylar.where((a) => !_saglam(a.$1))];
    Object? son;
    for (final a in sira) {
      try {
        final v = await a.$2().timeout(sure);
        if (gecerli != null && !gecerli(v)) throw Exception('${a.$1}: boş ya da geçersiz cevap');
        _hata.remove(a.$1);
        _basari[a.$1] = DateTime.now();
        return v;
      } catch (e) {
        _hata[a.$1] = DateTime.now();
        _basari.remove(a.$1);
        son = e;
      }
    }
    throw Exception('kaynakların hiçbiri yanıt vermedi (${adaylar.map((a) => a.$1).join(', ')}): $son');
  }
}
