# Kelebek 🦋 · 25 Aralık 2026

**macOS 0.4.0 (24)** Apple Silicon için kurulum paketi hazır. **iOS 0.1.0 (1)** iPhone için ilk geliştirme sürümü. Apple dağıtım imzası, noter onayı, fiziksel iPhone testi ve mağaza yayını yok.

## Kurulum

### Mac

1. macOS 13 veya üzeri bir Apple Silicon Mac’te etkin işleri tamamlayın veya duraklatın. Menü çubuğundan Kelebek’i tamamen kapatın. Mevcut indirme klasörünü, geçmişi ve ayarları silmeyin.
2. Teslimdeki **Kelebek-0.4.0-24-macOS-arm64.pkg** dosyasını açıp yükleyin. Alternatif olarak [GitHub Actions Mac paketi](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/artifacts/17858190010) arşivini açıp içindeki PKG’yi kullanın. Actions indirmeleri için depoya erişimi olan bir GitHub hesabıyla oturum açın. Actions dosyaları geçicidir.
3. Uygulamalar → Kelebek’i açın. Sürümü **0.4.0 (24)** olarak kontrol edin. Safari → Ayarlar → Genişletmeler içinde Kelebek’i ve ilgili site iznini kontrol edin. Panel **Derleme 24** göstermeli. Eşleştirme gerekiyorsa Kelebek → Ayarlar’daki kodu uzantının eşleştirme alanına yapıştırın. Kodu paylaşmayın.
4. Bu test paketindeki uygulama ve uzantı yerel olarak imzalandı. PKG’nin Developer ID Installer imzası ve Apple noter onayı yok. macOS kurulumu engelleyebilir. Safari geliştirici sürümü için Geliştirme menüsündeki imzasız genişletme iznini isteyebilir. Bu ayar otomatik değiştirilmedi. Sistem korumalarını kapatmayın.
5. Safari’de videoyu oynatıp **Videoyu İndir** düğmesine basın. **Kelebek** seçeneğini seçin. Kuyruk onayından sonra sekmeyi kapatabilirsiniz. **Safari** aktarımı seçildiyse uyarı kalkıncaya kadar sekmeyi açık tutun. **Safari ile kaydet** tarayıcının kendi indirmesidir, Kelebek kontrollerine bağlanmaz.

