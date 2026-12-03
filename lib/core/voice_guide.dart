/// Sesli yönlendirme izleyicisi.
///
/// Aynı tanıtım/yönlendirme metnini kullanıcıya OTURUM boyunca yalnızca bir kez
/// dinletmek için kullanılır (ekranlar arası gidip gelmede tekrar etmez).
/// Uygulama yeniden başlatılınca sıfırlanır — ilk kullanıcı için yardımcı,
/// deneyimli kullanıcı için rahatsız edici değil.
class VoiceGuide {
  VoiceGuide._();

  static final Set<String> _spoken = {};

  /// [key] bu oturumda daha önce seslendirilmediyse true döner ve işaretler.
  static bool shouldSpeak(String key) {
    if (_spoken.contains(key)) return false;
    _spoken.add(key);
    return true;
  }

  static void reset() => _spoken.clear();
}
