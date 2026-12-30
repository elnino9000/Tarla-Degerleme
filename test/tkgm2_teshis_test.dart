import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('parselsorgu js', () async {
    const kok = 'https://parselsorgu.tkgm.gov.tr/';
    final h = await http.get(Uri.parse(kok), headers: {'User-Agent': 'Mozilla/5.0'});
    final srcs = RegExp(r'(?:src|href)="([^"]+\.js)"').allMatches(h.body).map((m) => m[1]!).toList();
    print('JS $srcs');
    final dir = Directory('teshis_cikti')..createSync();
    for (final s in srcs) {
      final u = s.startsWith('http') ? s : '$kok$s';
      final r = await http.get(Uri.parse(u), headers: {'User-Agent': 'Mozilla/5.0'});
      File('${dir.path}/${s.split('/').last}').writeAsStringSync(r.body);
      final b = r.body;
      final urls = RegExp(r'''https?://[a-zA-Z0-9.\-]+(?:/[a-zA-Z0-9._\-/{}$]*)?''').allMatches(b).map((m) => m[0]).toSet();
      print('URL ${s}: ${urls.where((x) => x!.contains('tkgm') || x.contains('turkiye') || x.contains('api')).join(' | ')}');
      if (s.startsWith('main')) {
        for (final m in RegExp(r'.{0,90}(?:this\.apiUrl|apiUrl|this\.\w+Url)\s*\+\s*["`][^"`]{0,80}["`].{0,90}').allMatches(b)) {
          print('API ${m[0]!.replaceAll(RegExp(r'\s+'), ' ')}');
        }
        for (final k in ['getParcelWithMahalleAdaParsel(', 'getParcelByZeminId(', 'getIlListe', 'getIlceListe', 'getMahalleListe', 'Liste"', 'Liste/', 'ilListe', 'getParcelByCoordinate', 'parselByCoordinate', 'cografi', 'withCredentials:!0']) {
          var i = 0, n = 0;
          while ((i = b.indexOf(k, i)) >= 0 && n < 4) {
            final a = (i - 200).clamp(0, b.length), e = (i + 260).clamp(0, b.length);
            print('K2 $k: ${b.substring(a, e).replaceAll(RegExp(r'\s+'), ' ')}');
            i += k.length;
            n++;
          }
        }
      }
      for (final k in ['Authorization', 'Bearer', 'withCredentials', 'accessToken', 'access_token', 'idariYapi', 'parsel/', 'megsis', 'localStorage', 'sessionStorage', 'X-', 'edevlet', 'giris.turkiye']) {
        final i = b.indexOf(k);
        if (i >= 0) {
          final a = (i - 160).clamp(0, b.length), e = (i + 220).clamp(0, b.length);
          print('KEY $k @${s.split('/').last}: ${b.substring(a, e).replaceAll(RegExp(r'\s+'), ' ')}');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
