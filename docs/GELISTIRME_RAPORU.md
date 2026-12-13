# Döner Liman · Faz 6

**0.6.0 · Yapı 6 · 14 Aralık 2026 · Godot 4.7.2**

[IPA ve simülatör kaynağı 94fdf42](https://github.com/ilker-Akbal/DONER_LIMAN/commit/94fdf425961b5e416e8d4c39b0400d5bb2a74d4e) · [Doğrulama özeti](../build/v0.6.0/verification.json) · [Paket SHA-256 değerleri](../build/v0.6.0/SHA256SUMS.txt)

**İmzalı IPA doğrulandı. Simülatör senaryoları kısmen tamamlandı.** [Actions 49169443515](https://github.com/ilker-Akbal/DONER_LIMAN/actions/runs/49169443515) yalnız simülatör adımında başarısız oldu. macOS 26.7.3 ARM64, Xcode 26.5 (17F42) ve iOS SDK 26.5 kullanıldı.

### Apple hazırlığı ve paket

- **Yerel imzalama doğrulandı.** [Üçüncü denemede](https://github.com/ilker-Akbal/DONER_LIMAN/actions/runs/49157528207/attempts/3) Keychain özgün P12’yi reddetti. [OpenSSL denetimi](../build/v0.6.0/ios/run-49169443515-1/identity.json) aynı Secret değerleriyle P12 bütünlüğünü ve anahtarın sertifikayla eşleştiğini doğruladı. Mevcut kimlik, aynı parolayla geçici olarak yeniden paketlenince içe aktarıldı. Kaynak dosyalar ve üç Secret değişmedi.
- **[App Store IPA](../build/v0.6.0/ios/DonerLiman-0.6.0-6.ipa) üretildi.** [macOS](../build/v0.6.0/ios/run-49169443515-1/ipa.json) ve [yerel denetim](../build/v0.6.0/ios/run-49169443515-1/signature-local.json) Apple Distribution imzasını, `com.donerliman.oyun` uygulama kimliğini, `4WNJT722WH` ekip kimliğini, Doner Liman App Store profilini ve yetkileri doğruladı. Profil 13 Aralık 2027’ye kadar geçerli. Hata ayıklama kapalı. Dağıtımda test betiği, Android köprüsü ve reklam SDK’sı yok.
- **TestFlight ve mağaza** · Yükleme veya inceleme başvurusu yapılmadı. IPA gerçek cihaza kurulmadı.

### Otomatik testler

- **[Simülatör uygulaması](../build/v0.6.0/ios/DonerLiman-0.6.0-6-Simulator.zip)** · Şablondaki `libgodot.a` yalnız x86_64 içeriyordu. Aynı Godot sürümünden ARM64 dilimi derlendi. Xcode öncesi [1.633 nesne, simülatör platformu ve `_main`](../build/v0.6.0/ios/run-49169443515-1/architecture-sim.json) doğrulandı. [15 oyun betiği](../build/v0.6.0/ios/run-49169443515-1/game-comparison.json) IPA’yla birebir eşleşti.
- **iOS 26.5** · [İlk çalışmada](https://github.com/ilker-Akbal/DONER_LIMAN/actions/runs/49166304739) [iPhone 17](../build/v0.6.0/ios/run-49166304739-1/iPhone/) için 11, [iPad (A16)](../build/v0.6.0/ios/run-49166304739-1/iPad/) için 15 TR/EN görüntüsü alındı. İkisinde de Pusula harcandı. iPad’de ücretsiz kart tekrarı, çoklu teslimat, çıkmaz ve geri alma geçti. Görüntü alımı zaman aşımına uğradı. [Ek çalışmada](../build/v0.6.0/ios/run-49169443515-1/simulator.json) ikisi de açıldı ancak test aracı sabit ekranda [yeni kare beklerken](../build/v0.6.0/ios/run-49169443515-1/iPhone/failure.png) zaman aşımına uğradı.
- **[Test düzeltmesi bc12177](https://github.com/ilker-Akbal/DONER_LIMAN/commit/bc121771ab4b19142cd425d007ed8570f1dd9ad8)** · Bekleme kaldırıldı, görüntüler için `simctl` kullanılıyor. [Windows’ta](../build/v0.6.0/logs/simulator-rehearsal/checks.json) dar ve geniş ekran senaryoları hem headless hem OpenGL ile tamamlandı. Düzeltilen araç henüz macOS’ta çalıştırılmadı.
- **Oyun ve kayıtlar** · [162 çözüm ve 3.970 otomatik hamle](../build/v0.6.0/logs/common/) geçti. 12 onarım ve Pusula ekonomisi değişmedi. Önceki [Windows ZIP](../build/v0.6.0/DonerLiman-0.6.0-Windows-x64.zip) ve [Android APK](../build/v0.6.0/android/DonerLiman-debug.apk) dosyalarının SHA-256 değerleri değişmedi. 0.5.0 kayıt geçişi [Windows CLI](../build/v0.6.0/logs/windows/audit.json) ve [Pixel 8 emülatöründe ADB](../build/v0.6.0/logs/android/audit.json) ile doğrulandı.

**Bekleyen doğrulama** · iOS’ta tam TR/EN turu, arka plandan dönüş, yeniden başlatma, onarım ve kayıtların yeniden açılışı, ağ yalıtımı, fiziksel dokunma, titreşim, performans ve insan testi. Üretim reklam izinleri, gerçek satın alma ve geri yükleme ayrıca bekliyor.
