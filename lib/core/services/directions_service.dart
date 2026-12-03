import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

/// Rotanın tek bir adımı (manevra). Google Directions `steps[]` öğesine karşılık gelir.
class RouteStep {
  final int distanceMeters; // bu adımın uzunluğu
  final String maneuver; // ham google manevra kodu (turn-left, straight...)
  final String instruction; // HTML'den temizlenmiş düz metin
  final double startLat; // adımın başladığı nokta
  final double startLng;
  final double endLat; // adımın bittiği (dönüşün yapılacağı) nokta
  final double endLng;

  const RouteStep({
    required this.distanceMeters,
    required this.maneuver,
    required this.instruction,
    required this.startLat,
    required this.startLng,
    required this.endLat,
    required this.endLng,
  });

  /// Ham google manevrasını sesli komut için Türkçe fiile çevirir.
  String get turkishCommand {
    switch (maneuver) {
      case 'turn-left':
        return 'sola dönün';
      case 'turn-right':
        return 'sağa dönün';
      case 'turn-slight-left':
      case 'ramp-left':
      case 'fork-left':
        return 'hafif sola dönün';
      case 'turn-slight-right':
      case 'ramp-right':
      case 'fork-right':
        return 'hafif sağa dönün';
      case 'turn-sharp-left':
        return 'keskin sola dönün';
      case 'turn-sharp-right':
        return 'keskin sağa dönün';
      case 'uturn-left':
      case 'uturn-right':
        return 'geri dönün';
      case 'merge':
      case 'straight':
      default:
        return 'düz devam edin';
    }
  }
}

/// Google Directions API istemcisi. Yalnızca yürüyüş (walking) rotaları üretir.
class DirectionsService {
  DirectionsService._();
  static final DirectionsService instance = DirectionsService._();

  static const String _base =
      'https://maps.googleapis.com/maps/api/directions/json';

  String get _key => dotenv.env['GOOGLE_MAPS_API_KEY'] ?? '';

  /// Mevcut konumdan sesle girilen [destination] adresine yürüyüş rotası çıkarır.
  /// Hata durumunda anlamlı bir mesajla [Exception] fırlatır; çağıran yakalar.
  Future<List<RouteStep>> fetchRoute(Position origin, String destination) async {
    final uri = Uri.parse(_base).replace(queryParameters: {
      'origin': '${origin.latitude},${origin.longitude}',
      'destination': destination,
      'mode': 'walking',
      'language': 'tr',
      'key': _key,
    });

    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        throw Exception('Rota servisi yanıt vermedi. (HTTP ${res.statusCode})');
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final status = data['status'] as String? ?? 'UNKNOWN';
      debugPrint('[Directions] HTTP ${res.statusCode} status=$status '
          'key=${_key.isEmpty ? "BOŞ" : "${_key.substring(0, 6)}…"} '
          'err=${data['error_message'] ?? "-"}');
      if (status != 'OK') {
        if (status == 'ZERO_RESULTS') {
          throw Exception('Bu hedefe uygun bir yürüyüş rotası bulunamadı.');
        }
        throw Exception('Rota alınamadı. ($status)');
      }

      final steps = (data['routes'][0]['legs'][0]['steps'] as List)
          .map((s) => _parseStep(s as Map<String, dynamic>))
          .toList();
      return steps;
    } on SocketException {
      throw Exception('İnternet bağlantısı yok. Rota alınamadı.');
    }
  }

  RouteStep _parseStep(Map<String, dynamic> s) {
    final start = s['start_location'] as Map<String, dynamic>;
    final end = s['end_location'] as Map<String, dynamic>;
    final rawHtml = (s['html_instructions'] as String?) ?? '';
    return RouteStep(
      distanceMeters: (s['distance']?['value'] as num?)?.toInt() ?? 0,
      maneuver: (s['maneuver'] as String?) ?? 'straight',
      instruction: rawHtml.replaceAll(RegExp(r'<[^>]*>'), ' ').trim(),
      startLat: (start['lat'] as num).toDouble(),
      startLng: (start['lng'] as num).toDouble(),
      endLat: (end['lat'] as num).toDouble(),
      endLng: (end['lng'] as num).toDouble(),
    );
  }
}
