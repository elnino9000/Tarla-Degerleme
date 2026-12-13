import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('vikipedi', () async {
    for (final t in ['Sarıca, Biga', 'Dörtyol, Kozaklı', 'Çifteçeşmeler, Gönen', 'Musakça, Bandırma', 'Gündoğdu, Babadağ']) {
      final r = await http.get(
          Uri.parse('https://tr.wikipedia.org/w/api.php?action=query&prop=extracts|pageprops&explaintext=1&format=json&redirects=1&titles=${Uri.encodeQueryComponent(t)}'),
          headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel uygulama)'});
      print('==== $t ${r.statusCode}');
      print(r.body.length > 6000 ? r.body.substring(0, 6000) : r.body);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
