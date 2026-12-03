import 'package:vibration/vibration.dart';

/// Sistem ayarından bağımsız güçlü titreşim.
/// [duration] milisaniye cinsinden.
Future<void> heavyVibrate({int duration = 80}) async {
  if (await Vibration.hasVibrator()) {
    Vibration.vibrate(duration: duration, amplitude: 255);
  }
}
