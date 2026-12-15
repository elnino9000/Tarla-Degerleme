import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tarla_degerleme/analiz.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('iklim değerleri', () async {
    for (final (ad, la, lo) in [('Denizli', 37.79, 29.07), ('Örtülüce', 40.37, 27.24), ('Erzurum', 39.90, 41.27)]) {
      final ik = await Analiz.iklim(la, lo);
      print('IKLIM $ad ${ik?.map((k, v) => MapEntry(k, v is double ? v.toStringAsFixed(1) : v is List ? v.map((x) => (x as num).toStringAsFixed(0)).join('/') : v))}');
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
