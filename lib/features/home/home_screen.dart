import 'dart:async';

import 'package:camera/camera.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import '../../core/haptics.dart';
import '../../core/services/scene_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/voice_guide.dart';
import '../../widgets/glass_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import '../contacts/contacts_screen.dart';
import '../developer/developer_screen.dart';
import '../navigation/navigation_screen.dart';

enum HomeStatus { idle, analyzing, localScanning, reading }

final homeStatusProvider = StateProvider<HomeStatus>((_) => HomeStatus.idle);

final transcriptProvider = StateProvider<List<String>>(
  (_) => const ['[Sistem] Hazır. Çevrenizi anlatmam için ekrana dokunun.'],
);

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final FlutterTts _tts = FlutterTts(); // arama/navigasyonla aynı cihaz sesi
  String _lastSpoken = ''; // son sahne/yazı çıktısı (uzun bas → tekrar)

  bool _online = true; // internet durumu (sol üst sembol + OCR yönlendirmesi)
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  late AnimationController _pulse;
  late Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(
      begin: 0.95,
      end: 1.07,
    ).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));
    _initTts();
    _initCamera();
    _initConnectivity();
  }

  Future<void> _initConnectivity() async {
    try {
      final r = await Connectivity().checkConnectivity();
      if (mounted) {
        setState(() => _online = r.any((e) => e != ConnectivityResult.none));
      }
    } catch (_) {}
    _connSub = Connectivity().onConnectivityChanged.listen((r) {
      if (mounted) {
        setState(() => _online = r.any((e) => e != ConnectivityResult.none));
      }
    });
  }

  /// Uygulama arka plana atılınca kamerayı serbest bırak, dönünce yeniden kur.
  /// (Aksi halde dönüşte donmuş/siyah önizleme veya çökme olur.)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      SceneService.instance.disposeCamera();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      if (!SceneService.instance.isReady) _initCamera();
    }
  }

  Future<void> _initTts() async {
    await _tts.setLanguage('tr-TR');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.awaitSpeakCompletion(true);
    // İlk girişte kısa sesli tanıtım (oturumda bir kez)
    if (VoiceGuide.shouldSpeak('home')) {
      _speak(
        'Ana ekran. Çevrenizi anlatmam için ekrana dokunun. '
        'Hızlı yerel tarama için çift dokunun. '
        'Yazı okumak için yukarı kaydırın. '
        'Tekrar dinlemek için uzun basın. '
        'Sağa kaydırarak navigasyon, sola kaydırarak sesli arama açılır.',
      );
    }
  }

  Future<void> _initCamera() async {
    await SceneService.instance.init();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connSub?.cancel();
    SceneService.instance.disposeCamera();
    _tts.stop();
    _pulse.dispose();
    super.dispose();
  }

  void _addToTranscript(String msg) {
    ref.read(transcriptProvider.notifier).update((list) => [...list, msg]);
  }

  /// Tek dokunuş → internet varsa Vision sahne analizi, yoksa local model.
  Future<void> _analyzeScene() async {
    if (ref.read(homeStatusProvider) != HomeStatus.idle) return;

    if (!SceneService.instance.isReady) {
      _addToTranscript('[Sistem] Kamera hazır değil.');
      _speak('Kamera hazır değil.');
      return;
    }

    heavyVibrate();
    ref.read(homeStatusProvider.notifier).state = _online
        ? HomeStatus.analyzing
        : HomeStatus.localScanning;
    _addToTranscript(
      _online
          ? '[Sistem] Sahne analiz ediliyor...'
          : '[Sistem] İnternet yok. Yerel modelle taranıyor...',
    );

    final description = _online
        ? await SceneService.instance.analyze()
        : await SceneService.instance.analyzeLocal();
    _addToTranscript('[Asistan] $description');
    _lastSpoken = description; // tekrar için sakla
    await _speak(description);

    if (mounted) {
      ref.read(homeStatusProvider.notifier).state = HomeStatus.idle;
    }
  }

  /// Çift dokunuş → internet durumundan bağımsız yerel YOLOv8 taraması.
  Future<void> _analyzeLocal() async {
    if (ref.read(homeStatusProvider) != HomeStatus.idle) return;

    if (!SceneService.instance.isReady) {
      _addToTranscript('[Sistem] Kamera hazır değil.');
      _speak('Kamera hazır değil.');
      return;
    }

    heavyVibrate();
    ref.read(homeStatusProvider.notifier).state = HomeStatus.localScanning;
    _addToTranscript('[Sistem] Yerel modelle hızlı tarama yapılıyor...');

    final description = await SceneService.instance.analyzeLocal();
    _addToTranscript('[Yerel Model] $description');
    _lastSpoken = description;
    await _speak(description);

    if (mounted) {
      ref.read(homeStatusProvider.notifier).state = HomeStatus.idle;
    }
  }

  /// Yukarı kaydır → yazı oku. İnternet varsa Vision API, yoksa cihaz-içi
  /// ML Kit ile okur (SceneService hibrit yönlendirir).
  Future<void> _readText() async {
    if (ref.read(homeStatusProvider) != HomeStatus.idle) return;

    if (!SceneService.instance.isReady) {
      _addToTranscript('[Sistem] Kamera hazır değil.');
      _speak('Kamera hazır değil.');
      return;
    }

    heavyVibrate();
    ref.read(homeStatusProvider.notifier).state = HomeStatus.reading;
    _addToTranscript('[Sistem] Yazı okunuyor...');

    final text = await SceneService.instance.readText();
    _addToTranscript('[Asistan] $text');
    _lastSpoken = text; // tekrar için sakla
    await _speak(text);

    if (mounted) {
      ref.read(homeStatusProvider.notifier).state = HomeStatus.idle;
    }
  }

  Future<void> _speak(String text) async {
    try {
      await _tts.stop();
      await _tts.speak(_ttsText(text));
    } catch (_) {}
  }

  /// TTS'in tamamı BÜYÜK harf kelimeleri tek tek harfleyerek okumasını önler
  /// (ör. "İSTANBULUN" → "istanbulun"). Tanınmayan büyük harfli kelimeleri
  /// motor "kısaltma" sanıp harfliyor; küçük harfe çevirince kelime gibi okur.
  String _ttsText(String s) => s
      .split(RegExp(r'\s+'))
      .map(
        (w) => (w.length > 1 && w == w.toUpperCase() && w != w.toLowerCase())
            ? _trLower(w)
            : w,
      )
      .join(' ')
      .trim();

  /// Türkçe küçük harfe çevirme (I→ı, İ→i).
  String _trLower(String s) =>
      s.replaceAll('I', 'ı').replaceAll('İ', 'i').toLowerCase();

  /// Uzun bas → son sahne tarifini tekrar seslendir.
  Future<void> _repeatLast() async {
    heavyVibrate();
    if (_lastSpoken.isEmpty) {
      await _speak(
        'Henüz bir analiz yok. Çevreyi anlatmam için ekrana dokunun.',
      );
    } else {
      await _speak(_lastSpoken);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(homeStatusProvider);
    final transcript = ref.watch(transcriptProvider);
    final h = MediaQuery.of(context).size.height;

    return Semantics(
      label:
          'Ana ekran. Dokununca çevrenizi sesli anlatırım. Çift dokununca yerel modelle hızlı tarama yaparım. Yukarı kaydırınca yazı okurum. Uzun basınca son çıktıyı tekrarlarım. Sağa kaydırma navigasyon, sola kaydırma sesli arama.',
      child: GestureDetector(
        onTap: _analyzeScene,
        onDoubleTap: _analyzeLocal,
        onLongPress: _repeatLast,
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -300) {
            _readText(); // yukarı kaydır → yazı oku
          }
        },
        onHorizontalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v > 300) {
            heavyVibrate();
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const NavigationScreen()));
          } else if (v < -300) {
            heavyVibrate();
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const ContactsScreen()));
          }
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              // Kamera arka planı (paylaşılan servis)
              if (SceneService.instance.isReady)
                Positioned.fill(
                  child: CameraPreview(SceneService.instance.controller!),
                ),

              // Gradyan karartma — derinlik
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        AppColors.bg.withAlpha(215),
                        AppColors.accentDeep.withAlpha(64),
                        AppColors.bg.withAlpha(240),
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
              ),

              // Merkez durum göstergesi
              Positioned.fill(
                child: Align(
                  alignment: const Alignment(0, -0.30),
                  child: _StatusWidget(status: status, pulse: _pulseAnim),
                ),
              ),

              // Kaydırma ipuçları (transcript panelinin üstünde)
              Positioned(
                left: 16,
                right: 16,
                bottom: h / 3 + 30,
                child: const _SwipeHints(),
              ),

              // Canlı deşifre paneli (alt 1/3)
              Positioned(
                left: 14,
                right: 14,
                bottom: 18,
                height: h / 3,
                child: _TranscriptPanel(messages: transcript),
              ),

              // Üst şerit: marka + Dev Mode
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Bağlantı durumu sembolü (internet var/yok)
                        Semantics(
                          label: _online ? 'İnternet bağlı' : 'İnternet yok',
                          child: GlassCard(
                            radius: 30,
                            blur: 14,
                            padding: const EdgeInsets.all(11),
                            child: Icon(
                              _online
                                  ? Icons.cloud_done_rounded
                                  : Icons.cloud_off_rounded,
                              color: _online
                                  ? AppColors.success
                                  : AppColors.danger,
                              size: 20,
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'Geliştirici modu',
                          child: GestureDetector(
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const DeveloperScreen(),
                                ),
                              );
                            },
                            behavior: HitTestBehavior.opaque,
                            child: GlassCard(
                              radius: 30,
                              blur: 14,
                              padding: const EdgeInsets.all(11),
                              child: const Icon(
                                Icons.code_rounded,
                                color: AppColors.accentBright,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusWidget extends StatelessWidget {
  const _StatusWidget({required this.status, required this.pulse});
  final HomeStatus status;
  final Animation<double> pulse;

  @override
  Widget build(BuildContext context) {
    final busy = status != HomeStatus.idle;
    final label = switch (status) {
      HomeStatus.idle => 'Sahne Analizi',
      HomeStatus.analyzing => 'Analiz ediliyor',
      HomeStatus.localScanning => 'Yerel tarama',
      HomeStatus.reading => 'Yazı okunuyor',
    };
    return Semantics(
      label: busy ? label : 'Sahne için dokun, yazı için yukarı kaydır',
      child: _Orb(
        icon: Icons.visibility_rounded,
        label: label,
        hint: busy
            ? 'Lütfen bekleyin'
            : 'Dokun: anlat  ·  çift dokun: yerel  ·  ↑ yazı oku',
        pulse: pulse,
        animate: !busy,
        busy: busy,
      ),
    );
  }
}

/// Gradyanlı, ışıltılı durum orb'u — göz temalı.
class _Orb extends StatelessWidget {
  const _Orb({
    required this.icon,
    required this.label,
    required this.hint,
    required this.pulse,
    required this.animate,
    required this.busy,
  });
  final IconData icon;
  final String label;
  final String hint;
  final Animation<double> pulse;
  final bool animate;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final orb = Container(
      width: 156,
      height: 156,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppGradients.accent,
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withAlpha(busy ? 175 : 120),
            blurRadius: busy ? 56 : 40,
            spreadRadius: busy ? 6 : 2,
          ),
        ],
      ),
      child: Center(
        child: busy
            ? const SizedBox(
                width: 50,
                height: 50,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 3.5,
                ),
              )
            : Icon(icon, color: Colors.white, size: 70),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        animate ? ScaleTransition(scale: pulse, child: orb) : orb,
        const SizedBox(height: 28),
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          hint,
          style: const TextStyle(
            color: AppColors.textFaint,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Sol/sağ kaydırma yön ipuçları (jüri için görsel, erişilebilir).
class _SwipeHints extends StatelessWidget {
  const _SwipeHints();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: const [
        _HintChip(
          icon: Icons.chevron_left_rounded,
          label: 'Sesli Arama',
          iconLeft: true,
        ),
        _HintChip(
          icon: Icons.chevron_right_rounded,
          label: 'Navigasyon',
          iconLeft: false,
        ),
      ],
    );
  }
}

class _HintChip extends StatelessWidget {
  const _HintChip({
    required this.icon,
    required this.label,
    required this.iconLeft,
  });
  final IconData icon;
  final String label;
  final bool iconLeft;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      style: const TextStyle(
        color: AppColors.accentBright,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );
    final arrow = Icon(icon, color: AppColors.accentBright, size: 20);
    return Semantics(
      label: iconLeft ? 'Sola kaydırarak $label' : 'Sağa kaydırarak $label',
      child: GlassCard(
        radius: 24,
        blur: 14,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: iconLeft
              ? [arrow, const SizedBox(width: 4), text]
              : [text, const SizedBox(width: 4), arrow],
        ),
      ),
    );
  }
}

class _TranscriptPanel extends StatelessWidget {
  const _TranscriptPanel({required this.messages});
  final List<String> messages;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: EdgeInsets.zero,
      radius: 24,
      blur: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: 'Anlatım paneli',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.success,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'ANLATIM',
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 2.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: Colors.white.withAlpha(28)),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
              reverse: true,
              itemCount: messages.length,
              itemBuilder: (_, i) {
                final msg = messages[messages.length - 1 - i];
                final isAssistant = msg.startsWith('[Asistan]');
                return Semantics(
                  label: msg,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      msg,
                      style: TextStyle(
                        color: isAssistant
                            ? AppColors.accentBright
                            : AppColors.textMuted,
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: isAssistant
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