Yerel PKG’nin SHA-256 değeri `b2fcd672fcb5fc30afb1701722d59696403ac7797aa879297ad6a988f8c006f1`. Bu dosya [7a824d1](https://github.com/enginkulakli/kelebek/commit/7a824d1db0031bedd009bcf5ea4c7acc5a8da037) kaynaklarından, önceki kurulu paketin denetlenmiş medya araçları kullanılarak derlendi. GitHub paketi aynı Mac kodunu kendi ortamında yeniden derlediği için sağlama değeri farklıdır. Kurulu 22’nin üzerine yükleme yapılmadı.

### iPhone

1. [Kaynak arşivini indirin](https://github.com/enginkulakli/kelebek/archive/527bcabc95f9abec697985f1c555508f2d0d7fbb.zip) ve tamamını açın. **ios/Kelebek.xcodeproj** dosyasını Xcode’da açın. Proje **shared** ve **extension** dizinlerini de kullanıyor.
2. **Kelebek** şemasını ve iOS 17 veya daha yeni bir iPhone simülatörünü seçin. **Run** ile başlatın. [Hazır simülatör derlemesini](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/artifacts/17857950432) kullanmak için dış ve iç ZIP dosyalarını açın, Kelebek.app dosyasını çalışan iPhone simülatörüne sürükleyin. Bu derleme fiziksel telefona yüklenemez.
3. Gerçek iPhone için **Kelebek**, **KelebekShare** ve **KelebekSafari** hedeflerinde **Signing & Capabilities** altında aynı ekibi seçin. Üç hedefte de **App Groups** için `group.tr.kelebek.indir.mobile` grubunu etkinleştirin. Gerekirse `tr.kelebek.indir.mobile`, `.Share` ve `.Safari` kimliklerini ekip için benzersiz olacak şekilde birlikte değiştirin. Grup değişirse `ios/Inbox.swift` ve `ios/Kelebek.entitlements` değerlerini birlikte güncelleyin. Safari’nin yerel mesaj hedefini de ana uygulama kimliğiyle eşleştirin.
4. Geliştirici modundaki iPhone’u seçip **Run** kullanın. Safari’nin paylaşım menüsünden **Kelebek**’i veya etkinleştirilmiş Safari uzantısını seçin. Kelebek’i açıp **Safari’den gelenler** bölümünde bağlantıyı, kaliteyi ve **İndirmeyi başlat**’ı seçin. Bildirim izni isteğe bağlı. Geçmişteki videoya dokunarak oynatabilir, paylaşabilir veya Dosyalar ve Fotoğraflar’a kopyalayabilirsiniz.
5. Bu ortamda kullanılabilir kod imzalama kimliği sayısı **0**. Kelebek’in üç kimliği ve uygulama grubu için uygun profiller doğrulanamadı. İmzalı IPA, TestFlight yüklemesi ve fiziksel iPhone testi yapılamadı.

## Threads’teki fark

[Derleme 22](kelebek-22.md) herkese açık gönderinin ilk HTML yanıtındaki video listelerini ve önizlemeyi okuyordu. Safari ayrıca sayfa çalıştıktan sonra oynatıcının gördüğü MP4’ü kullanabiliyordu. Kullanıcının gönderisinde Safari 22 **Oynatıcı MP4** sundu. Aynı sayfada asıl video ve bir yanıt videosu vardı. Oynatıcılar standart bir makale etiketi içinde değildi. Sayfadaki ilk videoyu seçmek yanlış yanıtı da indirebilirdi.

Yeni çözümleyici **threads.net** ve **threads.com** gönderilerini tek biçime getirir, takip eklerini çıkarır, gönderi koduyla eşleşen veriyi arar. Gerektiğinde Safari oturumunu almadan geçici WebKit sayfasındaki oynatıcıyı en yakın gönderi bağlantısıyla eşleştirir. Yanıtlardaki diğer gönderi kimliklerini eler. Yirmi kat iç içe kapsayıcı ve ters sırada gelen yanıt örneği regresyon testine eklendi. DRM ve açık erişim engelleri aşılmaz.

Mac’te **Bağlantıdan İndir** ile aynı gönderiyi iki ayrı denemede tamamladım. İkincisinde gerçek Safari sekmesini görev hazırlık aşamasındayken yenileyip kapattım. Her iki denemenin de çıktısı 1244×718 H.264, 49,766 saniye ve 6.232.658 bayt MKV oldu. Oynatıcıdan alınan 6.240.172 bayt MP4 ile iki MKV’nin sıralı görüntü paketlerinin SHA-256 özetleri eşleşti. Kapsayıcı farkı dosya boyutunu değiştiriyor. Üçünde de ses izi yoktu. Karşılaştırma için alınan özgün MP4 Mac’in İndirilenler klasöründe kaldı. Medya dosyaları, paylaşım parametreleri ve geçici medya adresleri depoya eklenmedi.

## Gerçek bağlantılar

**Kalite bulundu** yalnızca seçeneklerin elde edildiğini gösterir. Mac uygulamasını ayrı bir test profiliyle çalıştırdım. Mobil sütun, iOS çözümleyicisinin Mac’te çalıştırılmasını gösterir. Threads, YouTube ve Facebook dosya denemelerinde bu kodun ardından geçici bir URLSession ve uygulamanın AVFoundation denetimi kullanıldı. Bu denemeler fiziksel iPhone veya iOS simülatörü testleri değildir. Örnek bağlantılar [canlı test betiğinde](../tests/live-links.py) yer alıyor. Kullanıcı gönderisi betiğe alınmadı.

| Platform | Mac’te gerçek uygulama testi | iOS çözümleyicisi |
|---|---|---|
| Threads | Kullanıcı gönderisi .com ile iki tam indirme, .net ile kalite sorgusu | 6.240.172 bayt MP4 indi ve AVFoundation denetiminden geçti. Görüntü paketleri Mac çıktısıyla aynı |
| YouTube | Me at the zoo, 320×240 VP9 + Opus, 19,028 saniye, 545.465 bayt tamamlandı | Sesli 240p seçeneği listelendi. Dosya isteği HTTP 403 ile reddedildi, indirme başarısız |
| Facebook | CNN röportajı, 1080×1080 VP9 + AAC, 44,331 saniye, 7.716.926 bayt tamamlandı | Oynatıcı adresi bir denemede bulundu, dosya denemesinde tekrar bulunamadı. İndirme doğrulanmadı |
| Instagram | Reel başlığı ve seçenekleri bulundu. Tam indirme sınanmadı | Sayfa ve oynatıcıda indirilebilir MP4 bulunamadı |
| TikTok | Video başlığı ve seçenekleri bulundu. Tam indirme sınanmadı | Sayfanın indirme adresi bulundu. Tam indirme sınanmadı |
| X | SpaceX gönderisinin başlığı ve seçenekleri bulundu. Tam indirme sınanmadı | Sayfa ve oynatıcıda indirilebilir MP4 bulunamadı |

YouTube’da ilk otomatik seçim AV1 kullandı. Paketli FFmpeg’in AV1 donanım çözümleyicisi bu Mac’te kareleri okuyamadı. Dosya tamamlanmış sayılmadı. Seçimi doğrulanabilen en yüksek biçime sınırladım. Yeniden denemede VP9 ve Opus başarıyla birleşti. Yalnız AV1 sunuluyorsa sınırlama bildirilir. Ayrı ses ve görüntü akışlarının kalite farkları nedeniyle her cihazda aynı çözünürlük beklenmemeli.

Mobil dosya denemesindeki 403 sunucunun erişim reddidir. Uygulama erişim engelini aşmaya çalışmaz. Bir platformun kalite bilgisini sunması, dosya isteğini kabul edeceği anlamına gelmez. İzinli bir doğrudan MP4 varsa Safari uzantısıyla veya paylaşım menüsünden gönderilebilir.

GitHub sunucusunda X, TikTok, Facebook ve Instagram örnekleri için sırasıyla 5, 2, 5 ve 3 seçenek döndü. YouTube bu ortamda doğrulama istedi. İki farklı genel Threads örneğinde komut satırı yöntemleriyle video bulunamadı. Masaüstü WebKit seçeneği yalnızca uygulama içinde çalışır. Bu örnekler başarı sayılmadı.

## Kontrol tablosu

| Alan | Sonuç | Kanıt ve sınır |
|---|---|---|
| Mevcut kaynak, teknik raporlar ve geçmiş | İncelendi | [Safari HLS raporu](safari-browser-hls-test.md), [22 raporu](kelebek-22.md) ve 35cbe81 üzerindeki uygulama temel alındı. code-review-graph güncellendi. Son tarama 90 dosya, 1.133 düğüm ve 9.248 ilişki gösterdi. Grafik çalışma zamanı testi sayılmadı. |
| Kısa ve yönlendirmeli bağlantılar | Kısmen doğrulandı | Paylaşım metni, youtu.be, Shorts, Reels, fb.watch, vm.tiktok.com, t.co ve iki Threads alan adı için örnekler geçti. Yönlendirme sınırı ve alan adı denetimi var. Her kısaltma servisiyle canlı indirme sınanmadı. |
| Safari bağlantısının devri | Otomatik test geçti | Doğrudan MP4 için masaüstü erişim denetimi ve HLS için aynı yükseklik, görüntü ve ses adresi eşleşmesi sınandı. Oturum veya yalnızca oynatıcı bağlamı gerektiren akışlarda Safari seçeneği kaldı. İlk erişim denetimi sonraki ağ yanıtını garanti etmez. |
| Sekme kapatma, yenileme ve yeniden bağlanma | Kısmen doğrulandı | Gerçek Safari’de yukarıdaki masaüstü denemesi geçti. Uzantı 22’de düğme ve MP4 seçeneği görüldü. Yeni uzantı için istemci çıkışı, yeniden bağlanma, kaynak değişimi ve iframe testleri geçti. Safari uzantısının 24. derlemesindeki düğmeden başlayıp sekme kapatma ve sekme değiştirme gerçek uzantıda sınanmadı. |
| Hız, yüzde, toplam, kalan süre | Geçti | Sabit zamanlı örnekte 1.000.000 bayt/sn, %37,5 ve 3 sn. Köprü gerçek ilerlemede 4,00 MB toplam, hız ve kalan süre döndürdü. Safari yaklaşık 650 ms aralıkla sorgular. Arka planda yavaşlayabilir. Toplam bilinmeyen akışta kesin süre verilemez. yt-dlp ayrı izlerde her izin ilerlemesini bildirir. |
| Kontroller ve mükerrer görev | Geçti | İki kez aynı kimlikle kuyruğa alma, duraklatma, devam, iptal ve sayfa yenilendikten sonra aynı kayda bağlanma sınandı. Kullanıcının aynı videoyu bilerek tekrar başlatması ayrı görev oluşturur. |
| Geçici ağ hatası, yeniden başlatma | Mac testleri geçti | Bağlantı kopması, 503, HTTP Range, devam etmeyen sunucu, geçici dosya koruması, yeniden açılan kuyruk ve iptal sınandı. Kontrollü yeniden denemeler 1 ve 2 saniye. Sunucu kimliği veya aralığı uymazsa eski kısım korunur ve açıkça yeniden başlatma istenir. |
| 403, 404, eksik dosya | Yerel test geçti | Erişim reddi ve bulunamayan dosya tamamlanmış gösterilmedi. Daha önce başarılı bir isteğin geçici 404 yanıtı bir kez yeniden doğrulandı. Gerçek sitelerin tüm imzalı adresleri sınanmadı. |
| Ses, görüntü ve kalite | Geçti | 720p, 1080p, 1920×800, MKV ve MP4 denendi. 1080p Türkçe etiketli yapay izde üç zaman işareti farkı 21,38 / 21,37 / 21,38 ms. Kaynak ve çıktı paketleri eşleşti. Test sesi işaret tonuydu. |
| HLS, MP4 ve bütünlük | Geçti | 30 dakikalık 1.286 parçalı akış, 206 ve tam yanıt, eksik ses, kesik video, hatalı süre ve yaklaşık 24,5 sn sessiz son bölüm sınandı. Tarayıcıya bağımlı yarım akış kapatılırsa yeniden gönderilir. |
| Firefox, bildirim, ses ve geçmiş | Kısmen doğrulandı | Ortak algılama betiği, Firefox XPI arşivi, eski ayarlar, bozuk geçmişin korunması, Finder ve dosya kimliği testleri geçti. Firefox arayüzü, duyulur ses ve sistem bildirimi elle doğrulanmadı. |
| iPhone derlemesi ve kimliği | Geçti | Release iphoneos ARM64 ve Debug simülatör ARM64/x86_64. İki uzantı ve derlenmiş simge kataloğu kontrol edildi. Mevcut Kelebek.icns içindeki 1024×1024 katman sRGB koyu yeşil zeminle saydamlık olmadan kullanıldı. Xcode gerekli boyutları üretir. |
| Safari ve Paylaş uzantıları | Kısmen doğrulandı | Safari algılama, yanıt eleme, DRM engeli ve örnek mesaj testi geçti. Paylaşım uzantısı URL/metin alır. Her ikisi App Group’a yazar. Gerçek iPhone’daki paylaşım menüsü ve izinleri doğrulanmadı. |
| iOS arka plan ve yeniden açılma | Simülatörde geçti | Kısmi aktarım sırasında MobileSafari öne alındı. Arka planda 1.106.339 baytın tamamı kaynakla eşleşti. Son medya kontrolü Kelebek öne gelince tamamlandı. Uygulama kapalıyken doğrulama ve bildirim garanti edilmez. |
| iOS duraklatma, devam, iptal, bozuk dosya ve yeniden deneme | Simülatörde geçti | Duraklatıp uygulamayı sonlandırdık. Yeniden açınca aynı kimlikle 73.728’inci bayttan HTTP Range ile devam etti. Çıktı birebir eşleşti. İptal dosya bırakmadı. 4.096 baytlık bozuk dosya reddedildi. HTTP 503 sonrası tek ek deneme başarılı oldu. |
| Oynatma, dışa aktarma, bildirim ve tema | Uygulandı | SwiftUI, AVKit, paylaşım menüsü, Dosyalar, Fotoğraflar’a yalnızca ekleme izni ve yerel bildirim kullanılıyor. Açık/koyu tema sistemden alınır. Fiziksel cihazda bu işlevler sınanmadı. |
| Apple dağıtımı | Eksik | İmzalı fiziksel cihaz paketi ve TestFlight yok. Android yalnızca yol haritasında. Reddit için geliştirme yapılmadı. |

[Mac test işi](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/job/160164610261) · [iPhone test işi](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/job/160164610710) · [Tüm kaynaklar](https://github.com/enginkulakli/kelebek/tree/feature/kelebek-apple-040)

### Simülatördeki hatanın nedeni

İlk denemede aktarım tamamlandıktan sonra kontrol beklemede kaldı. Yeni sürüm doğrulama için iOS’tan ek süre istiyor ve ön plana döndüğünde bekleyen denetimi sürdürüyor. Ayrıca AVFoundation, düzenleme sınırlarında medya içermeyen zaman işaretleri üretmişti. Bunlar geçerli dosyaların da reddedilmesine yol açıyordu. Yalnızca hem örnek sayısı hem veri boyutu sıfır olan işaretleri atlıyoruz. Gerçek görüntü örnekleri ve süre uyumu hâlâ zorunlu.

[Simülatör ekran görüntüleri](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/artifacts/17858620053) açık ve koyu görünümde kaydedildi. Test için yalnızca Debug simülatör derlemesinde ve yerel test sunucusuyla kullanılabilen otomatik komutlar çalıştı. Bu test arayüzdeki her düğmeye dokunulduğunu göstermez.

## Mimari ve dağıtım sınırları

- **Ortak kod** bağlantı doğrulama, paylaşım metni, alan adı ve gönderi kimliği, Threads çözümleme, WebKit, medya önizlemesi, hız, kalan süre, devam aralığı ve yeniden deneme politikasını kapsar. Mac’in mevcut görev geçmişi korunur. iOS işletim sisteminin görevlerini kalıcı kimlikleriyle eşleştirir.
- **Mac** AppKit, yerel Safari köprüsü, yt-dlp, Deno, FFmpeg ve FFprobe kullanır. İşlem devredilince Kelebek’in çalışması gerekir. Yalnızca oynatıcının erişebildiği sayfa kaynakları ve canlı tarayıcı akışları devredilemez. Safari’nin kendi kayıtları ve uzantı dışındaki indirmeler izlenmez.
- **iOS** HTTPS üzerinden MP4, MOV ve M4V ile doğrudan sunulan sosyal medya videolarını destekler. Platformun sağladığı seçenekler gösterilir. Oynatıcıdan alınan adresin süresi dolabilir. Ayrı DASH izlerini birleştirme, HLS’yi tek dosyaya çevirme, oturum gerektiren içerikler ve DRM kapsam dışıdır. Uygulama çerezleri içe aktarmaz. [Safari mesajlaşması](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension) ve [App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups) ile bağlantı ana uygulamaya teslim edilir. iOS Safari paneli aktarım öncesi seçim yapar. Devam eden işin kontrolleri iPhone’da Kelebek içindedir.
- [Arka plan URLSession](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background) aktarımı sisteme verir. iOS zamanlamayı belirler. Uygulamayı zorla kapatmak işi kesebilir. Sistem devam verisi sağlamazsa indirme baştan başlar. Dosya boyutu ve HTTP yanıtından sonra AVFoundation oynatılabilirliği, korumayı, medya örneklerini ve iz sürelerini kontrol eder. Bu denetim her karenin yazılımla tam çözümü anlamına gelmez. Doğrulama için arka plan süresi yetmezse dosya uygulama yeniden açıldığında kontrol edilir.
- **Bağımlılıklar** iOS paketinde Python, yt-dlp, Deno ve FFmpeg yok. [yt-dlp lisansı](https://github.com/yt-dlp/yt-dlp#license) ana kaynakla birlikte dağıtılan üçüncü taraf bileşenleri ayırır. Hazır PyInstaller paketlerinde GPL koşulları doğabilir. [FFmpeg](https://ffmpeg.org/legal.html) varsayılan olarak LGPL 2.1+ kapsamındadır. Etkin derleme seçenekleri yükümlülükleri değiştirebilir. Mac betiği otomatik bağımlılık algılamasını kapatır ve GPL veya nonfree seçeneği açmaz. Genel dağıtımdan önce gömülü bağımlılıkların lisans bildirimleri, ilgili kaynakların sunumu ve yeniden bağlama koşulları denetlenmeli.
- **Mağaza koşulları** [Apple yönergelerinin](https://developer.apple.com/app-store/review/guidelines/) 2.5.2, 5.2.2 ve 5.2.3 maddeleri çalıştırılabilir kod ve üçüncü taraf hizmetlerden medya kaydı açısından önemlidir. Videonun herkese açık olması, indirme yetkisi sağlamaz. Mağaza dağıtımı için kaynak hizmetin açık izni belgelenmeli veya ilgili indirme işlevi dağıtım sürümünden çıkarılmalıdır. [TestFlight](https://developer.apple.com/testflight/) için uygun Apple Developer üyeliği, imzalı arşiv, App Store Connect kaydı ve gerektiğinde beta incelemesi gerekir. Mağaza onayı varsayılmadı.

## iOS 0.1.3 (4) için güncelleme

Yukarıdaki 0.1.0 bağımlılık listesi bu sürüm için değişti. Derlemeden önce depo kökünde `bash ios/prepare-engine.sh` çalıştırın. Python 3.13, yt-dlp 2026.11.23 ve certifi uygulamaya gömülür. Python derleme sırasında paketlenir, çalışma anında kod veya eklenti indirilmez. Deno ve FFmpeg iPhone içinde çalıştırılmaz. Kurulum betiği Apple Silicon Mac içindir.

YouTube çözümleyicisi açık, korumasız doğrudan MP4 görüntü ve AAC ses izlerini ayıklar. Uygulama erişimi kontrol eder ve izin verilen seçenekleri gösterir. URLSession aktarımından sonra AVFoundation izleri yeniden kodlamadan birleştirir. AV1 seçimi donanım desteğine bağlıdır. Canlı, korumalı ve özel içerik desteklenmez. Yalnızca indirme izniniz olan içerikleri kullanın. Bu geliştirme sürümünün App Store dağıtımı için içerik sağlayıcı izinleri ve üçüncü taraf lisansları ayrıca değerlendirilmelidir.

## iOS 0.1.5 (6) Safari HLS denemesi

Derleme öncesi `bash ios/prepare-engine.sh` masaüstü HLS okuyucusuyla iOS oynatıcı kodunu paketler. Yalnızca bu iki JavaScript dosyası değiştiyse `bash ios/prepare-player.sh` yeterlidir. Uzantı, izinli tek oynatıcının aynı kaynaktan okuduğu sonlu ve şifresiz fMP4 listelerini değerlendirir. MPEG-TS, DASH ve şifreli yayınlar desteklenmez. Safari sekmesini açık tutun. Aktarım bittiğinde Kelebek’i açın. Uygulama ses, görüntü ve süreyi denetleyip doğrulanan dosyayı geçmişe ekler. Sekme kapandığında Safari aktarımının devamı garanti edilmez.

Kontrollü testte 12 saniyelik fMP4 parçaları JavaScript ile sıralandı ve yerel Swift testinde birleştirildi. Bu test iPhone’daki Safari ile yerel mesajlaşmayı kapsamıyor. Gerçek film indirmesi doğrulanamadı.

### iOS 0.1.5 (7) ve geçici 404

Mac derleme 18’deki ortak HLS okuyucusu, aynı tam adresin son 30 saniyede HTTP 200 ile alındığı doğrulanırsa 404 için 400 ms sonra bir kez önbelleği yeniden doğrular. iOS artık aynı çerçevede Safari’nin bildirdiği açık yanıt kodunu veya önceki başarılı liste okumasını kullanır. Durum kodu bilinmeyen kayıt tek başına yeterli değildir. 401, 403, 410, eski ve farklı imzalı adres testlerinde ikinci istek yapılmadı. Bu kontrol oynatıcı HTML sayfası ve medya parçalarına uygulanmaz.

Mac ve iOS JavaScript regresyonları, yerel iPhone ve simülatör derlemeleri geçti. Gerçek sayfada ana belge ve iç oynatıcı HTTP 200 verdi. Betik metnindeki 404 ifadesi HTTP yanıtı değildir. Film aktarımı ve iPhone üzerinde uçtan uca doğrulama yapılmadı.
