import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'imar.dart';

/// Belediyenin açık formunu kullanır. Oturum, onay veya kullanıcı işlemi
/// isteyen sayfalarda devam etmez. Hiçbir rapor başka kayda taşınmaz.
class ImarFormu extends StatefulWidget {
  final ImarParsel parsel;
  final void Function(Uri, Map<String, String>) sonuc;
  const ImarFormu({super.key, required this.parsel, required this.sonuc});
  @override
  State<ImarFormu> createState() => _ImarFormuState();
}

class _ImarFormuState extends State<ImarFormu> {
  WebViewController? _sayfa;
  bool _bitti = false;
  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) unawaited(_baslat());
  }

  @override
  void dispose() {
    _bitti = true;
    super.dispose();
  }

  Future<void> _baslat() async {
    final p = widget.parsel;
    final adres = await ImarDizini.bul(p);
    if (_bitti || adres == null) return;
    try {
      await _oku(p, adres).timeout(const Duration(seconds: 38));
    } catch (_) {
      // Bağlantı hatası imar kararı değildir.
    } finally {
      _bitti = true;
      if (mounted && _sayfa != null) setState(() => _sayfa = null);
    }
  }

  Future<void> _oku(ImarParsel p, Uri adres) async {
    final c = WebViewController();
    final hazir = Completer<void>();
    bool izin(Uri? u) =>
        u != null && ImarDizini.resmi(u) && u.host == adres.host;
    await c.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (r) => izin(Uri.tryParse(r.url))
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageFinished: (s) {
          if (!hazir.isCompleted && izin(Uri.tryParse(s))) hazir.complete();
        },
      ),
    );
    await c.setJavaScriptMode(JavaScriptMode.unrestricted);
    if (_bitti) return;
    setState(() => _sayfa = c);
    await c.loadRequest(adres);
    await hazir.future;
    if (_bitti) return;
    Future<dynamic> js(String kod) async {
      if (_bitti || !izin(Uri.tryParse(await c.currentUrl() ?? '')))
        return null;
      if (_bitti) return null;
      final sonuc = await c.runJavaScriptReturningResult(
        '(()=>{if(location.origin!==${jsonEncode(adres.origin)})return null; $kod})()',
      );
      return jsonDecode(sonuc.toString());
    }

    // Yalnızca doğrulanmış KEOS formundaki arama düğmesini kullan.
    final ok = await js("""
      const el=id=>document.getElementById(id);
      if(!el('tab-btn2')||!el('btnAdaParselSearch')||!el('result-content')||
         !el('parselid')||document.querySelector('input[type=password],iframe[src*=captcha]'))return false;
      el('tab-btn2').click();
      if(el('txtAda')&&el('txtParsel')&&el('txtAda').getClientRects().length){
        el('txtAda').value='${p.ada}';el('txtParsel').value='${p.parsel}';
      }else if(el('txtAdaParsel'))el('txtAdaParsel').value='${p.numara}';
      else return false;
      if(el('chkMulti')?.checked)return false;
      el('btnAdaParselSearch').click();return true;
    """);
    if (ok != true) return;
    const liste =
        "Array.from(document.querySelectorAll('#result-content .result-item'))";
    for (int i = 0; i < 20 && !_bitti; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final satirlar = await js("return $liste.map(x=>x.innerText.trim());");
      if (satirlar is! List || satirlar.isEmpty) continue;
      final sec = p.sec(satirlar.cast<String>());
      if (sec == null) return;
      final acildi = await js("""
        const kart=$liste[$sec];
        if(!kart||kart.innerText.trim()!==${jsonEncode(satirlar[sec])})return false;
        kart.click();
        const btn=Array.from(document.querySelectorAll('.btn-imar-action')).find(b=>b.getClientRects().length&&!b.disabled);
        if(!btn||!document.getElementById('parselid').value)return false;
        btn.click();return true;
      """);
      if (acildi != true) return;
      for (int j = 0; j < 24 && !_bitti; j++) {
        await Future<void>.delayed(const Duration(milliseconds: 550));
        if (_bitti) return;
        final u = Uri.tryParse(await c.currentUrl() ?? '');
        if (u == null ||
            !izin(u) ||
            !u.path.toLowerCase().endsWith('/imar.aspx'))
          continue;
        final rows = await js("""
          return Array.from(document.querySelectorAll('#htmlOutput .divTableRow')).map(r=>
            Array.from(r.querySelectorAll('.divTableCellLabel,.divTableContent')).map(t=>{
              const n=t.cloneNode(true);n.querySelectorAll('.no-print,script,style').forEach(x=>x.remove());
              return n.textContent.trim();
            }));
        """);
        if (rows is! List || rows.isEmpty) continue;
        final sonuc = p.rapor([
          for (final row in rows) (row as List).cast<String>(),
        ]);
        if (!_bitti && mounted && sonuc != null) widget.sonuc(u, sonuc);
        return;
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) => _sayfa == null
      ? const SizedBox.shrink()
      : Offstage(
          child: SizedBox(
            width: 360,
            height: 640,
            child: WebViewWidget(controller: _sayfa!),
          ),
        );
}

class ImarKarti extends StatelessWidget {
  final Uri kaynak;
  final Map<String, String> bilgiler;
  const ImarKarti(this.kaynak, this.bilgiler, {super.key});
  @override
  Widget build(BuildContext context) => Card(
    color: const Color(0xff151b33),
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Belediye imar bilgisi',
            style: TextStyle(
              fontSize: 18,
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          for (final b in bilgiler.entries)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Text.rich(
                TextSpan(
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                  children: [
                    TextSpan(
                      text: '${b.key}  ',
                      style: const TextStyle(
                        color: Color(0xffffc767),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    TextSpan(text: b.value),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            '${kaynak.host} · Bilgi amaçlıdır',
            style: const TextStyle(color: Color(0xffbecadd), fontSize: 12),
          ),
        ],
      ),
    ),
  );
}
