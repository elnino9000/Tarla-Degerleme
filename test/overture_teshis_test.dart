// Teşhis: Overture yer kayıtlarının ham alanları (Kozaklı / Dörtyol çevresi). Sınav değil.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tarla_degerleme/vektor.dart';

void main() {
  HttpOverrides.global = null;
  test('overture ham', () async {
    final l = await OvertureYer.hizmetler(39.1596, 34.8654, km: 8);
    print('eşlenen: ${l.length} · ham: ${OvertureYer.ham.length}');
    final anahtarlar = <String>{};
    for (final o in OvertureYer.ham) {
      anahtarlar.addAll(o.keys);
    }
    print('ALANLAR: $anahtarlar');
    for (final o in OvertureYer.ham) {
      final s = '$o';
      if (RegExp('czane|etrol|astane|ermal|harmacy|fuel|gas_station|hospital|hot_spring|Opet|Shell|BP', caseSensitive: false).hasMatch(s)) print(s);
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
