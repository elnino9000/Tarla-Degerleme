import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('Örtülüce çevre kayıtları', () async {
    const q = '[out:json][timeout:60];nwr(around:5000,40.3817,27.2056)[~"^(landuse|natural|amenity|water|industrial|man_made)\$"~"^(quarry|landfill|water|reservoir|waste_disposal|basin|mine|pond)\$"];out tags center bb qt;';
    for (final s in ['https://overpass-api.de/api/interpreter', 'https://maps.mail.ru/osm/tools/overpass/api/interpreter']) {
      try {
        final r = await http.post(Uri.parse(s), body: {'data': q},
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (github.com/elnino9000/Tarla-Degerleme)'}).timeout(const Duration(seconds: 90));
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        for (final e in j['elements']) {
          print('CVR ${e['type']}/${e['id']} ${e['center'] ?? '${e['lat']},${e['lon']}'} ${e['bounds'] ?? ''} ${e['tags']}');
        }
        break;
      } catch (e) {
        print('CVR HATA $s $e');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
