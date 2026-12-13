# Android test bağlantısı

`python android/install.py` yerel Godot 4.7.2 Android şablonunu hazırlar. İstenirse ilk argüman olarak aynı sürümün `android_source.zip` yolu verilebilir. Proje dizininden normal Godot `--headless --export-debug Android` komutu kullanılır. JDK 17, Android SDK 36, Build Tools 36.1.0, NDK 29.0.14206865 ve ilk derlemede Gradle bağımlılıkları gerekir. Uygulama kimliği `com.donerliman.oyun`. Mevcut debug kurulumunu güncellemek için aynı imza gerekir.

`libraries.json` etiketli kaynak arşivlerini, SHA-256 değerlerini ve AAR sürümlerini listeler. [GodotGooglePlayBilling](https://github.com/godotengine/godot-google-play-billing) Godot 4.2 ve üzerini destekliyor. [3.3.0 sürümü](https://github.com/godotengine/godot-google-play-billing/releases/tag/3.3.0) Billing 9.1.0 kullanıyor. [Poing 5.1.0](https://github.com/poingstudios/godot-admob-plugin/releases/tag/v5.1.0) Godot 4.7.2 için yayımlanan Android arşivinden alındı. Yalnız çekirdek ve reklam AAR’ları bağlandı. Yerel Godot v2 eklentileri doğrudan `core/native_bridge.gd` tarafından çağrılır. Geliştirme eklentileri veya otomatik reklam yükleyicileri gerekmez.

## Yalnız test akışı

- `liman.gradle` eklentileri yalnız debug paketine ekler. [Google örnek uygulama kimliği](https://developers.google.com/admob/android/next-gen/quick-start) ile [resmî ödüllü test birimi](https://developers.google.com/admob/android/next-gen/test-ads) kullanılır. Emülatör test cihazıdır. Üretim kimliği yoktur.
- [UMP](https://developers.google.com/admob/android/next-gen/privacy) ilk çizim sonrasında arka planda güncellenir. Oyuncunun reklam seçimi gerekli formu açar. Yerel `LimanPrivacy` eklentisi UMP’nin `canRequestAds()` kararını yükleme ve gösterim öncesi yeniden okur. İzin belirsizken yükleme yapılmaz. Ayarlardaki erişim, gerekli bölgede gizlilik tercihlerini açar.
- [Play lisans testi](https://developer.android.com/google/play/billing/test) için uygulamanın konsol kaydı, tek seferlik `liman_destekcisi` ürünü ve lisanslı test hesabı gerekir. Bu yapıda mağaza bağlantısı, ürün ve sahiplik sorguları gerçek, ödeme başlatma kapalıdır. Fiyat ancak mağazanın tek teklifli ve para birimi belirtilmiş yanıtından okunur.

## Eksik dış hizmetler

`configuration.example.json` bağlantı sözleşmesini gösterir. Dosyayı değiştirmek özellikleri açmaz. Hedef kitle, uygulamanın AdMob hesabı, izin mesajı ve gizlilik politikası kararlaştırılmadı. Sunucu anahtarları istemciye eklenmemeli.

Güvenilir sunucu üzerinden doğrulama sağlanmadan ödeme açılmamalı. İstemci HTTPS POST ile paket, ürün ve satın alma belirtecini gönderir. [Play doğrulama ve işlem tamamlama](https://developer.android.com/google/play/billing/security) için sunucu Google Play Developer API üzerinden ürünü ve `PURCHASED` durumunu doğrulamalı, aynı belirteci ikinci kez kullandırmadan kalıcı hakkı kaydetmeli ve teslimi onaylamalı. Ardından örnekteki başarılı yanıtı belirtecin SHA-256 özetiyle döndürmeli. Ürün tüketilmez. İptal, iade ve geri alma bildirimleri sunucuda ayrıca izlenmeli. Uç nokta ve bu sunucu kurulmadı, satın alma ve mağazadan başarılı geri yükleme doğrulanmadı.
