import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

/// Mor/indigo gradyan zemin + yumuşak ışıltı kümeleri (glow blobs).
/// Glassmorphism kartların arkasında derinlik hissi verir.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: AppGradients.background),
      child: Stack(
        children: [
          const Positioned(
            top: -130,
            left: -90,
            child: _Glow(color: AppColors.glowA, size: 340),
          ),
          const Positioned(
            bottom: -160,
            right: -110,
            child: _Glow(color: AppColors.glowB, size: 380),
          ),
          const Positioned(
            top: 220,
            right: -140,
            child: _Glow(color: AppColors.accentDeep, size: 300),
          ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color.withAlpha(95), color.withAlpha(0)],
          ),
        ),
      ),
    );
  }
}
