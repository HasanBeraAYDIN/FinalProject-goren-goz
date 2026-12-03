import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

class LocalDetection {
  const LocalDetection({
    required this.label,
    required this.trLabel,
    required this.score,
    required this.xCenter,
    required this.yCenter,
    required this.width,
    required this.height,
  });

  final String label;
  final String trLabel;
  final double score;
  final double xCenter;
  final double yCenter;
  final double width;
  final double height;

  double get area => width * height;
  double get left => xCenter - width / 2;
  double get top => yCenter - height / 2;
  double get right => xCenter + width / 2;
  double get bottom => yCenter + height / 2;
}

class LocalDetectionResult {
  const LocalDetectionResult({
    required this.detections,
    required this.elapsedMs,
  });

  final List<LocalDetection> detections;
  final int elapsedMs;
}

class LocalDetectionService {
  LocalDetectionService._();
  static final LocalDetectionService instance = LocalDetectionService._();

  static const _modelPath = 'assets/models/goren_goz.tflite';
  static const _labelsPath = 'assets/models/labels.txt';
  static const _inputSize = 640;
  static const _channels = 36;
  static const _candidateCount = 8400;
  static const _scoreThreshold = 0.35;
  static const _iouThreshold = 0.45;
  static const _maxDetections = 8;

  Interpreter? _interpreter;
  List<String> _labels = const [];
  int? _lastInferenceMs;

  bool get isReady => _interpreter != null;
  int? get lastInferenceMs => _lastInferenceMs;
  int get classCount => _labels.length;

  Future<void> init() async {
    if (_interpreter != null) return;
    final options = InterpreterOptions()..threads = 2;
    _interpreter = await Interpreter.fromAsset(_modelPath, options: options);
    final rawLabels = await rootBundle.loadString(_labelsPath);
    _labels = rawLabels
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }

  Future<LocalDetectionResult> detectBytes(Uint8List bytes) async {
    await init();
    final interpreter = _interpreter;
    if (interpreter == null) {
      return const LocalDetectionResult(detections: [], elapsedMs: 0);
    }

    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return const LocalDetectionResult(detections: [], elapsedMs: 0);
    }

    final oriented = img.bakeOrientation(decoded);
    final resized = img.copyResize(
      oriented,
      width: _inputSize,
      height: _inputSize,
      interpolation: img.Interpolation.linear,
    );
    final input = _imageToInput(resized);
    final output = Float32List(_channels * _candidateCount);

    final sw = Stopwatch()..start();
    interpreter.run(input.buffer, output.buffer);
    sw.stop();
    _lastInferenceMs = sw.elapsedMilliseconds;

    final detections = _parseOutput(output);
    return LocalDetectionResult(
      detections: detections,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  String describe(LocalDetectionResult result) {
    if (result.detections.isEmpty) {
      return 'Yakında belirgin bir nesne yok.';
    }

    final sorted = [...result.detections]..sort(_compareForSpeech);
    final parts = sorted.take(5).map((d) {
      final side = _sideText(d.xCenter);
      final distance = _distanceText(d.area);
      return '$side $distance ${d.trLabel} var.';
    });
    return parts.join(' ');
  }

  Float32List _imageToInput(img.Image image) {
    final input = Float32List(_inputSize * _inputSize * 3);
    var i = 0;
    for (var y = 0; y < _inputSize; y++) {
      for (var x = 0; x < _inputSize; x++) {
        final p = image.getPixel(x, y);
        input[i++] = p.r / 255.0;
        input[i++] = p.g / 255.0;
        input[i++] = p.b / 255.0;
      }
    }
    return input;
  }

  List<LocalDetection> _parseOutput(Float32List output) {
    final candidates = <LocalDetection>[];
    final classCount = math.min(_labels.length, _channels - 4);

    for (var i = 0; i < _candidateCount; i++) {
      var bestClass = -1;
      var bestScore = 0.0;
      for (var c = 0; c < classCount; c++) {
        final score = output[(c + 4) * _candidateCount + i];
        if (score > bestScore) {
          bestScore = score;
          bestClass = c;
        }
      }
      if (bestClass < 0 || bestScore < _scoreThreshold) continue;

      final rawX = output[i];
      final rawY = output[_candidateCount + i];
      final rawW = output[2 * _candidateCount + i];
      final rawH = output[3 * _candidateCount + i];
      final x = _normalizeCoord(rawX);
      final y = _normalizeCoord(rawY);
      final w = _normalizeCoord(rawW).clamp(0.0, 1.0);
      final h = _normalizeCoord(rawH).clamp(0.0, 1.0);
      if (w <= 0 || h <= 0) continue;

      final label = _labels[bestClass];
      candidates.add(
        LocalDetection(
          label: label,
          trLabel: _trLabel(label),
          score: bestScore,
          xCenter: x.clamp(0.0, 1.0),
          yCenter: y.clamp(0.0, 1.0),
          width: w,
          height: h,
        ),
      );
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));
    final selected = <LocalDetection>[];
    for (final candidate in candidates) {
      final overlaps = selected.any(
        (d) => d.label == candidate.label && _iou(d, candidate) > _iouThreshold,
      );
      if (!overlaps) selected.add(candidate);
      if (selected.length >= _maxDetections) break;
    }
    return selected;
  }

