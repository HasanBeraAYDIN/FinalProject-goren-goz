import 'dart:async';

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import '../../core/haptics.dart';
import '../../core/theme/app_theme.dart';
import '../../core/voice_guide.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_card.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:url_launcher/url_launcher.dart';

enum _Status { idle, listening, processing, confirming }

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen>
    with SingleTickerProviderStateMixin {
  final SpeechToText _speech = SpeechToText();
  final FlutterTts _tts = FlutterTts(); // cihaz-içi (offline) TTS

  late final AnimationController _pulse;
  late final Animation<double> _pulseAnim;

  _Status _status = _Status.idle;
  String _hint = 'Aramak istediğiniz kişinin adını söyleyin';
  bool _speechAvailable = false;
  String _lastWords = ''; // dinleme sırasında biriken son tanıma
  bool _resultHandled = false; // her oturumda tek kez işle

  // Onay adımı (arama öncesi)
  Timer? _confirmTimer;
  String? _pendingName;
  String? _pendingNumber;
  static const _confirmWindow = Duration(seconds: 6);

  static const _stopWords = {
    'ara', 'bul', 'telefon', 'et', 'etmek', 'lutfen', 'simdi',
    'hemen', 'acil', 'bir', 've', 'ile', 'beni', 'onu',
  };

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.95, end: 1.07).animate(
      CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
    );
    _initSpeech();
    _initTts();
  }

  Future<void> _initTts() async {
    // Cihazın yerel TTS motoru — internet gerektirmez.
    await _tts.setLanguage('tr-TR');
    await _tts.setSpeechRate(0.5); // anlaşılır tempo
    await _tts.setVolume(1.0);
    await _tts.awaitSpeakCompletion(true); // speak() bitişini bekle
    // İlk girişte kısa sesli tanıtım (oturumda bir kez)
    if (VoiceGuide.shouldSpeak('contacts')) {
      _speak('Sesli arama ekranı. Aramak için ekrana dokunup kişinin adını '
          'söyleyin. Geri dönmek için aşağı kaydırın.');
    }
  }

  /// Offline sesli geri bildirim. Hata olsa bile akışı kesmez.
  Future<void> _speak(String text) async {
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (_) {}
  }

  Future<void> _initSpeech() async {
    _speechAvailable = await _speech.initialize(
      onError: (_) {
        if (_status == _Status.listening) _noSpeechDetected();
      },
      onStatus: (status) {
        // Dinleme bittiğinde: tanınan metni işle, yoksa "duyamadım".
        if ((status == 'done' || status == 'notListening') &&
            _status == _Status.listening) {
          if (_lastWords.trim().isNotEmpty) {
            _handleResult(_lastWords);
          } else {
            _noSpeechDetected();
          }
        }
      },
    );
    if (mounted) setState(() {});
  }

  /// Sonucu tek kez işler (onResult final ve onStatus done çakışmasını önler).
  void _handleResult(String words) {
    if (_resultHandled) return;
    _resultHandled = true;
    if (mounted) setState(() => _status = _Status.processing);
    _findAndCall(words);
  }

  void _noSpeechDetected() {
    if (_resultHandled || !mounted) return;
    _resultHandled = true;
    setState(() => _status = _Status.idle);
    _setHint('Sizi duyamadım, tekrar deneyin.');
    _speak('Sizi duyamadım, tekrar deneyin.');
  }

  @override
  void dispose() {
    _confirmTimer?.cancel();
    _pulse.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  Future<void> _onTap() async {
    if (_status == _Status.processing) return;

    // Onay bekleniyorsa: dokunma = aramayı ONAYLA.
    if (_status == _Status.confirming) {
      heavyVibrate();
      await _confirmCall();
      return;
    }

    heavyVibrate();

    if (_status == _Status.listening) {
      await _speech.stop(); // sonucu onStatus işler
      return;
    }

    if (!_speechAvailable) {
      _setHint('Ses tanıma bu cihazda kullanılamıyor.');
      _speak('Ses tanıma bu cihazda kullanılamıyor.');
      return;
    }

    _lastWords = '';
    _resultHandled = false;
    setState(() {
      _status = _Status.listening;
      _hint = 'Dinliyorum... Durdurmak için tekrar dokunun.';
    });

    await _speech.listen(
      onResult: (result) {
        _lastWords = result.recognizedWords; // kısmi + final biriktir
        // Duyulanı ekranda canlı göster
        if (mounted && _status == _Status.listening && _lastWords.isNotEmpty) {
          setState(() => _hint = '"$_lastWords"');
        }
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
          _handleResult(result.recognizedWords);
        }
      },
      listenOptions: SpeechListenOptions(
        localeId: 'tr-TR',
        pauseFor: const Duration(seconds: 2),
        partialResults: true,
      ),
    );
  }

  // Turkce karakterleri ASCII'ye indirger — STT ciktisindan dolayi farkliliklari onler
  String _normalize(String s) {
    return s
        .toLowerCase()
        .replaceAll('ş', 's') // s-cedilla
        .replaceAll('ğ', 'g') // g-breve
        .replaceAll('ı', 'i') // dotless i
        .replaceAll('ö', 'o') // o-umlaut
        .replaceAll('ü', 'u') // u-umlaut
        .replaceAll('ç', 'c'); // c-cedilla
  }

  String _clean(String raw) {
    return raw
        .split(RegExp(r'\s+'))
        .map((w) => w.split(RegExp(r"['’`]")).first)
        .where((w) => w.isNotEmpty && !_stopWords.contains(_normalize(w)))
        .join(' ')
        .trim();
  }

  Contact? _match(List<Contact> contacts, String query) {
    final q = _normalize(query);
    if (q.isEmpty) return null; // boş sorgu ilk kişiyi DÖNDÜRMEMELİ

    // 1. Normalize edilmis tam isim eslesmesi
    for (final c in contacts) {
      final name = _normalize(c.displayName);
      if (q.contains(name) || name.contains(q)) return c;
    }

    // 2. Normalize edilmis isim parcasi eslesmesi (ad veya soyad)
    for (final c in contacts) {
      final parts = _normalize(c.displayName).split(' ');
      if (parts.any((p) => p.length > 2 && q.contains(p))) return c;
    }

    return null;
  }

  Future<void> _findAndCall(String raw) async {
    final cleaned = _clean(raw);

    // Boş/anlamsız komut (ör. sadece "ara") → kimseyi arama.
    if (cleaned.isEmpty) {
      _setHint('Anlayamadım. Lütfen kişinin adını söyleyin.');
      await _speak('Anlayamadım. Lütfen kişinin adını söyleyin.');
      _reset();
      return;
    }

    _setHint('Duyulan: "$raw"\nRehberde aranıyor...');

    Contact? contact;
    try {
      // İzin onboarding'de alındı; yine de güvenlik için kontrol et.
      var status = await Permission.contacts.status;
      if (status.isDenied) status = await Permission.contacts.request();

      if (!status.isGranted) {
        _setHint('Rehber izni verilmedi.');
        await _speak('Rehber izni verilmedi.');
        _reset();
        return;
      }

      final contacts = await FlutterContacts.getContacts(withProperties: true);
      contact = _match(contacts, cleaned);
    } catch (_) {
      _setHint('Rehbere erişilemedi.');
      await _speak('Rehbere erişilemedi.');
      _reset();
      return;
    }

    final number = contact != null ? _pickNumber(contact) : null;

    if (contact != null && number != null) {
      // Doğrudan arama YOK — önce onay iste (yanlış kişiyi önler).
      _pendingName = contact.displayName;
      _pendingNumber = number;
      if (mounted) {
        setState(() {
          _status = _Status.confirming;
          _hint = '${contact!.displayName}\nAramak için dokunun · iptal için bekleyin';
        });
      }
      await _speak('${contact.displayName} bulundu. '
          'Aramak için tekrar dokunun, iptal için bekleyin.');
      // Kullanıcı anons sırasında onayladıysa/iptal olduysa pencere açma.
      if (!mounted || _status != _Status.confirming) return;
      _confirmTimer?.cancel();
      _confirmTimer = Timer(_confirmWindow, _cancelConfirm);
    } else if (contact != null) {
      // Kişi var ama numara yok
      _setHint('${contact.displayName} için numara yok.');
      await _speak('${contact.displayName} için telefon numarası bulunamadı.');
      _reset();
    } else {
      _setHint('"$cleaned" rehberde bulunamadı.');
      await _speak('$cleaned rehberde bulunamadı.');
      _reset();
    }
  }

  /// Onay penceresinde dokunulunca aramayı başlatır.
  Future<void> _confirmCall() async {
    _confirmTimer?.cancel();
    final number = _pendingNumber;
    final name = _pendingName ?? 'Kişi';
    _pendingNumber = null;
    _pendingName = null;
    if (number == null) {
      _reset();
      return;
    }
    // Durumu await'ten ÖNCE senkron değiştir → confirming'den çıkar,
    // _findAndCall'ın iptal zamanlayıcısını başlatma yarışını kapatır.
    if (mounted) {
      setState(() {
        _status = _Status.processing;
        _hint = '$name aranıyor...';
      });
    }
    await _speak('$name aranıyor.');
    await _placeCall(number);
    _reset();
  }

  /// Onay penceresi süresi dolunca aramayı iptal eder.
  void _cancelConfirm() {
    _confirmTimer?.cancel();
    _pendingName = null;
    _pendingNumber = null;
    if (!mounted) return;
    setState(() {
      _status = _Status.idle;
      _hint = 'Arama iptal edildi. Tekrar denemek için dokunun.';
    });
    _speak('Arama iptal edildi.');
  }

  /// Numara seç: mobil varsa onu, yoksa ilk numarayı (boşluklar temizlenir).
  String? _pickNumber(Contact c) {
    if (c.phones.isEmpty) return null;
    final mobiles = c.phones.where((p) => p.label == PhoneLabel.mobile);
    final chosen = mobiles.isNotEmpty ? mobiles.first : c.phones.first;
    final n = chosen.number.replaceAll(RegExp(r'\s'), '');
    return n.isEmpty ? null : n;
  }

  /// CALL_PHONE izni varsa doğrudan ara (ACTION_CALL), yoksa çeviriciyi aç.
  Future<void> _placeCall(String number) async {
    final callPermission = await Permission.phone.status;
    if (callPermission.isGranted) {
      final intent = AndroidIntent(
        action: 'android.intent.action.CALL',
        data: 'tel:$number',
      );
      await intent.launch();
    } else {
      final uri = Uri(scheme: 'tel', path: number);
      if (await canLaunchUrl(uri)) await launchUrl(uri);
    }
  }

  void _reset() {
    if (mounted) {
      setState(() {
        _status = _Status.idle;
        _hint = 'Aramak istediğiniz kişinin adını söyleyin';
      });
    }
  }

  void _setHint(String text) {
    if (mounted) setState(() => _hint = text);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Sesli arama ekranı. Dokunarak kişi arayabilirsiniz. Aşağı kaydırarak geri dön.',
      child: GestureDetector(
        onTap: _onTap,
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 300) {
            heavyVibrate();
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: AppBackground(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    const SizedBox(height: 24),
                    Semantics(
                      label: 'Sesli Arama',
                      child: const Text(
                        'Sesli Arama',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 36,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: GlassCard(
                          glow: _status == _Status.listening ||
                              _status == _Status.confirming,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 28, vertical: 44),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Semantics(
                                label: _hint,
                                child: _MicOrb(status: _status, pulse: _pulseAnim),
                              ),
                              const SizedBox(height: 36),
                              Semantics(
                                label: _hint,
                                child: Text(
                                  _hint,
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 17,
                                    height: 1.6,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 18, top: 8),
                      child: GlassCard(
                        radius: 20,
                        blur: 14,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 11),
                        child: Text(
                          'Dokun: dinle   ·   ↓ kaydır: geri',
                          style: TextStyle(
                            color: Colors.white.withAlpha(150),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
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

/// Gradyanlı, ışıltılı mikrofon orb'u — sesli arama durumunu gösterir.
class _MicOrb extends StatelessWidget {
  const _MicOrb({required this.status, required this.pulse});
  final _Status status;
  final Animation<double> pulse;

  @override
  Widget build(BuildContext context) {
    final active =
        status == _Status.listening || status == _Status.confirming;
    final orb = Container(
      width: 132,
      height: 132,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: status == _Status.confirming
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF22C55E), Color(0xFF15803D)], // yeşil = ara
              )
            : AppGradients.accent,
        boxShadow: [
          BoxShadow(
            color: (status == _Status.confirming
                    ? AppColors.success
                    : AppColors.accent)
                .withAlpha(active ? 165 : 95),
            blurRadius: active ? 50 : 32,
            spreadRadius: active ? 5 : 0,
          ),
        ],
      ),
      child: Center(
        child: switch (status) {
          _Status.idle =>
            const Icon(Icons.contact_phone_rounded, color: Colors.white, size: 60),
          _Status.listening =>
            const Icon(Icons.mic_rounded, color: Colors.white, size: 62),
          _Status.confirming =>
            const Icon(Icons.call_rounded, color: Colors.white, size: 60),
          _Status.processing => const SizedBox(
              width: 46,
              height: 46,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 3,
              ),
            ),
        },
      ),
    );
    return ScaleTransition(scale: pulse, child: orb);
  }
}
