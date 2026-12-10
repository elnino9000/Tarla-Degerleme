// Yükleme çubuğu: gerçekten biten işlerin oranıyla dolar (tahmini süre yok).
// oran null ise (tek bir isteğin beklendiği yerler) ışık çubuğun üstünde gidip gelir.
import 'package:flutter/material.dart';

class IlerlemeCubugu extends StatefulWidget {
  final double? oran;
  final double yukseklik;
  const IlerlemeCubugu({super.key, this.oran, this.yukseklik = 14});
  @override
  State<IlerlemeCubugu> createState() => _IlerlemeCubuguState();
}

class _IlerlemeCubuguState extends State<IlerlemeCubugu> with SingleTickerProviderStateMixin {
  late final AnimationController _isik =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _isik.dispose();
    super.dispose();
  }

  static const _renkler = [Color(0xFF2EE6A6), Color(0xFF3D8BFF), Color(0xFFB57BFF)];

  @override
  Widget build(BuildContext context) {
    final h = widget.yukseklik;
    final oran = widget.oran?.clamp(0.0, 1.0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Container(
        height: h,
        decoration: BoxDecoration(
          color: const Color(0xFF1C2244),
          borderRadius: BorderRadius.circular(h),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(builder: (context, k) {
          final w = k.maxWidth;
          if (oran == null) {
            // belirsiz: parlak bir parça soldan sağa akar
            return AnimatedBuilder(
              animation: _isik,
              builder: (_, __) {
                final parca = w * 0.35;
                final x = -parca + (w + parca) * Curves.easeInOut.transform(_isik.value);
                return Stack(children: [
                  Positioned(
                    left: x,
                    top: 0,
                    bottom: 0,
                    width: parca,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(h),
                        gradient: const LinearGradient(colors: _renkler),
                      ),
                    ),
                  ),
                ]);
              },
            );
          }
          return TweenAnimationBuilder<double>(
            tween: Tween(end: oran),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (_, v, __) => Stack(children: [
              Container(
                width: w * v,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(h),
                  gradient: const LinearGradient(colors: _renkler),
                  boxShadow: const [BoxShadow(color: Color(0x662EE6A6), blurRadius: 10)],
                ),
              ),
              // dolan kısmın üstünde hafif bir parıltı akar
              if (v > 0.02 && v < 1)
                AnimatedBuilder(
                  animation: _isik,
                  builder: (_, __) {
                    final dolu = w * v;
                    final p = dolu * 0.4;
                    return Positioned(
                      left: -p + (dolu + p) * _isik.value,
                      top: 0,
                      bottom: 0,
                      width: p,
                      child: Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                              colors: [Color(0x00FFFFFF), Color(0x55FFFFFF), Color(0x00FFFFFF)]),
                        ),
                      ),
                    );
                  },
                ),
            ]),
          );
        }),
      ),
      if (oran != null) ...[
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: oran),
            duration: const Duration(milliseconds: 700),
            builder: (_, v, __) => Text('%${(v * 100).round()}',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white)),
          ),
        ),
      ],
    ]);
  }
}
