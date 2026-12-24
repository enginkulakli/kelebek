# Kelebek 0.3.5 (22) · Safari ve Threads

Safari’de videoyu oynatıp **Videoyu İndir → Kelebek ile indir** yolunu seçin. Masaüstü aktarımı sekmeden bağımsızdır. Kelebek’te **İndirmeler** bölümünü açın. Çubuktaki ⏸ ve ▶ aynı görev kimliğini kullanır. İptal kısmi veriyi temizler, kayıt listede kalır. Duraklatma kısmi veriyi korur. Durum yaklaşık 650 ms aralıklarla sorgulanır. Safari arka planda zamanlayıcıyı yavaşlatabilir.

## Listede görünmeyen kayıt

Derleme 21’de “Safari ile kaydet” doğrudan bir bağlantıydı. Bu yol kuyruğa istek göndermediği için durum veya dosya kimliği alınamıyordu. Deneysel aktarımda ise kuyruk ancak son bloktan sonra haberdar oluyordu. Artık yönetilen işlem önde, Safari’nin yerel kaydı ayrı bir seçenek. Safari’nin kendi bağlantı menüsü ve diğer yerleşik indirmeleri Kelebek devralmaz. Önceki gerçek cihaz oturumunun hangi yolu kullandığı belirlenemedi.

## Kontrol tablosu

| Kapsam | Uygulama ve kontrol | Sınır |
|---|---|---|
| Çubuk, durum ve yüzde | overlay.cjs, controls ve reattach senaryosu | Sentetik video, fiziksel Safari değil |
| İki yönde komutlar, aynı kimliğe tek kayıt | browser-context.py içinde yerel Safari köprüsü ve iki kez enqueue | Gerçek uzantı etkinleştirmesi ayrıca sınanmalı |
| Sekme yenileme | Aynı sekme ve kaynakta görev kimliğiyle yeniden bağlanır | Yeni sekme, değişen oynatıcı adresi veya uzantı yeniden başlatması eşleşmeyebilir |
| Kesinti ve devam | management.py ve browser-context.py içinde geçici kopma, 503, Range ve iptal | Doğrudan indirmede en çok iki ek deneme, doğrulayıcı yoksa yeniden başlatma gerekir |
| Deneysel Safari HLS / MP4 | Aktarım sırasında geçici satır, sonrasında kalıcı kuyruk | Sekme kapanırsa tarayıcı akışı tekrar başlatılmalı. Tamamlanmamış parçalar temizlenir. Duraklatmada ağ oturumu zaman aşımına uğrayabilir |
| Threads | Bağlantıdan İndir ve Safari’de gönderinin koduna ait video_versions, her video için en yüksek piksel sayılı MP4 | Ayrı DASH izleri ve oturum gerektiren içerikler kapsam dışı. Safari’de oynatıcı kaynağı kullanılınca kalite oynatıcıyla sınırlı |
| Çoklu seçim, ses ve görüntü | settings_history.swift yapay gönderisi, FFprobe kare ve zaman kontrolleri | Gerçek gönderi için yalnızca THREADS_LIVE_OK başarılı kabul edilir. Kaynakta ses bulunup bulunmadığı her zaman bilinemez |
| 403, 404, algılama ve kalite | management.swift, overlay.cjs, browser-context.py | Yerel kaynaklar gerçek site garantisi vermez |
| Birleştirme ve biçim | packaged-media.py, browser-integrity.py, uzun akış ve WebKit | Gerçek kullanımda her sunucu sınanmadı |
| Geçmiş ve ayarlar | Eski kayıt ve bozuk dosyayı koruma, settings_history.swift | Kurulu kullanıcı profiline yazılmadı |
| Firefox, ses ve bildirim | Ortak betik testi, paket kontrolü | Firefox arayüzü, işitilebilir ses ve sistem bildirimi manuel doğrulama bekliyor |
| Paket | ARM64, imza bütünlüğü, uzantı sürümü ve commit kontrolü | Apple noter onayı yok |

Testlerin fiili sonucu için [dalın Actions kayıtları](https://github.com/enginkulakli/kelebek/actions/workflows/hls-test-packages.yml) içinden indirdiğiniz paketin çalışmasını açın. THREADS_LIVE_UNVERIFIED çıktısı test işinin genel sonucu yeşil olsa da canlı doğrulama eksik demektir.

## Mobil yol haritası

1. Ortak görev kimliği, durum geçişleri, tekrar deneme politikası, kalite sıralaması ve test verilerini koru. Swift modelinin Foundation bölümleri iOS için aday. Android tarafında aynı veri sözleşmesini ve test örneklerini kullan.
2. Android’de paylaşım menüsü, kapsamlı depolama ve bildirimli uzun aktarımları değerlendir. Android 14 ve üzeri için [kullanıcı başlatmalı aktarım işleri](https://developer.android.com/develop/background-work/background-tasks/uidt), eski sürümler için WorkManager ve ön plan seçeneklerini incele.
3. iOS’ta paylaşım uzantısı ve Safari uzantısından ana uygulamaya görev aktarımını, App Groups ile veri paylaşımını, [arka plan URLSession](https://developer.apple.com/documentation/foundation/urlsession) ve [AVAssetDownloadURLSession](https://developer.apple.com/documentation/avfoundation/avassetdownloadurlsession) desteğini dene.
4. macOS işlem başlatma kodu, AppKit, yerel mesajlaşma servisi ve paketli masaüstü araçları doğrudan taşınamaz. Mobil medya işleme, izinler ve uygulama yaşam döngüsünü cihazlarda doğrula. Bu sürümde mobil geliştirme yapılmadı.
