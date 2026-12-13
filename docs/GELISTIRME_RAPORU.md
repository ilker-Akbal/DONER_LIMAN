# Döner Liman · Faz 6

**0.6.0 · Yapı 6 · 13 Aralık 2026 · Godot 4.7.2**  
[Kaynak 89014ee](https://github.com/ilker-Akbal/DONER_LIMAN/commit/89014ee4c55f1b089a5368f579d44f735f10c8ee) · [Doğrulama özeti, sürümler ve SHA-256](../build/v0.6.0/verification.json) · [Günlükler](../build/v0.6.0/logs/)

### iOS test adayı

| Aşama | Sonuç |
|---|---|
| Yerel imzalama | **Doğrulandı.** `com.donerliman.oyun` · `4WNJT722WH` · Doner Liman App Store. Profilin iki imzası, CER, P12 anahtar çifti ve sertifika eşleşti. Bitiş 13 Aralık 2027. Özel depoya yalnızca üç yetkili Actions Secret aktarıldı. P8 kullanılmadı. |
| Xcode projeleri | **Üretildi.** [Simülatör ve cihaz projeleri](../build/v0.6.0/ios/DonerLiman-0.6.0-Xcode-projects.zip) Windows’ta aynı commit’ten, resmî 4.7.2 şablonuyla oluşturuldu. [PCK denetimi](../build/v0.6.0/logs/ios/projects.json) 162 bölümü ve 12 onarımı doğruladı. Dağıtımda test yükleyicisi ve Android köprüsü yok. |
| iPhone ve iPad simülatörleri | **Çalıştırılamadı.** [GitHub Actions](https://github.com/ilker-Akbal/DONER_LIMAN/actions/runs/49157528207) ödeme veya harcama sınırı nedeniyle çalıştırıcı atamadı. Sıfır adım çalıştı. Simülatör uygulaması ve ekran görüntüsü yok. |
| İmzalı IPA | **Üretilmedi.** Xcode arşivi, imza, gömülü profil, yetkiler ve son paket denetimi bekliyor. |
| TestFlight ve mağaza incelemesi | **Gönderim yapılmadı.** |

[Elle başlatılan iş akışı](../.github/workflows/ios.yml) sözdizimi denetimini geçti. Hedef ortam macOS 26 arm64, Xcode 26.5, iOS SDK 26.5, alt hedef iOS 15. [Apple gereksinimleri](https://developer.apple.com/support/upcoming-requirements/) kontrol edildi. Gerçek çalıştırıcı sürümleri ölçülemedi. Dikey yön, opak 1024 px simge ve [gizlilik dosyası](../build/v0.6.0/logs/ios/project-device.json) proje düzeyinde denetlendi. iOS’ta reklam ve mağaza kapalı.

### Oyun ve kayıt geçişi

- **Ortak kurallar** · [162 çözüm](../build/v0.6.0/logs/common/verification.json) ve gerçek sahnede [3.970 otomatik hamle](../build/v0.6.0/logs/common/scene-write.log) geçti. [Yeniden açılışta](../build/v0.6.0/logs/common/scene-read.log) 162 skor ve 57 Pusula korundu, 12 onarım satın alındı. 0.5.0 paketlerinin ve bölüm verilerinin SHA-256 değerleri değişmedi.
- **[Windows ZIP](../build/v0.6.0/DonerLiman-0.6.0-Windows-x64.zip)** · EXE komut satırından hatasız açıldı. [0.5.0 test kaydındaki](../build/v0.6.0/logs/windows/audit.json) 18 skor, iki onarım, sekiz Pusula ve kart korundu. [38 TR/EN görüntüsü](../build/v0.6.0/logs/windows-layout/) Windows’ta Godot girişleriyle alındı. iOS dalı, kenar boşlukları ve yaşam döngüsü taklit edildi.
- **[Android deneme APK’sı](../build/v0.6.0/android/DonerLiman-debug.apk)** · [Pixel 8 emülatöründe ADB ile 28 kontrol](../build/v0.6.0/logs/android/audit.json) geçti. 126 skor, 10 onarım, 45 Pusula ve ayarlar taşındı. Çevrim dışı kart, geri alma ve yeniden başlatma çalıştı. Resmî test reklamı bir Pusula verdi. Kısa ADB kesintisi sonrası logcat ve yeniden açılışta 46 Pusula doğrulandı.

**Bekleyen doğrulama** · GitHub hesap engeli kalkınca aynı kaynak için macOS işi yeniden çalıştırılmalı. iOS’ta çevrim dışı açılış, arka plandan dönüş, güvenli kenarlar ve ekranlar, gerçek cihaz performansı, fiziksel dokunma, titreşim, insan testi ve eğlence değerlendirmesi açık. Üretim reklamları, izinler, mağaza ürünleri, gerçek ödeme ve sahiplik geri yükleme [ayrıca doğrulanacak](../android/README.md).
