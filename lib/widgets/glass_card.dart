import 'dart:ui';

import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

/// Buzlu cam (frosted glass) kart. Arkasındaki içeriği bulanıklaştırıp
/// üzerine yarı saydam beyaz katman + ince kenar uygular.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = 26,
    this.blur = 22,
    this.fillAlpha = 20,
    this.borderColor,
    this.glow = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double blur;
  final int fillAlpha;
  final Color? borderColor;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          if (glow)
            BoxShadow(
              color: AppColors.accent.withAlpha(70),
              blurRadius: 36,
              spreadRadius: -6,
            ),
          BoxShadow(
            color: Colors.black.withAlpha(90),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: borderColor ?? Colors.white.withAlpha(46),
                width: 1.2,
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withAlpha(fillAlpha + 10),
                  Colors.white.withAlpha(fillAlpha ~/ 2),
                ],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
