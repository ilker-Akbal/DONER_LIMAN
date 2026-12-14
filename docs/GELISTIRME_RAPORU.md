# Döner Liman · Faz 6

**0.6.0 · Yapı 6 · 14 Aralık 2026 · Godot 4.7.2**

**İki iOS 26.5 simülatöründe tüm senaryolar geçti.** [GitHub Actions 49360157842](https://github.com/ilker-Akbal/DONER_LIMAN/actions/runs/49360157842) · [Test edilen commit 4598e4e](https://github.com/ilker-Akbal/DONER_LIMAN/commit/4598e4e0ea772f8d8732d9610d09a7a34bd9717e) · [Doğrulama özeti](../build/v0.6.0/verification.json) · [SHA-256](../build/v0.6.0/SHA256SUMS.txt)

| Simülatör | TR / EN görüntüleri | Oynanış | Arka plan ve yeniden açılış |
|---|---|---|---|
| [iPhone 17](../build/v0.6.0/ios/run-49360157842-1/iPhone/) · 1206 × 2622 | 7 / 12 · 19 doğrulandı | 10 hamle geçti | Tahta ve kayıt korundu |
| [iPad (A16)](../build/v0.6.0/ios/run-49360157842-1/iPad/) · 1640 × 2360 | 7 / 12 · 19 doğrulandı | 10 hamle geçti | Tahta ve kayıt korundu |

[38 görüntünün galerisi](../build/v0.6.0/ios/run-49360157842-1/ekranlar.html) · [PNG ve kanıt ZIP’i](../build/v0.6.0/ios/run-49360157842-1/DonerLiman-0.6.0-38-ekran.zip) · [Simülatör uygulaması](../build/v0.6.0/ios/run-49360157842-1/DonerLiman-Simulator.zip) · [Çalışma kayıtları](../build/v0.6.0/ios/run-49360157842-1/)

### Doğrulanan davranışlar

- **Görseller ve giriş** · Godot sahnesinde sentetik dokunmalar kullanıldı. İki dilde ayarlar, ana menü, liman, bölüm seçimi, oyun, kart ve ipucu adımları sınandı. `bc12177` ile sabit ayarlar ekranından menüye geçiş iki cihazda da tamamlandı. [Yerel denetim](../build/v0.6.0/ios/run-49360157842-1/sim-local.json) her `simctl` görüntüsünün özetini, boyutunu, güvenli alanını, sayfa düzenini ve OCR ile dilini kontrol etti.
- **Oynanış ve ekonomi** · Döndürme, aktarım, sıralı sipariş, tek hamlede çoklu teslimat, çıkmaz açıklaması, geri alma ve yeniden başlatma geçti. Kart bir Pusula harcadı. Aynı kart ücretsiz açıldı. 24. bölümde arka plandan dönünce tahta ve siparişler korundu.
- **Kalıcılık** · Uygulama kapatılıp tekrar açıldığında 1, 2 ve 24. bölümlerin skorları, İngilizce ayarı, üç Pusula, bir kart ve ilk iskele onarımı korundu. Her iki simülatörde de iOS ilk açılışta geri yükleme işaret dosyasını oluşturamadığını bildirdi. Oyun kaydı iki yeni işlemde de okundu.
- **Çevrim dışı** · Test motorunda TCP, UDP ve ad çözümleme kapalıyken açılış ve oynanış geçti. [Dört ayrı noktada](../build/v0.6.0/ios/run-49360157842-1/simulator.json) her cihaz için erişimin engellendiği doğrulandı. Cihazın genel ağ ayarları değiştirilmedi.

### Derleme ve kapsam

ARM64 kapasite sorunu nedeniyle standart Intel macOS 26.7.3 çalıştırıcısı ve Xcode 26.5 kullanıldı. Kurulumlar yaklaşık 149 ve 222 saniye sürdü. Önceki 120 saniyelik sınır 600 saniyeye çıkarıldı. `simulator_only=true` ile imzalama ve dağıtım atlandı.

[İmzalı IPA](../build/v0.6.0/ios/DonerLiman-0.6.0-6.ipa) önceki [94fdf42](https://github.com/ilker-Akbal/DONER_LIMAN/commit/94fdf425961b5e416e8d4c39b0400d5bb2a74d4e) derlemesinden korundu. [15 oyun betiği](../build/v0.6.0/ios/run-49360157842-1/game-comparison.json), 162 bölüm, 12 onarım ve Pusula ekonomisi değişmedi. Windows ve Android paketlerinin özetleri eşleşti. TestFlight’a veya mağazaya gönderim yapılmadı.

**Bekleyen doğrulama** · Fiziksel cihaz, uçak modu, gerçek dokunma, titreşim, performans ve insan testi. Üretim reklam izinleri, gerçek satın alma ve geri yükleme ayrıca bekliyor.
