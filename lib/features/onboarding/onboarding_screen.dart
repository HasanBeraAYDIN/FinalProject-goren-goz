import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/haptics.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_card.dart';
import '../home/home_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final List<_PermissionStep> _steps = const [
    _PermissionStep(
      permission: Permission.camera,
      title: 'Kamera İzni',
      description: 'Çevrenizi analiz edebilmem için kameraya ihtiyacım var.',
      hint: 'Kamera izni vermek için ekrana dokunun',
    ),
    _PermissionStep(
      permission: Permission.locationWhenInUse,
      title: 'Konum İzni',
      description: 'Size navigasyon sağlayabilmem için konumunuza ihtiyacım var.',
      hint: 'Konum izni vermek için ekrana dokunun',
    ),
    _PermissionStep(
      permission: Permission.microphone,
      title: 'Mikrofon İzni',
      description: 'Sesli komutlarınızı anlayabilmem için mikrofona ihtiyacım var.',
      hint: 'Mikrofon izni vermek için ekrana dokunun',
    ),
    _PermissionStep(
      permission: Permission.contacts,
      title: 'Rehber İzni',
      description: 'Kişilerinizi aramanıza yardımcı olabilmem için rehbere ihtiyacım var.',
      hint: 'Rehber izni vermek için ekrana dokunun',
    ),
    _PermissionStep(
      permission: Permission.phone,
      title: 'Arama İzni',
      description: 'Doğrudan arama başlatabilmem için telefon iznine ihtiyacım var.',
      hint: 'Arama izni vermek için ekrana dokunun',
    ),
  ];

  int _currentStep = 0;
  bool _isRequesting = false;
  bool _allDone = false;

  final FlutterTts _tts = FlutterTts(); // cihaz-içi sesli yönlendirme

  @override
  void initState() {
    super.initState();
    _initTts();
  }

  Future<void> _initTts() async {
    await _tts.setLanguage('tr-TR');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.awaitSpeakCompletion(true);
    _speakStep(); // ilk adımı (hoş geldiniz ile) seslendir
  }

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  Future<void> _speak(String text) async {
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (_) {}
  }

  /// Geçerli izin adımını sesli + titreşimli anlatır (popup'tan önce uyarır).
  void _speakStep() {
    heavyVibrate();
    final step = _steps[_currentStep];
    final prefix = _currentStep == 0
        ? "Gören Göz'e hoş geldiniz. Sizden beş izin isteyeceğim. "
        : '';
    _speak('$prefix${step.description} İzin vermek için ekrana dokunun.');
  }

  Future<void> _requestCurrentPermission() async {
    if (_isRequesting) return;
    setState(() => _isRequesting = true);

    final status = await _steps[_currentStep].permission.request();

    if (!mounted) return;
    setState(() => _isRequesting = false);

    if (status.isGranted || status.isDenied) {
      if (_currentStep < _steps.length - 1) {
        setState(() => _currentStep++);
        _speakStep(); // yeni adımı seslendir
      } else {
        _navigateToHome();
      }
    }
  }

  Future<void> _navigateToHome() async {
    setState(() => _allDone = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboarding_completed', true);
    await _speak('Kurulum tamamlandı.'); // awaitSpeakCompletion ile biter
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final step = _steps[_currentStep];
    final progress = _allDone ? 1.0 : _currentStep / _steps.length;

    return Semantics(
      label: 'İzin ekranı, adım ${_currentStep + 1} / ${_steps.length}',
      child: GestureDetector(
        onTap: _requestCurrentPermission,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: AppBackground(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    // ── İlerleme çubuğu (gradyan, yuvarlatılmış) ──
                    Semantics(
                      label: 'İlerleme: %${(progress * 100).round()}',
                      child: _ProgressBar(value: progress),
                    ),
                    Expanded(
                      child: Center(
                        child: GlassCard(
                          glow: true,
                          padding: const EdgeInsets.fromLTRB(28, 40, 28, 40),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // İkon orb
                              Semantics(
                                button: true,
                                label: step.hint,
                                hint: 'Ekrana dokunun',
                                child: _IconOrb(
                                  icon: _allDone
                                      ? Icons.check_rounded
                                      : Icons.touch_app_rounded,
                                  busy: _isRequesting,
                                ),
                              ),
                              const SizedBox(height: 32),
                              Semantics(
                                label: step.title,
                                child: Text(
                                  step.title,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 30,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.3,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Semantics(
                                label: step.description,
                                child: Text(
                                  step.description,
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 17,
                                    height: 1.6,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              const SizedBox(height: 28),
                              // İpucu rozeti
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 10),
                                decoration: BoxDecoration(
                                  color: AppColors.accent.withAlpha(38),
                                  borderRadius: BorderRadius.circular(30),
                                  border: Border.all(
                                      color: AppColors.accent.withAlpha(90)),
                                ),
                                child: Text(
                                  step.hint,
                                  style: const TextStyle(
                                    color: AppColors.accentBright,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // ── Adım noktaları ──
                    Semantics(
                      label: 'Adım ${_currentStep + 1} / ${_steps.length}',
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 28, top: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List.generate(
                            _steps.length,
                            (i) => AnimatedContainer(
                              duration: const Duration(milliseconds: 300),
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              width: i == _currentStep ? 28 : 8,
                              height: 8,
                              decoration: BoxDecoration(
                                gradient: i == _currentStep
                                    ? AppGradients.accent
                                    : null,
                                color: i == _currentStep
                                    ? null
                                    : Colors.white.withAlpha(38),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gradyan dolgulu, yuvarlatılmış ilerleme çubuğu.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});
  final double value;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 8,
        color: Colors.white.withAlpha(28),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: value.clamp(0.0, 1.0),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              decoration: const BoxDecoration(gradient: AppGradients.accent),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gradyanlı, ışıltılı yuvarlak ikon kabı.
class _IconOrb extends StatelessWidget {
  const _IconOrb({required this.icon, required this.busy});
  final IconData icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 116,
      height: 116,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppGradients.accent,
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withAlpha(140),
            blurRadius: 40,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Center(
        child: busy
            ? const SizedBox(
                width: 40,
                height: 40,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 3,
                ),
              )
            : Icon(icon, color: Colors.white, size: 56),
      ),
    );
  }
}

class _PermissionStep {
  final Permission permission;
  final String title;
  final String description;
  final String hint;

  const _PermissionStep({
    required this.permission,
    required this.title,
    required this.description,
    required this.hint,
  });
}
