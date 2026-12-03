import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'local_detection_service.dart';
import '../../services/openai_service.dart';

/// Tek paylaşılan kamera + sahne analizi servisi.
///
/// Hem Ana ekran (önizleme + analiz) hem Navigasyon (analiz) bunu kullanır.
/// Android'de kamera aynı anda yalnızca tek controller'a açılabildiği için
/// (iki ayrı controller çakışır) tek bir paylaşılan controller tutulur.
/// Ana ekran kamerayı açtığından, Navigasyon onun üstündeyken bile aynı açık
/// kameradan kare yakalanabilir.
class SceneService {
  SceneService._();
  static final SceneService instance = SceneService._();

  CameraController? _controller;
  CameraController? get controller => _controller;
  bool get isReady => _controller?.value.isInitialized ?? false;

  /// Kamerayı başlatır (zaten hazırsa hiçbir şey yapmaz).
  Future<void> init() async {
    if (isReady) return;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) return;
      final c = CameraController(
        cams.first,
        // Orta çözünürlük yeterli: Vision API detail:high zaten 512px'lik
        // karelere böler. Daha küçük görüntü = daha hızlı yükleme.
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await c.initialize();
      _controller = c;
    } catch (_) {
      _controller = null;
    }
  }

  /// Kamerayı serbest bırakır (arka plana geçişte).
  Future<void> disposeCamera() async {
    final c = _controller;
    _controller = null;
    await c?.dispose();
  }

  /// Bir kare yakalar → GPT-4o-mini Vision ile analiz → Türkçe tarif döndürür.
  Future<String> analyze() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return 'Kamera hazır değil.';
    }
    try {
      final xfile = await c.takePicture();
      final bytes = await xfile.readAsBytes();
      final b64 = base64Encode(bytes);
      return await OpenAIService.instance.analyzeScene(b64);
    } catch (_) {
      return 'Sahne analizi yapılamadı, lütfen tekrar deneyin.';
    }
  }

  /// Bir kare yakalar → cihaz-içi YOLOv8/TFLite modeliyle hızlı nesne taraması.
  Future<String> analyzeLocal() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return 'Kamera hazır değil.';
    }
    try {
      final xfile = await c.takePicture();
      final bytes = await xfile.readAsBytes();
      final result = await LocalDetectionService.instance.detectBytes(bytes);
      return LocalDetectionService.instance.describe(result);
    } catch (_) {
      return 'Yerel modelle tarama yapılamadı, lütfen tekrar deneyin.';
    }
  }

  /// Bir kare yakalar → İNTERNET VARSA Vision API, yoksa cihaz-içi ML Kit ile
  /// metni okur. Online olup API başarısız olursa da ML Kit'e düşer.
  Future<String> readText() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return 'Kamera hazır değil.';
    }
    try {
      final xfile = await c.takePicture();
      String? apiText;
      if (await _isOnline()) {
        final bytes = await xfile.readAsBytes();
        apiText = await OpenAIService.instance.readText(base64Encode(bytes));
      }
      // Online + başarılı → API metni; aksi halde (offline/null) → ML Kit
      return apiText ?? await _readWithMlKit(xfile.path);
    } catch (_) {
      return 'Yazı okunamadı, lütfen tekrar deneyin.';
    }
  }

  /// Cihazda aktif bir ağ bağlantısı var mı? (gerçek erişim değil; API hatası
  /// olursa zaten ML Kit'e düşülür.)
  Future<bool> _isOnline() async {
    try {
      final r = await Connectivity().checkConnectivity();
      return r.any((e) => e != ConnectivityResult.none);
    } catch (_) {
      return true; // emin değilsek API'yi denemek mantıklı
    }
  }

  /// Cihaz-içi (offline) OCR — Google ML Kit (Latin alfabesi, Türkçe uyumlu).
  Future<String> _readWithMlKit(String path) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result = await recognizer.processImage(
        InputImage.fromFilePath(path),
      );
      final text = result.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      return text.isEmpty ? 'Yazı bulunamadı.' : text;
    } catch (_) {
      return 'Yazı okunamadı.';
    } finally {
      await recognizer.close();
    }
  }
}