  double _normalizeCoord(double value) {
    if (value <= 1.5) return value;
    return value / _inputSize;
  }

  int _compareForSpeech(LocalDetection a, LocalDetection b) {
    final priority = _priority(a.label).compareTo(_priority(b.label));
    if (priority != 0) return priority;
    return b.score.compareTo(a.score);
  }

  int _priority(String label) {
    const priorities = {
      'car': 0,
      'bus': 0,
      'motorcycle': 0,
      'bicycle': 0,
      'traffic_light': 1,
      'crosswalk': 1,
      'stop_sign': 1,
      'stairs': 1,
      'ramp': 1,
      'door': 2,
      'elevator': 2,
      'pole': 2,
      'traffic_cone': 2,
      'person': 3,
      'wheelchair': 3,
    };
    return priorities[label] ?? 5;
  }

  String _sideText(double x) {
    if (x < 0.33) return 'Solda';
    if (x > 0.66) return 'Sağda';
    return 'Önde';
  }

  String _distanceText(double area) {
    if (area > 0.18) return 'yakında';
    if (area < 0.045) return 'uzakta';
    return 'orta mesafede';
  }

  String _trLabel(String label) {
    const labels = {
      'person': 'insan',
      'car': 'araba',
      'bus': 'otobüs',
      'bicycle': 'bisiklet',
      'motorcycle': 'motosiklet',
      'traffic_light': 'trafik ışığı',
      'crosswalk': 'yaya geçidi',
      'stop_sign': 'dur tabelası',
      'stairs': 'merdiven',
      'door': 'kapı',
      'elevator': 'asansör',
      'pole': 'direk',
      'trash_bin': 'çöp kutusu',
      'bench': 'bank',
      'tree': 'ağaç',
      'chair': 'sandalye',
      'table': 'masa',
      'sofa': 'koltuk',
      'bed': 'yatak',
      'bottle': 'şişe',
      'backpack': 'sırt çantası',
      'umbrella': 'şemsiye',
      'dog': 'köpek',
      'wheelchair': 'tekerlekli sandalye',
      'fire_hydrant': 'yangın musluğu',
      'traffic_cone': 'trafik konisi',
      'trolley': 'alışveriş arabası',
      'atm': 'ATM',
      'laptop': 'laptop',
      'computer_monitor': 'bilgisayar ekranı',
      'cat': 'kedi',
      'ramp': 'rampa',
    };
    return labels[label] ?? label;
  }

  double _iou(LocalDetection a, LocalDetection b) {
    final left = math.max(a.left, b.left);
    final top = math.max(a.top, b.top);
    final right = math.min(a.right, b.right);
    final bottom = math.min(a.bottom, b.bottom);
    final intersectionW = math.max(0.0, right - left);
    final intersectionH = math.max(0.0, bottom - top);
    final intersection = intersectionW * intersectionH;
    final union = a.area + b.area - intersection;
    return union <= 0 ? 0 : intersection / union;
  }
}
