import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:vibration/vibration.dart';
import '../../core/services/local_detection_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_card.dart';

class DeveloperScreen extends StatefulWidget {
  const DeveloperScreen({super.key});

  @override
  State<DeveloperScreen> createState() => _DeveloperScreenState();
}

class _DeveloperScreenState extends State<DeveloperScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulse;
  List<_Item> _items = [];
  bool _loading = true;
  String _timestamp = '';

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _refresh();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _items = [];
    });

    final results = await Future.wait([
      // ── İzinler ──
      _check('İZİNLER', 'KAMERA', () async {
        final s = await Permission.camera.status;
        return (s.isGranted, s.isGranted ? 'VERİLDİ' : 'YOK');
      }),
      _check('İZİNLER', 'KONUM', () async {
        final p = await Geolocator.checkPermission();
        final ok =
            p == LocationPermission.always ||
            p == LocationPermission.whileInUse;
        return (ok, ok ? 'VERİLDİ' : 'YOK');
      }),
      _check('İZİNLER', 'MİKROFON', () async {
        final s = await Permission.microphone.status;
        return (s.isGranted, s.isGranted ? 'VERİLDİ' : 'YOK');
      }),
      _check('İZİNLER', 'REHBER', () async {
        final s = await Permission.contacts.status;
        return (s.isGranted, s.isGranted ? 'VERİLDİ' : 'YOK');
      }),
      _check('İZİNLER', 'ARAMA', () async {
        final s = await Permission.phone.status;
        return (s.isGranted, s.isGranted ? 'VERİLDİ' : 'YOK');
      }),

      // ── Sistem ──
      _check('SİSTEM', 'GPS SERVİSİ', () async {
        final ok = await Geolocator.isLocationServiceEnabled();
        return (ok, ok ? 'AÇIK' : 'KAPALI');
      }),
      _check('SİSTEM', 'TİTREŞİM MOTORU', () async {
        final ok = await Vibration.hasVibrator();
        return (ok, ok ? 'MEVCUT' : 'YOK');
      }),
      _check('SİSTEM', 'STT MOTORU', () async {
        final ok = await SpeechToText().initialize();
        return (ok, ok ? 'HAZIR' : 'KULLANILAMIYOR');
      }),

      // ── API & Ağ ──
      _check('API & AĞ', 'OPENAI API', () async {
        final sw = Stopwatch()..start();
        final res = await http
            .get(Uri.parse('https://api.openai.com'))
            .timeout(const Duration(seconds: 5));
        sw.stop();
        final ok = res.statusCode < 500;
        return (ok, '${res.statusCode} · ${sw.elapsedMilliseconds} ms');
      }),
      _check('API & AĞ', 'GOOGLE DIRECTIONS', _checkDirections),
      _check('API & AĞ', 'OPENAI ANAHTARI', () async {
        final k = dotenv.env['OPENAI_API_KEY'] ?? '';
        return (
          k.isNotEmpty,
          k.isNotEmpty ? '${k.substring(0, 7)}••••' : 'YOK',
        );
      }),
      _check('API & AĞ', 'MAPS ANAHTARI', () async {
        final k = dotenv.env['GOOGLE_MAPS_API_KEY'] ?? '';
        return (
          k.isNotEmpty,
          k.isNotEmpty ? '${k.substring(0, 7)}••••' : 'YOK',
        );
      }),
      _check('YEREL MODEL', 'YOLOV8 TFLITE', () async {
        await LocalDetectionService.instance.init();
        return (
          LocalDetectionService.instance.isReady,
          LocalDetectionService.instance.isReady ? 'HAZIR' : 'YOK',
        );
      }),
      _check('YEREL MODEL', 'SINIF SAYISI', () async {
        await LocalDetectionService.instance.init();
        final count = LocalDetectionService.instance.classCount;
        return (count == 32, '$count sınıf');
      }),
      _check('YEREL MODEL', 'SON TARAMA', () async {
        final ms = LocalDetectionService.instance.lastInferenceMs;
        return (ms != null, ms == null ? 'HENÜZ YOK' : '$ms ms');
      }),

      // ── Konum ──
      _check('KONUM', 'ANLIK KOORDİNAT', () async {
        final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(const Duration(seconds: 8));
        return (
          true,
          '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}',
        );
      }),
      _check('KONUM', 'GPS DOĞRULUĞU', () async {
        final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(const Duration(seconds: 8));
        final acc = p.accuracy;
        return (acc <= 30, '±${acc.round()} m');
      }),
    ]);

    final now = DateTime.now();
    if (mounted) {
      setState(() {
        _loading = false;
        _items = results;
        _timestamp =
            '${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}';
      });
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// Canlı Google Directions kontrolü — navigasyonun çalışıp çalışmayacağını
  /// gösterir. REQUEST_DENIED → API anahtarında Directions API kapalı.
  Future<(bool, String)> _checkDirections() async {
    final key = dotenv.env['GOOGLE_MAPS_API_KEY'] ?? '';
    if (key.isEmpty) return (false, 'ANAHTAR YOK');
    final sw = Stopwatch()..start();
    final uri =
        Uri.parse(
          'https://maps.googleapis.com/maps/api/directions/json',
        ).replace(
          queryParameters: {
            'origin': '41.0082,28.9784',
            'destination': '41.0151,28.9795',
            'mode': 'walking',
            'key': key,
          },
        );
    final res = await http.get(uri).timeout(const Duration(seconds: 6));
    sw.stop();
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final status = data['status'] as String? ?? 'BİLİNMİYOR';
    return (status == 'OK', '$status · ${sw.elapsedMilliseconds} ms');
  }

  Future<_Item> _check(
    String section,
    String label,
    Future<(bool, String)> Function() fn,
  ) async {
    try {
      final (ok, value) = await fn();
      return _Item(section, label, value, ok);
    } catch (_) {
      return _Item(section, label, 'HATA', false);
    }
  }

  IconData _sectionIcon(String s) {
    switch (s) {
      case 'İZİNLER':
        return Icons.lock_rounded;
      case 'SİSTEM':
        return Icons.memory_rounded;
      case 'API & AĞ':
        return Icons.cloud_rounded;
      case 'YEREL MODEL':
        return Icons.offline_bolt_rounded;
      case 'KONUM':
        return Icons.place_rounded;
      default:
        return Icons.circle;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Bölümleri sırayı koruyarak çıkar
    final sections = <String>[];
    for (final it in _items) {
      if (!sections.contains(it.section)) sections.add(it.section);
    }
    final okCount = _items.where((i) => i.ok).length;

    return GestureDetector(
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: AppBackground(
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  // ── Başlık ──
                  GlassCard(
                    glow: true,
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                    child: Row(
                      children: [
                        FadeTransition(
                          opacity: _pulse,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.accentBright,
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.accent.withAlpha(180),
                                  blurRadius: 12,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'SİSTEM DURUMU',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _loading
                                    ? 'Gören Göz v1.0.0 · taranıyor...'
                                    : 'Gören Göz v1.0.0 · $okCount/${_items.length} sağlıklı · $_timestamp',
                                style: const TextStyle(
                                  color: AppColors.textFaint,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // ── Telemetri listesi ──
                  Expanded(
                    child: _loading
                        ? const Center(
                            child: CircularProgressIndicator(
                              color: AppColors.accentBright,
                              strokeWidth: 2.5,
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.only(bottom: 8),
                            children: [
                              for (final s in sections) ...[
                                _SectionCard(
                                  title: s,
                                  icon: _sectionIcon(s),
                                  items: _items
                                      .where((i) => i.section == s)
                                      .toList(),
                                ),
                                const SizedBox(height: 14),
                              ],
                            ],
                          ),
                  ),

                  // ── Alt butonlar ──
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14, top: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: _Btn(
                            label: 'YENİLE',
                            icon: Icons.refresh_rounded,
                            filled: true,
                            onTap: _refresh,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Btn(
                            label: 'KAPAT',
                            icon: Icons.close_rounded,
                            filled: false,
                            onTap: () => Navigator.of(context).pop(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Veri modeli ──────────────────────────────────────────────────────────────
class _Item {
  final String section;
  final String label;
  final String value;
  final bool ok;
  const _Item(this.section, this.label, this.value, this.ok);
}

// ─── Bölüm kartı ──────────────────────────────────────────────────────────────
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.items,
  });
  final String title;
  final IconData icon;
  final List<_Item> items;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.accentBright, size: 15),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.accentBright,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final it in items) _Row(item: it),
        ],
      ),
    );
  }
}

// ─── Satır ────────────────────────────────────────────────────────────────────
class _Row extends StatelessWidget {
  const _Row({required this.item});
  final _Item item;

  @override
  Widget build(BuildContext context) {
    final color = item.ok ? AppColors.success : AppColors.danger;
    return Semantics(
      label: '${item.label}: ${item.value}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.label,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                item.value,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: item.ok ? AppColors.textPrimary : AppColors.danger,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Buton ────────────────────────────────────────────────────────────────────
class _Btn extends StatelessWidget {
  const _Btn({
    required this.label,
    required this.icon,
    required this.filled,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 15),
          decoration: BoxDecoration(
            gradient: filled ? AppGradients.accent : null,
            color: filled ? null : Colors.white.withAlpha(18),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: filled ? Colors.transparent : Colors.white.withAlpha(46),
            ),
            boxShadow: filled
                ? [
                    BoxShadow(
                      color: AppColors.accent.withAlpha(110),
                      blurRadius: 22,
                      spreadRadius: -3,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                color: filled ? Colors.white : AppColors.textPrimary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: filled ? Colors.white : AppColors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
