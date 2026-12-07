# Deneysel Safari HLS doğrulaması

Deney, Safari oynatıcı çerçevesinin kendi origin'inde, çerezsiz normal HTTP istekleriyle okunabilen VOD listelerini kullanır. Kelebek'in mevcut motoru varsayılan olarak etkin kalır. Deney açıkken uygun HLS bulunursa çerçeve playlistleri okur ve blokları şifreli Safari köprüsüne gönderir. Masaüstü her bloğun sıra numarasını ve boyutunu kontrol eder, parçaları geçici dosyaya yazar ve aktarım tamamlansa bile ancak kuyruğun FFmpeg çıktısı başarıyla oluşturulunca işi tamamlanmış gösterir.

## Kontrollü kaynaklar

| Kaynak | Ölçüm | Sonuç |
|---|---|---|
| Tek master, 360p MPEG-TS | Manifest ve segment HTTP 200, yaklaşık 4,04 s, 640×360, H.264/AAC, 450.839 bayt | FFmpeg tam çözümleme başarılı |
| Aynı master, 240p fMP4 | Manifest, init ve segment HTTP 200, yaklaşık 4,04 s, 640×240, H.264/AAC, 282.704 bayt | FFmpeg tam çözümleme başarılı |
| 320p fMP4 ve ayrı ses | Master ve alt listeler HTTP 200, init ve segment aralıkları HTTP 206, yaklaşık 4,04 s, 640×320, H.264/AAC, 371.789 bayt | FFmpeg tam çözümleme başarılı |

Kaynaklar yerel HTTP sunucusu için FFmpeg ile üretilmiştir. Node/Deno doğrulamasında üç çıktı ve iptal denemesi yaklaşık bir saniyede tamamlandı. Bu toplu süre ağ hızını veya Safari performansını temsil etmez. Test çözünürlük, ses/görüntü varlığı, süre ve FFmpeg tam çözümlemesini doğrular. Algısal A/V senkronu, SHA-256 kaynak karşılaştırması, uzun dosya hızı, RAM ve CPU ölçülmedi. Gerçek Safari 27.2’de yerel iframe içinde MPEG-TS oynatma 4 saniyenin sonuna ulaştı. Aynı Safari sayfasındaki tarayıcı edinim betiği üç MKV üretti ve dosyalar tekrar FFmpeg ile tam çözüldü. Tarayıcının Native Messaging çağrısı yerine loopback test adaptörü kullanıldı. Adaptör gerçek, şifreli Kelebek köprüsünü ve masaüstü kuyruğunu çalıştırdı.

## Kurulu Safari uzantısıyla test

macOS ARM64 üzerinde `8fde0e8` paketini kurup gerçek Safari uzantısını etkinleştirdim ve yerel Kelebek köprüsüyle eşleştirdim. Bu koşuda test adaptörü kullanılmadı. Kurulu uzantı yerel iframe içindeki HLS'yi otomatik algıladı ve aynı master üzerinden 360p ve 240p seçeneklerini sundu.

| Kurulu uzantı çıktısı | Sonuç |
|---|---|
| 640×360, H.264/AAC, 1.121.761 bayt | 10,077 s. FFmpeg tam çözümleme başarılı. |
| 640×240, H.264/AAC, 709.197 bayt | 10,077 s. FFmpeg tam çözümleme başarılı. Finder dosyayı seçili gösterdi. |

Her iki alt listede 10 saniyelik beş segment vardı. Test kaynağı yerel ve indirme izni olan MPEG-TS'ti. Kurulu uzantıda fMP4, ayrı ses, uzun video ve siteye özgü 200/404 koşusu yapılmadı.

| Senaryo | Durum |
|---|---|
| Yerel dosya edinimi ve iki çözünürlük | Kurulu Safari uzantısıyla yerel MPEG-TS master’dan 360p ve 240p tamamlandı. Üç farklı yapı ayrıca kontrollü Safari ve Node/Deno testlerinde çözüldü. |
| Safari 200 ve masaüstü 404 | Hedef siteye ilişkin üç bağlamlı karşılaştırma tamamlanmadı. İlk ayrışan istek ve sebebi belirsiz. |
| Gömülü iframe ve video eşleştirme | Kurulu Safari uzantısı yerel iframe kaynağını algıladı ve seçilen iki kaliteyi aktardı. Çoklu video eşleştirmesi doğrulanmadı. |
| MP4, YouTube, Finder, bildirim ve geçmiş | Finder seçimi geçti. Diğer listedeki özellikler için gerçek Safari regresyon koşusu yapılmadı. |
| İptal | Yerel testte ilk veri bloğundan sonra iptal ve geçici klasör temizliği doğrulandı. |
| Ağ kesintisi, disk dolması, uygulama/sekme kapanması | Gerçek test tamamlanmadı. 408, 502, 503 ve 504 için veri aktarımı başlamadan bir yeniden deneme var. Yarım tarayıcı aktarımı devam ettirilemez. |
| Uzun video ve kaynak tüketimi | Test edilmedi. Tarayıcı bloğu 64 KiB, masaüstü sınırı oturum başına 8 GiB. |
| Mac kurulumu | Actions, ARM64 mimarisini, Safari uzantısını ve commit bilgilerini denetler. Mac üzerinde mevcut uygulama yedeklenerek üzerine kurulum, uzantıyı etkinleştirme ve eşleştirme geçti. Temiz profil koşusu yapılmadı. |

Yerel Safari testi için paketle birlikte test araçlarını derle ve `KELEBEK_SAFARI_UI=1 python3 tests/browser-context.py` komutunun verdiği localhost sayfasında **Safari HLS testini başlat** düğmesine bas. Bu test uygulamanın kurulu kullanıcı profilini kullanmaz.

## Mac üzerinde test

1. Apple Silicon PKG'yi kur, Kelebek'i aç ve Safari uzantısını mevcut eşleştirme koduyla bağla. Deneyi açmadan önce indirme izni olan bir MP4 kaynağında mevcut akışı dene.
2. Safari araç çubuğunda Kelebek'i açıp **Deneysel Safari HLS indirmesi** seçeneğini işaretle. İndirme izni olan, DRM içermeyen, sonlu bir HLS'yi oynat. İlk denemede playlist ve segmentleri oynatıcıyla aynı origin'de olan bir kaynak kullan.
3. **Videoyu İndir** düğmesinden kaynak ve kaliteyi seç. Segment ilerlemesini izle. Safari aktarımı bitince sonucu Kelebek kuyruğunda takip et. Finder'dan MKV veya MP4 dosyasını aç ve başını, ortasını, sonunu sesle birlikte kontrol et.
4. Aynı kaynakta ikinci çözünürlüğü, sonra izinli bir iframe kaynağını dene. Bir denemeyi aktarım sırasında × ile iptal et. Başarısız denemelerde aşamayı ve varsa HTTP durumunu kaydet. Tam medya URL'si, sorgu değeri veya oturum bilgisi paylaşma.
5. Deney anahtarını kapatıp aynı izinli kaynağı mevcut motorla dene. Eksik olan üç bağlamlı karşılaştırmada yalnızca oynatıcı, uzantı arka planı ve masaüstünden alınan durum, yöntem, tür, boyut ve süreyi karşılaştır. Yetki hatasında dur.

Bu kapsamda canlı, şifreli, kesintili, yönlendirmeli veya farklı origin'e giden playlistler desteklenmez. Deneysel yol varsayılan motora terfi ettirilmeden önce gerçek Safari uzantısı, üç bağımsız izinli kaynak, uzun video ve kesinti senaryoları tamamlanmalıdır.
