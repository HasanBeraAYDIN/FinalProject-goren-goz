import 'dart:convert';
import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

class OpenAIService {
  OpenAIService._();
  static final OpenAIService instance = OpenAIService._();

  static const String _base = 'https://api.openai.com/v1';
  static const String _systemPrompt =
      'Sen görme engelli bireyler için tasarlanmış bir navigasyon asistanısın. '
      'Görseldeki nesneleri ve engelleri yalnızca konumlarıyla Türkçe olarak listele: '
      'sağda, solda, önde, arkada, yakında veya uzakta. '
      'Yorum, his veya değerlendirme yapma. Gereksiz sıfat kullanma. '
      'Her nesneyi tek cümleyle belirt. '
      'Örnek: "Önde kapı var. Sağda masa var. Solda sandalye var. Yerde halı var."';

  static const String _ocrPrompt =
      'Sen bir metin okuma asistanısın. Görseldeki tüm yazıları olduğu gibi, '
      'sırasıyla ve eksiksiz oku. Türkçe karakterleri koru. Yorum, açıklama '
      'veya başlık ekleme. Görselde okunaklı yazı yoksa yalnızca '
      '"Yazı bulunamadı." de.';

  String get _key => dotenv.env['OPENAI_API_KEY'] ?? '';

  Map<String, String> get _jsonHeaders => {
        'Authorization': 'Bearer $_key',
        'Content-Type': 'application/json',
      };

  /// GPT-4o-mini Vision: base64 görsel → Türkçe sahne tarifi
  Future<String> analyzeScene(String base64Image) async {
    try {
      final res = await http.post(
        Uri.parse('$_base/chat/completions'),
        headers: _jsonHeaders,
        body: jsonEncode({
          'model': 'gpt-4o-mini',
          'max_tokens': 300,
          'messages': [
            {'role': 'system', 'content': _systemPrompt},
            {
              'role': 'user',
              'content': [
                {
                  'type': 'image_url',
                  'image_url': {
                    'url': 'data:image/jpeg;base64,$base64Image',
                    'detail': 'high', // daha iyi nesne/engel tanıma
                  },
                },
              ],
            },
          ],
        }),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return data['choices'][0]['message']['content'] as String;
      }
      if (res.statusCode == 429) {
        return 'İstek limiti aşıldı. Lütfen birkaç saniye bekleyip tekrar deneyin.';
      }
      return 'Sahne analizi başarısız oldu. (HTTP ${res.statusCode})';
    } on SocketException {
      return 'İnternet bağlantısı yok. Sahne analizi yapılamadı.';
    } catch (e) {
      return 'Beklenmeyen hata: Sahne analizi yapılamadı.';
    }
  }

  /// GPT-4o-mini Vision OCR: base64 görsel → görseldeki metin.
  /// Hata/erişim sorununda null döner; çağıran offline ML Kit'e düşebilir.
  Future<String?> readText(String base64Image) async {
    try {
      final res = await http.post(
        Uri.parse('$_base/chat/completions'),
        headers: _jsonHeaders,
        body: jsonEncode({
          'model': 'gpt-4o-mini',
          'max_tokens': 600,
          'messages': [
            {'role': 'system', 'content': _ocrPrompt},
            {
              'role': 'user',
              'content': [
                {
                  'type': 'image_url',
                  'image_url': {
                    'url': 'data:image/jpeg;base64,$base64Image',
                    'detail': 'high',
                  },
                },
              ],
            },
          ],
        }),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return data['choices'][0]['message']['content'] as String;
      }
      return null;
    } on SocketException {
      return null;
    } catch (e) {
      return null;
    }
  }
}
