// e-Plan imar durumu ve Tarım Bakanlığı arazi haritaları teşhisi
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('kaynaklar', () async {
    Future<String?> al(String u) async {
      try {
        final r = await http.get(Uri.parse(u), headers: {'User-Agent': 'Mozilla/5.0'}).timeout(const Duration(seconds: 40));
        print('== $u ${r.statusCode} ${r.body.length}');
        return r.body;
      } catch (e) {
        print('== $u HATA $e');
        return null;
      }
    }

    void baglantilar(String? b, {RegExp? suz}) {
      if (b == null) return;
      final s = <String>{};
      for (final m in RegExp(r'''(?:src|href|url)\s*[=:]\s*["']([^"']+)["']''').allMatches(b)) {
        final u = m.group(1)!;
        if (suz == null || suz.hasMatch(u)) s.add(u);
      }
      for (final u in s.take(80)) {
        print('  > $u');
      }
    }

    final ep = await al('https://e-plan.gov.tr/e-plan/html/imarDurumu.html');
    baglantilar(ep);
    if (ep != null) print(ep.substring(0, ep.length < 3000 ? ep.length : 3000));
    // sayfanın kullandığı js dosyalarındaki servis adresleri
    for (final m in RegExp(r'''src=["']([^"']+\.js[^"']*)["']''').allMatches(ep ?? '')) {
      var u = m.group(1)!;
      if (!u.startsWith('http')) u = Uri.parse('https://e-plan.gov.tr/e-plan/html/').resolve(u).toString();
      final js = await al(u);
      if (js == null) continue;
      for (final a in RegExp(r'''["'](/[A-Za-z0-9_\-/]*(?:api|servis|service|rest|geoserver|wms|wfs|imar|plan)[A-Za-z0-9_\-/.?=&]*)["']''', caseSensitive: false)
          .allMatches(js)
          .map((e) => e.group(1)!)
          .toSet()
          .take(60)) {
        print('  js> $a');
      }
      for (final a in RegExp(r'''https?://[A-Za-z0-9_\-./:]+''').allMatches(js).map((e) => e.group(0)!).toSet().take(40)) {
        print('  js-url> $a');
      }
    }
    for (final u in [
      'https://arastirma.tarimorman.gov.tr/toprakgubre/Menu/116/Cografi-Bilgi-Sistemleri-Ve-Uzaktan-Algilama-Arastirma-Merkezi',
      'https://arastirma.tarimorman.gov.tr/toprakgubre/Menu/116/Cografi-Bilgi-Sistemleri-Ve-Uzaktan-Algilama-Merkezi',
    ]) {
      final b = await al(u);
      baglantilar(b, suz: RegExp(r'harita|map|gis|cbs|server|wms|portal', caseSensitive: false));
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
