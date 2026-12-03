# 👁️ Gören Göz

Görme engelli bireyler için yapay zekâ destekli sesli asistan ve navigasyon uygulaması. (Bitirme Projesi)

## Ekip ve katkım
Bu proje Sakarya Üniversitesi bitirme projesi olarak Ömer Keleş ve Can Örge ile birlikte geliştirildi.
Benim sorumluluğum: Benim sorumluluğum: cihaz-içi (offline) nesne tanıma — TFLite modelinin
eğitilmesi/dönüştürülmesi ve uygulamaya entegrasyonu (`local_detection_service.dart`).

Tüm ekran tek bir dokunmatik alandır; uygulama ses, titreşim ve jestlerle kullanılır. Arka plandaki görsel arayüz, harita ve sistem paneli jüri/geliştirici içindir.

## Özellikler

- **Sahne analizi:** Kameradaki çevreyi sesli anlatır. İnternet varsa GPT-4o-mini Vision, yoksa cihaz-içi nesne tanıma modeli (TFLite) kullanılır.
- **Yazı okuma (OCR):** Tabela, etiket vb. yazıları okur. İnternet varsa Vision API, yoksa ML Kit (offline).
- **Sesli navigasyon:** Sesle hedef belirlenir; Google Directions ile adım adım, sesli ve titreşimli yönlendirme yapılır. Rotadan sapınca yeniden hesaplar.
- **Sesli arama:** Rehberdeki kişiyi sesle bulup onayla arar. İnternet gerektirmez.
- **Sistem paneli:** İzinler, GPS, API erişimi ve yerel model durumu.

## Kullanım

| Ekran | Jest | İşlev |
|---|---|---|
| Ana ekran | Tek dokunuş | Sahne analizi |
| | Çift dokunuş | Hızlı yerel tarama (offline) |
| | Yukarı kaydır | Yazı oku |
| | Uzun bas | Son çıktıyı tekrar dinle |
| | Sağa / sola kaydır | Navigasyon / sesli arama |
| Navigasyon | Çift dokunuş | Sesle hedef belirle |
| | Tek dokunuş | Anlık durum (yön, kalan mesafe) |
| | Yukarı kaydır | Sahne analizi |
| | Uzun bas | Navigasyonu iptal et |
| | Aşağı kaydır | Geri dön |
| Sesli arama | Dokun / tekrar dokun | Kişinin adını söyle / aramayı onayla |

Her ekran açıldığında kullanımını sesli olarak anlatır. Sistem paneli ana ekranın sağ üstündeki `</>` simgesinden açılır.

## Teknolojiler

- Flutter (Dart), `flutter_riverpod`
- OpenAI `gpt-4o-mini` (Vision), `tflite_flutter`, `google_mlkit_text_recognition`
- Google Directions API, `google_maps_flutter`, `geolocator`, `flutter_compass`
- `flutter_tts`, `speech_to_text`, `flutter_contacts`, `camera`, `connectivity_plus`

## Kurulum

1. `.env.example` dosyasını `.env` olarak kopyalayıp anahtarları girin:
   ```env
   OPENAI_API_KEY=sk-...
   GOOGLE_MAPS_API_KEY=AIza...
   ```
   Google Cloud'da **Directions API** ve **Maps SDK for Android** etkin olmalıdır.
2. Çalıştırın (fiziksel Android cihaz önerilir):
   ```bash
   flutter pub get
   flutter run
   ```

## Proje Yapısı

```
lib/
├── core/
│   ├── services/     # Kamera/sahne, yerel model, Directions
│   ├── theme/        # Tema ve renkler
│   ├── haptics.dart
│   └── voice_guide.dart
├── features/         # onboarding, home, navigation, contacts, developer
├── services/         # OpenAI (Vision, OCR)
├── widgets/          # Ortak arayüz bileşenleri
└── main.dart
assets/models/        # Cihaz-içi nesne tanıma modeli (TFLite)
```

## Notlar


