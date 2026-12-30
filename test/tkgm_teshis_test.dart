import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('tkgm', () async {
    for (final u in [
      'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/idariYapi/ilListe',
      'https://cbsservis.tkgm.gov.tr/megsiswebapi.v3/api/idariYapi/ilListe',
      'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/parsel/40.37055/27.2356/',
      'https://parselsorgu.tkgm.gov.tr/',
    ]) {
      try {
        final r = await http.get(Uri.parse(u), headers: {
          'Origin': 'https://parselsorgu.tkgm.gov.tr',
          'Referer': 'https://parselsorgu.tkgm.gov.tr/',
          'User-Agent': 'Mozilla/5.0',
        }).timeout(const Duration(seconds: 40));
        final b = r.body.replaceAll(RegExp(r'\s+'), ' ');
        print('TK $u ${r.statusCode} ${r.headers['location'] ?? ''} ${b.substring(0, b.length.clamp(0, 300))}');
      } catch (e) {
        print('TK $u HATA $e');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
