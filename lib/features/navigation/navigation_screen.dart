import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/haptics.dart';
import '../../core/services/directions_service.dart';
import '../../core/services/scene_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/voice_guide.dart';
import '../../widgets/glass_card.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Navigasyon ekranının durum makinesi.
enum NavStatus { idle, listening, routing, navigating }

/// Google Haritalar gece modu stili (jüri için görsel).
const String _nightMapStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#1a1430"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#1a1430"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#9aa0b5"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#b794ff"}]},
  {"featureType":"poi","elementType":"labels.text.fill","stylers":[{"color":"#8b8fa8"}]},
  {"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#1f2a3f"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#2a2440"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#161126"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#9aa0b5"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#3a2f5c"}]},
  {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#1a1430"}]},
  {"featureType":"transit","elementType":"geometry","stylers":[{"color":"#2a2440"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0d0b1f"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#515c6d"}]}
]
''';

class NavigationScreen extends StatefulWidget {
  const NavigationScreen({super.key});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  final FlutterTts _tts = FlutterTts(); // arama sayfasıyla aynı cihaz sesi
  final SpeechToText _speech = SpeechToText();
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<CompassEvent>? _compassSub;
  GoogleMapController? _mapController; // jüri için görsel gece modu harita

  Position? _position;
  double? _heading;
  String? _address;
  bool _speechAvailable = false;

  // ── Turn-by-turn durumu ──────────────────────────────────────────
  NavStatus _status = NavStatus.idle;
  List<RouteStep> _routeSteps = [];
  int _currentStepIndex = 0;
  String _destination = '';
  String _nextInstruction = ''; // sıradaki manevra (ekran + tekrar)
  double? _distanceToNext; // sıradaki dönüşe kalan mesafe (m)
  double? _minDistToTurn; // bu adımda dönüş noktasına en yakın okunan mesafe
  String _lastWords = ''; // dinleme sırasında biriken son tanıma metni
  bool _resultHandled = false; // her dinleme oturumunda hedefi tek kez işle

  /// Mevcut adım için zaten seslendirilmiş mesafe eşikleri (tekrarı önler).
  final Set<int> _announced = {};
  static const List<int> _thresholds = [100, 50, 10];

  // ── Rotadan sapma (off-route) tespiti ────────────────────────────
  int _offRouteCount = 0; // ardışık sapma okuması (gürültü filtresi)
  bool _recalculating = false; // yeniden hesaplama sürerken tekrarı önle
  static const double _offRouteMeters = 45; // bu mesafeden uzaksa sapma sayılır
  static const int _offRouteConfirm = 2; // kaç ardışık okumada tetiklensin

  // ── TTS kuyruğu (sıralı, üst üste binmeyi önler) ─────────────────
  final List<_Utterance> _speechQueue = [];
  bool _isSpeaking = false;

  // ── Sahne analizi (yukarı kaydır) ────────────────────────────────
  bool _analyzingScene = false;
  String? _sceneText; // geçici görsel kart için (null = gizli)
  Timer? _sceneHideTimer;

  static const _directions = [
    'Kuzey', 'Kuzeydoğu', 'Doğu', 'Güneydoğu',
    'Güney', 'Güneybatı', 'Batı', 'Kuzeybatı',
  ];

  @override
  void initState() {
    super.initState();
    _initSpeech();
    _initTts();
    _initLocation();
    _startCompass();
  }

  Future<void> _initTts() async {
    // Cihazın yerel TTS motoru — arama ekranıyla aynı ses, offline çalışır.
    await _tts.setLanguage('tr-TR');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.awaitSpeakCompletion(true); // speak() bitişini bekler
    // İlk girişte kısa sesli tanıtım (oturumda bir kez)
    if (VoiceGuide.shouldSpeak('navigation')) {
      _enqueue('Navigasyon ekranı. Hedef için ekrana çift dokunun. '
          'Tek dokunuş anlık durumu söyler. '
          'Çevreyi analiz etmek için yukarı, geri dönmek için aşağı kaydırın.');
    }
  }

  Future<void> _initSpeech() async {
    _speechAvailable = await _speech.initialize(
      onError: (_) {
        if (mounted && _status == NavStatus.listening) {
          setState(() => _status = NavStatus.idle);
          _enqueue('Sizi duyamadım, tekrar deneyin.');
        }
      },
      onStatus: (s) {
        // Dinleme bittiğinde (done/notListening) son tanınan metni işle.
        if ((s == 'done' || s == 'notListening') &&
            _status == NavStatus.listening &&
            mounted) {
          if (_lastWords.trim().isNotEmpty) {
            _onDestinationHeard(_lastWords.trim());
          } else {
            setState(() => _status = NavStatus.idle);
            _enqueue('Sizi duyamadım, tekrar deneyin.');
          }
        }
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _initLocation() async {
    // 1) Servis + izin kontrolü
    final serviceOn = await Geolocator.isLocationServiceEnabled();
    if (!serviceOn && mounted) {
      setState(() => _address = 'Konum servisi kapalı');
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    final allowed = perm == LocationPermission.always ||
        perm == LocationPermission.whileInUse;

    // 2) HIZLI ilk konum: önce bilinen son konum (anında), sonra taze fix.
    //    Böylece ekran "Konum bekleniyor" ile takılmaz.
    if (allowed) {
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null && mounted && _position == null) {
          setState(() => _position = last);
          _reverseGeocode(last);
        }
      } catch (_) {}
      try {
        final quick = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high),
        ).timeout(const Duration(seconds: 6));
        if (mounted) setState(() => _position = quick);
        _reverseGeocode(quick);
      } catch (_) {}
    }

    // 3) Sürekli akış (yüksek hassasiyet, 5 m filtre)
    const settings = LocationSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 5,
    );
    _positionSub = Geolocator.getPositionStream(locationSettings: settings)
        .handleError((_) {
      if (mounted) setState(() => _address = 'Konum servisi kapalı');
    }).listen(_onPosition);
  }

  void _startCompass() {
    _compassSub = FlutterCompass.events?.listen((event) {
      if (event.heading != null && mounted) {
        setState(() => _heading = event.heading);
      }
    });
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _compassSub?.cancel();
    _sceneHideTimer?.cancel();
    _mapController?.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  // ── Konum akışı + canlı takip ────────────────────────────────────
  void _onPosition(Position pos) {
    if (mounted) setState(() => _position = pos);
    // Haritayı kullanıcıyla birlikte kaydır (görsel)
    _mapController?.animateCamera(
      CameraUpdate.newLatLng(LatLng(pos.latitude, pos.longitude)),
    );

    if (_status != NavStatus.navigating) {
      _reverseGeocode(pos); // idle ekranı için adres
      return;
    }
    if (_currentStepIndex >= _routeSteps.length) return;

    // Mevcut adım boyunca ilerliyoruz; takip edilen nokta bu adımın SONU
    // (= bir sonraki dönüşün yapılacağı kavşak).
    final step = _routeSteps[_currentStepIndex];
    final dist = Geolocator.distanceBetween(
      pos.latitude,
      pos.longitude,
      step.endLat,
      step.endLng,
    );
    if (mounted) setState(() => _distanceToNext = dist);

    // ── Rotadan sapma kontrolü ──
    // Konumun, mevcut adımın çizgisine (başlangıç→bitiş) dik mesafesi
    // eşiği aşarsa ve birkaç ardışık okumada doğrulanırsa rota yenilenir.
    final offDist = _pointToSegmentMeters(
      pos.latitude, pos.longitude,
      step.startLat, step.startLng,
      step.endLat, step.endLng,
    );
    if (offDist > _offRouteMeters) {
      _offRouteCount++;
      if (_offRouteCount >= _offRouteConfirm && !_recalculating) {
        _recalculateRoute(pos);
        return;
      }
    } else {
      _offRouteCount = 0;
    }

    // Bu kavşakta yapılacak manevra, BİR SONRAKİ adımın manevrasıdır.
    final isFinalLeg = _currentStepIndex + 1 >= _routeSteps.length;
    final cmd = _commandForLeg(_currentStepIndex);

    // 100 / 50 / 10 m eşiklerinde tek seferlik sesli komut.
    // Adım uzunluğundan büyük eşikleri atla; yoksa 30 m'lik adımda
    // "100 metre sonra" gibi yanlış mesafe söylenir.
    for (final t in _thresholds) {
      if (t < step.distanceMeters && dist <= t && !_announced.contains(t)) {
        _announced.add(t);
        heavyVibrate();
        _enqueue(isFinalLeg
            ? '$t metre sonra hedefinize ulaşacaksınız.'
            : '$t metre sonra $cmd.');
        break;
      }
    }

    // Kavşağa varış: ya çok yaklaşıldı (≤8 m) ya da en yakın noktadan
    // belirgin uzaklaşıldı (≤25 m'ye girip 12 m uzaklaşma = dönüşü geçtin).
    // Bu ikincisi, kaldırım/GPS sapmasında dönüşün kaçmasını önler.
    _minDistToTurn =
        _minDistToTurn == null ? dist : math.min(_minDistToTurn!, dist);
    final reached = dist <= 8;
    final passed = _minDistToTurn! <= 25 && dist > _minDistToTurn! + 12;

    if (reached || passed) {
      if (isFinalLeg) {
        setState(() {
          _currentStepIndex = _routeSteps.length;
          _status = NavStatus.idle;
          _nextInstruction = '';
          _distanceToNext = null;
          _minDistToTurn = null;
        });
        heavyVibrate();
        _enqueue('Hedefinize ulaştınız.');
      } else {
        final next = _currentStepIndex + 1;
        final newStep = _routeSteps[next];
        final justNow = newStep.turkishCommand; // bu noktadaki manevra
        setState(() {
          _currentStepIndex = next;
          _announced.clear();
          _minDistToTurn = null;
          _nextInstruction = _commandForLeg(next);
        });
        heavyVibrate();
        // Manevra zaten yönü belirtir (ör. "sola dönün"); mesafeyi ekle.
        final isLastLeg = next + 1 >= _routeSteps.length;
        _enqueue('Şimdi $justNow. ${_distanceText(newStep.distanceMeters)} '
            '${isLastLeg ? "sonra hedefinize ulaşacaksınız" : "ilerleyin"}.');
      }
    }
  }

  /// [idx] numaralı adım boyunca ilerlerken, adımın sonundaki kavşakta
  /// yapılacak manevranın Türkçe komutu (= bir sonraki adımın manevrası).
  String _commandForLeg(int idx) {
    final turnIdx = idx + 1;
    if (turnIdx >= _routeSteps.length) return 'hedefe varış';
    return _routeSteps[turnIdx].turkishCommand;
  }

  /// Sesli okuma için mesafe metni. <1 km → "X metre";
  /// ≥1 km → "X kilometre [Y metre]" (uzun sayıları okunaklı kılar).
  /// Örn. 1.098.176 m → "1098 kilometre" (eskiden "bir milyon..." okunuyordu).
  String _distanceText(num meters) {
    final m = meters.round();
    if (m < 1000) return '$m metre';
    final km = m ~/ 1000;
    final rem = m % 1000;
    if (km < 10 && rem >= 50) {
      final r = (rem / 50).round() * 50;
      if (r >= 1000) return '${km + 1} kilometre';
      return '$km kilometre $r metre';
    }
    return '$km kilometre';
  }

  /// Ekran etiketi için kısa mesafe: "850 m" / "1.5 km".
  String _distanceLabelShort(num meters) {
    final m = meters.round();
    if (m < 1000) return '$m m';
    final km = m / 1000;
    return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
  }

  /// Türkçe komut metninden uygun manevra ok ikonu.
  IconData _maneuverIcon(String cmd) {
    final c = cmd.toLowerCase();
    if (c.contains('hafif sol')) return Icons.turn_slight_left;
    if (c.contains('hafif sağ')) return Icons.turn_slight_right;
    if (c.contains('keskin sol')) return Icons.turn_sharp_left;
    if (c.contains('keskin sağ')) return Icons.turn_sharp_right;
    if (c.contains('geri')) return Icons.u_turn_left;
    if (c.contains('sol')) return Icons.turn_left;
    if (c.contains('sağ')) return Icons.turn_right;
    if (c.contains('düz')) return Icons.straight;
    if (c.contains('varış') || c.contains('hedef')) return Icons.flag_rounded;
    return Icons.navigation_rounded;
  }

  Future<void> _reverseGeocode(Position pos) async {
    try {
      final marks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
      if (marks.isEmpty || !mounted) return;
      final p = marks.first;
      final parts = [
        p.thoroughfare,
        p.subLocality,
        p.administrativeArea,
      ].whereType<String>().where((s) => s.isNotEmpty).toList();
      if (mounted) setState(() => _address = parts.join(', '));
    } catch (_) {}
  }

  String _toDirectionText(double deg) {
    final i = ((deg + 22.5) / 45).floor() % 8;
    return _directions[i];
  }

  /// [from] noktasından hedef koordinata gidilecek pusula yönü (Kuzey, Doğu...).
  String _bearingDir(Position from, double lat, double lng) {
    final b = Geolocator.bearingBetween(
        from.latitude, from.longitude, lat, lng);
    return _toDirectionText(b < 0 ? b + 360 : b);
  }

  /// Hedefin, kullanıcının BAKTIĞI yöne göre göreli açısı (-180..180).
  /// Pozitif = sağ, negatif = sol. Pusula yoksa null.
  double? _relativeAngle(Position from, double lat, double lng) {
    if (_heading == null) return null;
    final bearing =
        Geolocator.bearingBetween(from.latitude, from.longitude, lat, lng);
    final b = bearing < 0 ? bearing + 360 : bearing;
    return ((b - _heading!) + 540) % 360 - 180; // [-180, 180)
  }

  /// Yola çıkmak için EMIR kipinde göreli yön ("sağa dönün", "düz ilerleyin").
  /// Pusula yoksa mutlak yöne döner.
  String _relativeCommand(Position from, double lat, double lng) {
    final diff = _relativeAngle(from, lat, lng);
    if (diff == null) return '${_bearingDir(from, lat, lng)} yönüne dönün';
    final a = diff.abs();
    if (a <= 25) return 'düz ilerleyin';
    if (a >= 155) return 'geriye dönün';
    final right = diff > 0;
    if (a <= 70) return right ? 'hafif sağa dönün' : 'hafif sola dönün';
    if (a <= 110) return right ? 'sağa dönün' : 'sola dönün';
    return right ? 'sağ arkanıza dönün' : 'sol arkanıza dönün';
  }

  /// Hedefin konumunu kullanıcıya göre TARİF eder ("sağınızda", "tam önünüzde").
  /// Durum sorgusunda (tek dokunuş) yön bulmaya yardımcı olur.
  String _relativeDir(Position from, double lat, double lng) {
    final diff = _relativeAngle(from, lat, lng);
    if (diff == null) return '${_bearingDir(from, lat, lng)} yönünde';
    final a = diff.abs();
    if (a <= 25) return 'tam önünüzde';
    if (a >= 155) return 'tam arkanızda';
    final right = diff > 0;
    if (a <= 70) return right ? 'sağ çaprazınızda' : 'sol çaprazınızda';
    if (a <= 110) return right ? 'sağınızda' : 'solunuzda';
    return right ? 'sağ arkanızda' : 'sol arkanızda';
  }

  /// Bir noktanın, [a]→[b] doğru parçasına en kısa (dik) mesafesi (metre).
  /// Kısa mesafeler için düzlemsel (equirectangular) projeksiyon yeterli.
  double _pointToSegmentMeters(
    double plat, double plng,
    double alat, double alng,
    double blat, double blng,
  ) {
    final latRef = alat * math.pi / 180;
    double mx(double lng) => lng * 111320 * math.cos(latRef);
    double my(double lat) => lat * 110540;
    final ax = mx(alng), ay = my(alat);
    final bx = mx(blng), by = my(blat);
    final px = mx(plng), py = my(plat);
    final abx = bx - ax, aby = by - ay;
    final ab2 = abx * abx + aby * aby;
    var t = ab2 == 0 ? 0.0 : ((px - ax) * abx + (py - ay) * aby) / ab2;
    t = t.clamp(0.0, 1.0);
    final cx = ax + abx * t, cy = ay + aby * t;
    final dx = px - cx, dy = py - cy;
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Rotadan sapıldığında mevcut konumdan hedefe yeni rota çıkarır.
  Future<void> _recalculateRoute(Position pos) async {
    if (_recalculating) return;
    _recalculating = true;
    setState(() => _status = NavStatus.routing);
    heavyVibrate();
    _enqueue('Rotadan ayrıldınız, yeniden hesaplanıyor.');

    try {
      final steps =
          await DirectionsService.instance.fetchRoute(pos, _destination);
      if (!mounted) return;
      if (steps.isEmpty) {
        setState(() {
          _status = NavStatus.idle;
          _distanceToNext = null;
        });
        _enqueue('Hedefe ulaştınız.');
        return;
      }
      setState(() {
        _routeSteps = steps;
        _currentStepIndex = 0;
        _announced.clear();
        _offRouteCount = 0;
        _minDistToTurn = null;
        _distanceToNext = steps.first.distanceMeters.toDouble();
        _status = NavStatus.navigating;
        _nextInstruction = _commandForLeg(0);
      });
      final total = steps.fold<int>(0, (s, e) => s + e.distanceMeters);
      final relCmd = _relativeCommand(pos, steps.first.endLat, steps.first.endLng);
      _enqueue('Yeni rota hazır, toplam ${_distanceText(total)}. '
          '$relCmd ve ${_distanceText(steps.first.distanceMeters)} ilerleyin.');
    } catch (e) {
      debugPrint('[NAV] yeniden hesaplama hatası: $e');
      if (!mounted) return;
      // Yenileme başarısızsa eski rotaya dön, navigasyon kesilmesin.
      setState(() {
        _status = NavStatus.navigating;
        _offRouteCount = 0;
      });
      _enqueue('Yeniden hesaplanamadı. Mevcut rota sürüyor.');
    } finally {
      _recalculating = false;
    }
  }

  /// Stream fix vermediyse anlık konumu garanti altına alır.
  Future<Position?> _ensurePosition() async {
    if (_position != null) return _position;
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.best),
      ).timeout(const Duration(seconds: 8));
    } catch (_) {
      return null;
    }
  }

  // ── Jestler ──────────────────────────────────────────────────────
  // Tek dokunuş: anlık durumu seslendir.
  void _onTap() {
    heavyVibrate();
    if (_status == NavStatus.listening) {
      _speech.stop();
      setState(() => _status = NavStatus.idle);
      return;
    }
    _enqueue(_buildStatusSpeech());
  }

  // Çift dokunuş: sesle yeni hedef belirle.
  // Ağ anonsu YOK — titreşim "konuş" sinyalidir, mikrofon anında açılır.
  Future<void> _onDoubleTap() async {
    heavyVibrate();
    if (_status == NavStatus.routing || _status == NavStatus.listening) return;
    // Aktif rota varken çift dokunuş yanlışlıkla rotayı kaybetmesin.
    if (_status == NavStatus.navigating) {
      _enqueue('Yeni hedef için önce uzun basıp navigasyonu iptal edin.');
      return;
    }
    if (!_speechAvailable) {
      _enqueue('Ses tanıma bu cihazda kullanılamıyor.');
      return;
    }
    await _stopSpeaking(); // çalan/bekleyen anonsları kes
    _lastWords = '';
    _resultHandled = false;
    setState(() => _status = NavStatus.listening);

    await _speech.listen(
      onResult: (r) {
        // kısmi + final hepsini biriktir; ekranda canlı göster
        if (mounted) setState(() => _lastWords = r.recognizedWords);
        debugPrint('[STT] final=${r.finalResult} words="${r.recognizedWords}"');
        if (r.finalResult && _lastWords.trim().isNotEmpty) {
          _onDestinationHeard(_lastWords.trim());
        }
      },
      listenOptions: SpeechListenOptions(
        localeId: 'tr-TR',
        listenFor: const Duration(seconds: 12),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
      ),
    );
  }

  // Uzun basma: navigasyonu iptal et.
  void _onLongPress() {
    heavyVibrate();
    if (_status == NavStatus.navigating || _routeSteps.isNotEmpty) {
      setState(() {
        _status = NavStatus.idle;
        _routeSteps = [];
        _currentStepIndex = 0;
        _nextInstruction = '';
        _distanceToNext = null;
        _minDistToTurn = null;
        _offRouteCount = 0;
        _destination = '';
        _announced.clear();
      });
      _enqueue('Navigasyon iptal edildi.');
    }
  }

  Future<void> _onDestinationHeard(String destination) async {
    // onResult(final) ve onStatus(done) aynı anda gelebilir → tek seferlik işle.
    // Kilit + durum değişimi await'ten ÖNCE senkron yapılır (yarış kapanır).
    if (_resultHandled || _status != NavStatus.listening) return;
    _resultHandled = true;
    setState(() {
      _status = NavStatus.routing;
      _destination = destination;
    });
    debugPrint('[NAV] hedef alındı: "$destination" pos=$_position');
    await _speech.stop();
    _enqueue('$destination için rota hesaplanıyor.');

    final pos = await _ensurePosition();
    if (pos == null) {
      if (!mounted) return;
      setState(() => _status = NavStatus.idle);
      _enqueue('Konum alınamadı. Lütfen konum servisini açıp tekrar deneyin.');
      return;
    }

    try {
      final steps =
          await DirectionsService.instance.fetchRoute(pos, destination);
      if (!mounted) return;
      setState(() {
        _routeSteps = steps;
        _currentStepIndex = 0;
        _announced.clear();
        _offRouteCount = 0;
        _minDistToTurn = null;
        _distanceToNext =
            steps.isNotEmpty ? steps.first.distanceMeters.toDouble() : null;
        _status = NavStatus.navigating;
        _nextInstruction = steps.isNotEmpty ? _commandForLeg(0) : '';
      });
      heavyVibrate();
      if (steps.isEmpty) {
        _enqueue('Zaten hedeftesiniz.');
      } else {
        final first = steps.first;
        final total = steps.fold<int>(0, (s, e) => s + e.distanceMeters);
        final relCmd = _relativeCommand(pos, first.endLat, first.endLng);
        final tail = steps.length > 1
            ? ', sonra ${_commandForLeg(0)}'
            : ', sonra hedefinize ulaşacaksınız';
        _enqueue('Rota hazır, toplam ${_distanceText(total)}. '
            '$relCmd ve ${_distanceText(first.distanceMeters)} ilerleyin$tail.');
      }
    } catch (e) {
      debugPrint('[NAV] rota hatası: $e');
      if (!mounted) return;
      setState(() => _status = NavStatus.idle);
      _enqueue(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// Tek dokunuşta okunan anlık durum metni.
  String _buildStatusSpeech() {
    final dir = _heading != null ? _toDirectionText(_heading!) : 'bilinmiyor';

    if (_status == NavStatus.routing) {
      return 'Rota hesaplanıyor, lütfen bekleyin.';
    }

    if (_status == NavStatus.navigating && _routeSteps.isNotEmpty) {
      final remaining = _distanceToNext != null
          ? _distanceText(_distanceToNext!)
          : 'hesaplanıyor';
      var rel = '';
      final p = _position;
      if (p != null && _currentStepIndex < _routeSteps.length) {
        final s = _routeSteps[_currentStepIndex];
        rel = ' Dönüş noktası ${_relativeDir(p, s.endLat, s.endLng)}.';
      }
      return 'Hedef: $_destination. '
          'Sıradaki dönüş $_nextInstruction, $remaining sonra.$rel';
    }

    final loc = _address != null
        ? 'Konumunuz: $_address.'
        : _position != null
            ? 'Adres bilgisi alınıyor.'
            : 'Konum henüz alınamadı.';
    return 'Yönünüz $dir. $loc Hedef belirlemek için ekrana çift dokunun.';
  }

  // ── TTS kuyruğu: mesajları sırayla, bitişini bekleyerek çalar ─────
  // Döndürülen Future, o mesajın çalınması bitince tamamlanır. Böylece
  // çağıran (örn. çift dokunuş) anonsun bitişini güvenle bekleyebilir.
  Future<void> _enqueue(String text) {
    final c = Completer<void>();
    _speechQueue.add(_Utterance(text, c));
    _drainQueue();
    return c.future;
  }

  Future<void> _drainQueue() async {
    if (_isSpeaking) return;
    _isSpeaking = true;
    if (mounted) setState(() {});

    while (_speechQueue.isNotEmpty) {
      final u = _speechQueue.removeAt(0);
      // awaitSpeakCompletion(true) sayesinde speak() bitişe kadar bekler →
      // mesajlar sırayla çalar, biri diğerini KESMEZ.
      try {
        await _tts.speak(u.text);
      } catch (_) {}
      if (!u.completer.isCompleted) u.completer.complete();
    }

    _isSpeaking = false;
    if (mounted) setState(() {});
  }

  /// Çalan ve bekleyen tüm anonsları durdurur.
  Future<void> _stopSpeaking() async {
    _speechQueue.clear();
    await _tts.stop();
  }

  /// Yukarı kaydır → navigasyondan ÇIKMADAN sahne analizi.
  /// Paylaşılan kamera (SceneService) kullanılır; ses nav kuyruğundan geçer
  /// (navigasyon anonsuyla çakışmaz). Rota hiç kaybolmaz.
  Future<void> _analyzeScene() async {
    if (_analyzingScene || _status == NavStatus.listening) return;
    if (!SceneService.instance.isReady) {
      _enqueue('Kamera hazır değil.');
      return;
    }
    heavyVibrate();
    _sceneHideTimer?.cancel();
    setState(() {
      _analyzingScene = true;
      _sceneText = 'Sahne analiz ediliyor...';
    });
    _enqueue('Sahne analiz ediliyor.');

    final desc = await SceneService.instance.analyze();
    if (!mounted) return;
    setState(() {
      _analyzingScene = false;
      _sceneText = desc;
    });
    _enqueue(desc);
    // Görsel kartı birkaç saniye sonra gizle (ses zaten anlatıyor)
    _sceneHideTimer?.cancel();
    _sceneHideTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _sceneText = null);
    });
  }

  /// Jüri için görsel gece modu harita. `IgnorePointer` ile SALT-GÖRSEL:
  /// kullanıcının dokunuşları haritaya takılmaz, hepsi bizim jest katmanımıza gider.
  Widget _buildMap() {
    final pos = _position!;
    final here = LatLng(pos.latitude, pos.longitude);

    final markers = <Marker>{};
    final polylines = <Polyline>{};
    if (_routeSteps.isNotEmpty) {
      final pts = <LatLng>[
        LatLng(_routeSteps.first.startLat, _routeSteps.first.startLng),
        for (final s in _routeSteps) LatLng(s.endLat, s.endLng),
      ];
      polylines.add(Polyline(
        polylineId: const PolylineId('route'),
        points: pts,
        color: AppColors.accentBright,
        width: 6,
      ));
      markers.add(Marker(
        markerId: const MarkerId('dest'),
        position: pts.last,
        infoWindow: const InfoWindow(title: 'Hedef'),
        icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueViolet), // mor tema
      ));
    }

    return IgnorePointer(
      child: GoogleMap(
        initialCameraPosition: CameraPosition(target: here, zoom: 16.5),
        style: _nightMapStyle,
        myLocationEnabled: true,
        myLocationButtonEnabled: false,
        zoomControlsEnabled: false,
        compassEnabled: false,
        mapToolbarEnabled: false,
        scrollGesturesEnabled: false,
        zoomGesturesEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        markers: markers,
        polylines: polylines,
        onMapCreated: (c) => _mapController = c,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dir = _heading != null ? _toDirectionText(_heading!) : '---';
    final navigating = _status == NavStatus.navigating;

    final headline = switch (_status) {
      NavStatus.navigating =>
        _nextInstruction.isNotEmpty ? _nextInstruction.toUpperCase() : 'DEVAM EDİN',
      NavStatus.routing => 'Hazırlanıyor',
      NavStatus.listening => 'Dinliyorum',
      NavStatus.idle => dir,
    };

    IconData badgeIcon;
    var badgeBusy = false;
    switch (_status) {
      case NavStatus.navigating:
        badgeIcon = _maneuverIcon(_nextInstruction);
      case NavStatus.listening:
        badgeIcon = Icons.mic_rounded;
      case NavStatus.routing:
        badgeIcon = Icons.navigation_rounded;
        badgeBusy = true;
      case NavStatus.idle:
        badgeIcon = Icons.explore_rounded;
    }

    final subtitle = switch (_status) {
      NavStatus.navigating => 'Hedef: $_destination',
      NavStatus.listening =>
        _lastWords.isEmpty ? 'Sizi dinliyorum...' : '"$_lastWords"',
      NavStatus.routing =>
        _destination.isEmpty ? 'Rota hesaplanıyor' : 'Hedef: $_destination',
      NavStatus.idle => _address ??
          (_position != null ? 'Adres alınıyor...' : 'Konum bekleniyor...'),
    };

    // Her durumda ekranda görünen jest ipuçları (rota sürerken de gösterilir).
    final gestureHint = switch (_status) {
      NavStatus.navigating =>
        'Tek dokun: durum   ·   ↑ sahne   ·   uzun bas: iptal',
      NavStatus.idle =>
        'Çift dokun: hedef   ·   tek dokun: durum\n↑ sahne analizi   ·   ↓ geri',
      NavStatus.listening => 'Hedefi söyleyin...',
      NavStatus.routing => '',
    };

    return Semantics(
      label:
          'Navigasyon ekranı. Tek dokunuş anlık durum, çift dokunuş yeni hedef, '
          'uzun basma iptal, aşağı kaydırma geri dön.',
      child: GestureDetector(
        onTap: _onTap,
        onDoubleTap: _onDoubleTap,
        onLongPress: _onLongPress,
        onVerticalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v > 300) {
            heavyVibrate();
            Navigator.of(context).pop();
          } else if (v < -300) {
            _analyzeScene(); // yukarı kaydır → sahne analizi
          }
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [
              // Taban gradyan (harita yüklenene kadar / harita yoksa)
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: AppGradients.background),
                ),
              ),
              // Gece modu harita (konum geldiğinde) — jüri için görsel katman
              if (_position != null) Positioned.fill(child: _buildMap()),
              // Okunabilirlik filtresi (üst + alt koyu)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppColors.bg.withAlpha(190),
                          AppColors.bg.withAlpha(36),
                          AppColors.bg.withAlpha(235),
                        ],
                        stops: const [0.0, 0.42, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              // UI katmanı
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      // ── Üst şerit: pusula + konum servisi durumu ──
                      _TopBar(
                        direction: dir,
                        gpsOn: _position != null,
                        speaking: _isSpeaking,
                      ),
                      // ── Üst: kompakt manevra/durum şeridi (boşta gizli) ──
                      if (_status != NavStatus.idle) ...[
                        const SizedBox(height: 10),
                        GlassCard(
                          glow: navigating,
                          radius: 22,
                          blur: 18,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              // Manevra ikonu (küçük gradyan daire)
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: AppGradients.accent,
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.accent.withAlpha(120),
                                      blurRadius: 22,
                                      spreadRadius: -2,
                                    ),
                                  ],
                                ),
                                child: Center(
                                  child: badgeBusy
                                      ? const SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: CircularProgressIndicator(
                                            color: Colors.white,
                                            strokeWidth: 2.5,
                                          ),
                                        )
                                      : Icon(badgeIcon,
                                          color: Colors.white, size: 30),
                                ),
                              ),
                              const SizedBox(width: 14),
                              // Komut metni (taşmaya karşı FittedBox)
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (navigating)
                                      const Padding(
                                        padding: EdgeInsets.only(bottom: 2),
                                        child: Text(
                                          'SIRADAKİ',
                                          style: TextStyle(
                                            color: AppColors.textFaint,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 1.5,
                                          ),
                                        ),
                                      ),
                                    Semantics(
                                      label: navigating
                                          ? 'Komut: $headline'
                                          : headline,
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            headline,
                                            maxLines: 1,
                                            style: TextStyle(
                                              color: navigating
                                                  ? AppColors.accentBright
                                                  : AppColors.textPrimary,
                                              fontSize: 26,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.3,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // Kalan mesafe pili (yalnızca navigasyonda)
                              if (navigating && _distanceToNext != null) ...[
                                const SizedBox(width: 10),
                                Semantics(
                                  label:
                                      'Kalan ${_distanceToNext!.round()} metre',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 7),
                                    decoration: BoxDecoration(
                                      gradient: AppGradients.accent,
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      _distanceLabelShort(_distanceToNext!),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],

                      const Spacer(),

                      // ── Alt: kompakt bilgi şeridi ──
                      GlassCard(
                        radius: 20,
                        blur: 16,
                        padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Semantics(
                              label: subtitle,
                              child: Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 16,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            // Adım ilerleme (yalnızca navigasyonda)
                            if (navigating) ...[
                              const SizedBox(height: 12),
                              _StepProgress(
                                current: _currentStepIndex + 1,
                                total: _routeSteps.length,
                              ),
                            ],
                            // Jest ipuçları (rota sürerken de görünür)
                            if (gestureHint.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Divider(
                                height: 1,
                                thickness: 1,
                                color: Colors.white.withAlpha(22),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                gestureHint,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(150),
                                  fontSize: 12,
                                  height: 1.6,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ),

              // ── Sahne analizi geçici kartı (görsel; ses zaten anlatır) ──
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: _sceneText == null
                        ? const SizedBox.shrink()
                        : Center(
                            key: ValueKey(_sceneText),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 28),
                              child: GlassCard(
                                glow: true,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 22, vertical: 20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_analyzingScene)
                                          const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              color: AppColors.accentBright,
                                              strokeWidth: 2.5,
                                            ),
                                          )
                                        else
                                          const Icon(Icons.visibility_rounded,
                                              color: AppColors.accentBright,
                                              size: 22),
                                        const SizedBox(width: 10),
                                        const Text(
                                          'SAHNE',
                                          style: TextStyle(
                                            color: AppColors.accentBright,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 2,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      _sceneText!,
                                      textAlign: TextAlign.center,
                                      maxLines: 5,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppColors.textPrimary,
                                        fontSize: 18,
                                        height: 1.4,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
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
    );
  }
}

// ─── TTS kuyruğu öğesi ────────────────────────────────────────────────────────
class _Utterance {
  final String text;
  final Completer<void> completer;
  _Utterance(this.text, this.completer);
}

// ─── Adım ilerleme çubuğu ─────────────────────────────────────────────────────
class _StepProgress extends StatelessWidget {
  const _StepProgress({required this.current, required this.total});
  final int current;
  final int total;

  @override
  Widget build(BuildContext context) {
    final value = total > 0 ? (current / total).clamp(0.0, 1.0) : 0.0;
    return Semantics(
      label: 'Dönüş $current / $total',
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 6,
              width: double.infinity,
              color: Colors.white.withAlpha(30),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: value,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(gradient: AppGradients.accent),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Dönüş $current / $total',
            style: const TextStyle(
              color: AppColors.textFaint,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Üst durum şeridi ─────────────────────────────────────────────────────────
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.direction,
    required this.gpsOn,
    required this.speaking,
  });
  final String direction;
  final bool gpsOn;
  final bool speaking;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _Chip(
            icon: Icons.explore_rounded,
            label: direction,
            color: AppColors.accentBright,
          ),
          _Chip(
            icon: speaking
                ? Icons.volume_up_rounded
                : (gpsOn ? Icons.gps_fixed_rounded : Icons.gps_off_rounded),
            label: speaking ? 'Sesli' : (gpsOn ? 'GPS' : 'GPS yok'),
            color: speaking
                ? AppColors.accentBright
                : (gpsOn ? AppColors.success : AppColors.danger),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: 30,
      blur: 14,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 17),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

