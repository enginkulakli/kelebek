# Kelebek 🦋 · macOS 0.4.0 (24) ve iOS 0.1.3 (4) geliştirme sürümü

[Kurulum, gerçek bağlantılar ve test tablosu](docs/kelebek-040-ios.md) · [Mac paketi](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/artifacts/17858190010) · [iPhone simülatörü](https://github.com/enginkulakli/kelebek/actions/runs/51807497527/artifacts/17857950432) · [Xcode projesi](ios/Kelebek.xcodeproj)

Mac’te **Kelebek** seçeneğiyle kuyruğa kabul edilen işi sekmeyi kapattıktan sonra da takip edebilirsiniz. **Safari** seçeneğinin sekme uyarısını dikkate alın. Mac paketi Apple Silicon içindir ve noter onayı yoktur.

iPhone için depoyu bir bütün olarak indirin. Mac’te depo kökünde `bash ios/prepare-engine.sh` çalıştırıp **ios/Kelebek.xcodeproj** dosyasını açın. Bu komut Python 3.13, yt-dlp ve certifi paketlerini indirir, SHA-256 değerlerini doğrular ve Apple Silicon simülatörüyle iPhone için hazırlar. Motor dosyaları değiştiğinde hazırlığı yineleyin. İndirme sırasında Mac bağlantısı gerekmez. Fiziksel cihaz için üç hedefin imzalanması ve ortak uygulama grubu gerekir. Hangi platformlarda doğrudan dosya alınabildiği ve iOS sınırları raporda yer alıyor.

## Önceki sürümlerin notları

# Kelebek v0.3.5 · yerel tanılama

**Ayarlar → Gelişmiş → Hata Ayıklama → Ayrıntılı log kaydı** seçeneğini açıp indirmeyi yeniden deneyin. Hata satırındaki **Bu işlem için tanılama raporu oluştur** düğmesiyle ZIP konumunu seçin. Kuyruğa ulaşmayan denemeleri **Son tanılama kayıtlarını görüntüle** bölümünden saat ve işlem kimliğiyle seçebilirsiniz. Arşivi açıp inceleyebilir, ardından kaydı kapatabilirsiniz.

Aynı oturumda kaynak kimliklerini karşılaştırın. HTTP 404 gözlenen isteğin yanıtıdır; tek başına bağlantının süresinin dolduğunu göstermez. Köprü hiç kurulamadan gerçekleşen eşleştirme hataları masaüstüne ulaşamayabilir. Önceden doğrulanmış oturumdaki köprü kesintisi aynı oturum yeniden bağlanınca aktarılabilir. İzleme yalnızca gözlenen aşamaları raporlar. Yerel kayıtlar yedi günlük ve 4000 olaylık pencere ile sınırlıdır.

# Kelebek v0.3.4 · kararlılık çalışması

Uzantının ayarlarında **Medya Tanılama** seçeneğini açıp hatayı tekrarlayın. Oynatıcıdaki hata satırı tarayıcıyı, çerçeveyi, blob/HTML5 türünü, kaynak sayısını, gözlenen biçimleri ve işlemin durduğu aşamayı gösterir. Kuyruğun kabulünden sonraki aktarım hatası masaüstündeki görevde görünür. Tanılama varsayılan olarak kapalıdır.

Bildirilen film sayfasının ilk HTML yanıtında video, source ve iframe bulunmadı. Tarayıcıda oynatıcı açılınca iç içe iki iframe ve oynayan bir blob video görüldü. Bu gözlem yerel motora hangi adresin ulaştığını kanıtlamaz. İndirme başarısı doğrulanana kadar bu dal test amaçlıdır.

# Kelebek v0.3.3

Aynı oynatıcıda birden fazla indirilebilir kaynak bulunduğunda **Video kaynağı** listesinden seçim yapın. Listede kaynağın alan adı, çözümleyicinin döndürdüğü başlık ve varsa çözünürlük gösterilir. Safari’de eşleştirme uyarısı eski karakter kodlaması kullanan sayfalarda da Türkçe görüntülenecek şekilde paketlenir.

**Ayarlar → İndirme Bildirimleri** altında başlangıç ve tamamlanma sesini ayrı seçebilir, önizleyebilir ve ses seviyesini değiştirebilirsiniz. Küçük pencerelerde ayarlar dikey kaydırılabilir.

Mac için Safari uzantısı PKG içindedir. Firefox’un imzasız paketi geçici geliştirici kurulumuna uygundur. [v0.3.3 paketleri ve test çalışmaları](https://github.com/enginkulakli/kelebek/actions/workflows/build.yml?query=branch%3Afeature%2Fv0.3.3)

# Kelebek v0.3.2

**İndirme** ekranında Otomatik (En iyi kalite) varsayılandır. Çözümleyicinin bildirdiği çözünürlükler birer kez listelenir. Yeni görevler önce MKV, gerektiğinde MP4 kapsayıcısına kayıpsız aktarılır. Önceki görevler eski çıktı davranışını korur.

**Ayarlar → İndirme Bildirimleri** bölümünde görsel bildirimi ve sesi ayrı ayarlayabilirsiniz. Safari uzantısı macOS PKG içindedir. Chrome/Edge için paketlenmemiş uzantıyı, Firefox için imzasız XPI’yi geçici olarak yükleyin.

**Test durumu:** Üç sentetik kaynak seçimi kontrolü geçti. Gerçek film sitesinin adresi verilmedi. Gerçek Safari ve Firefox ile YouTube başarısı v0.3.1 kullanıcı gözlemidir. Mac’inizde önce YouTube, sonra gömülü oynatıcıyı deneyin; tamamlanan MKV dosyasını açıp ses, görüntü ve bildirim sayısını kontrol edin.

[Bu dalın paketleme sonuçları](https://github.com/enginkulakli/kelebek/actions/workflows/build.yml?query=branch%3Afeature%2Fv0.3.2)

## Önceki sürümün kurulum ve test kayıtları

# Kelebek v0.3.1

macOS Apple Silicon ve Windows x64 için Türkçe video indirme yöneticisi.

## Paketler

Bu dalın başarılı **Kelebek paketleri** çalışmasını açıp sayfanın altındaki Artifacts bölümünden işletim sisteminizi ve uzantınızı seçin. İndirmek için GitHub oturumu gerekir. [v0.3.1 derlemeleri](https://github.com/enginkulakli/kelebek/actions/workflows/build.yml?query=branch%3Afix%2Fv0.3.1)

## Kurulum

- **macOS:** Mac artifact ZIP’ini açın, içindeki PKG’yi kurun ve `/Applications/Kelebek.app` uygulamasını açın. Eski bir Kelebek açıksa önce menü çubuğu menüsünden çıkın. Birden fazla kopya olduğunda uygulama /Applications içindeki kopyayı tarayıcı kaydı için önceliklendirir.
- **Windows:** Windows artifact ZIP’ini açın, EXE’yi çalıştırın ve Kelebek’i bir kez açın.
- **Chrome ve Edge:** Eklenti ZIP’ini açın. `chrome://extensions` veya `edge://extensions` → **Geliştirici modu** → **Paketlenmemiş öğe yükle** üzerinden klasörü seçin. Mac ve Windows’ta aynı paket kullanılır.
- **Firefox:** ZIP’in içindeki XPI’yi çıkarın. `about:debugging#/runtime/this-firefox` → **Geçici eklenti yükle** üzerinden XPI’yi seçin. Normal Firefox sürümünde kalıcı kurulum için Mozilla imzası gerekir; bu XPI imzasızdır. Geçici kurulum tarayıcı kapanınca kaldırılır. [Mozilla kılavuzu](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Temporary_Installation_in_Firefox)
- **Safari:** Eklenti Mac PKG’ye gömülüdür. Safari 17 ve üzerinde **Ayarlar → Gelişmiş → Web geliştiricileri için özellikleri göster**, ardından **Ayarlar → Geliştirici → İmzasız uzantılara izin ver**. **Ayarlar → Uzantılar → Kelebek** ve site iznini etkinleştirin. Kelebek → **Ayarlar → Safari eşleştirme kodunu kopyala** ve Safari araç çubuğundaki Kelebek simgesine yapıştırın. Ayrı Safari artifact’i eklenti kaynakları içindir; masaüstü bağlantısı için gömülü uzantıyı kullanın.

Safari’nin imzasız uzantı izni tamamen kapatıldığında sıfırlanır. Personal Team ile yerel geliştirme ve test yapılabilir. Kalıcı dağıtım için uygun Apple sertifikaları gerekir. İmzalama makinesinde `KELEBEK_SIGN_ID`, `KELEBEK_INSTALLER_ID` ve `KELEBEK_NOTARY_PROFILE` ile `scripts/package-mac.sh` çalıştırıldığında Developer ID ve noter onayı yolu kullanılır. Varsayılan Actions paketi ad hoc imzalıdır. [Safari geliştirici kurulumu](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension)

## İndirmeler ve tanılama

- URL’yi **Bağlantıdan İndir** ekranına yapıştırın, gerçek kalite listesinden seçim yapın. Videonun üstündeki **Videoyu İndir** düğmesi de aynı akışı kullanır. Kuyruk aynı görev kimliğini onayladığında çubuk kapanır. × düğmesi geçerli sayfadaki çubukları gizler. Görevler **İndirmeler** ve **Tamamlananlar** altında izlenir.
- Mevcut geçmiş aynı veri dizininde kalır. Bozuk veya okunamayan geçmişin üzerine yazılmaz. Finder ve Dosya Gezgini mutlak çıktı yolunu kullanır. Eski kayıtlar için uygun klasörde dosya adı doğrulanır; birden fazla aday olduğunda elle seçim gerekir. Tahmini eşleşmeden dosya silinmez.
- **Duraklat**, **Devam Ettir**, **Yeniden Başlat** ve iki silme seçeneği kullanılabilir. Tamamlanan indirmeye çift tıklayınca dosya yöneticisi dosyayı seçer.
- **Ayarlar** tarayıcı kaydı, Safari servis durumu ve geçmiş hatasını ayrı gösterir. Mac günlüğü `~/Library/Application Support/Kelebek/kelebek.log`, Windows günlüğü `%LOCALAPPDATA%\Kelebek\Veriler\kelebek.log`. Safari servisi hata sonrası yeniden bağlanmayı dener.

## Motor ve lisanslar

Mac paketinde yt-dlp 2026.11.23, Python 3.12, Deno, FFmpeg ve FFprobe bulunur. Önceki sürüm ilk kullanımda tek dosyalık bir yt-dlp indiriyordu. Gerçek cihaz günlüğünde macOS bu dosyadan geçici klasöre açılan Python kitaplığını yüklemeyi reddetti. Eski kullanıcı dizinindeki motor ve geçmiş korunur. Yeni sürüm kendi paketindeki sabit konumdan çalışır. Windows paketinde de Python, yt-dlp, FFmpeg, FFprobe ve Deno bulunur.

FFmpeg 7.1.3, GPL seçenekleri kapalı olarak kaynak koddan derlenir. Kaynak ağacı ve derleme betiği yeniden derlemeye açıktır. Python bileşenlerinin lisansları ve Deno bildirimi paketle gelir. Youwee kaynaklı site eşleştirme ve adres normalleştirme kodları için MIT bildirimi korunur. [FFmpeg kaynak ağacı](https://github.com/FFmpeg/FFmpeg/tree/f46e514491172d15bd74b4abb1814cd2f05a763e) · [FFmpeg derlemesi](scripts/build-ffmpeg.sh) · [Youwee](https://github.com/vanloctech/youwee/tree/5fed7acda9c15795224de95582fc2ccd20e91b65) · [yt-dlp lisansları](https://github.com/yt-dlp/yt-dlp#license)

## Firefox kalıcı kurulum

Dağıtıcı, Mozilla geliştirici hesabından aldığı JWT kimliğini GitHub Actions secrets altında `AMO_JWT_ISSUER`, anahtarını `AMO_JWT_SECRET` olarak kaydeder. Gizli değerler tanımlandıktan sonra bu dalın paket iş akışını yeniden çalıştırır. İş, Mozilla’ya listelenmeyen sürüm gönderir ve imzalı XPI dönerse artifact olarak yayımlar. Bu iş çalıştırılmadan oluşturulan **unsigned** XPI geçicidir. İmzalı paketi Firefox’ta **Eklentiler ve temalar → dişli → Dosyadan eklenti yükle** ile açın. [Mozilla imzalama](https://extensionworkshop.com/documentation/develop/web-ext-command-reference/#web-ext-sign)

## MacBook Air üzerinde kontrol

1. Açık Kelebek’ten menü çubuğuyla çıkın, PKG’yi kurun ve Uygulamalar’dan açın. Sol altta **Kelebek v0.3.1** yazdığını kontrol edin.
2. **Bağlantıdan İndir** ekranında [MDN örnek MP4](https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4) bağlantısını deneyin. **Tamamlananlar** ekranında dosyaya çift tıklayıp Finder seçimini kontrol edin.
3. Firefox veya Safari’de × ile çubuğu kapatın. Aynı sayfada yeni video başlasa da çubuk kapalı kalmalı. Yenileyip bir indirme başlatın ve görev onaylandığında çubuğun kapandığını kontrol edin.
4. Önceki sorunlu bağlantıyı yeniden deneyin. Gerekirse günlükteki saat, süreç adı ve çıkış kodunu paylaşın. Python.framework uyarısı yeniden çıkarsa iptal edip uygulamadan çıkın. Gatekeeper ayarlarını değiştirmeyin. Ücretsiz Personal Team, dağıtım için Developer ID sertifikası ve noter onayı sağlayamaz. [Apple Developer ID](https://developer.apple.com/developer-id/)


## v0.3.1 doğrulama raporu

| Ortam | Sonuç |
|---|---|
| macOS ARM64 PKG, 2ba3818 | Başarılı. Paketten çıkarılan uygulama MDN MP4 dosyasını indirdi (1.128.375 bayt), FFprobe görüntü akışını okudu, Finder gösterme isteği başarılı oldu ve yeniden açılışta geçmiş korundu. |
| Yerel ARM64 motor | Başarılı. YouTube örneği 13 format, Shorts örneği 27 format sundu. Kelebek her iki videoyu tam indirdi. FFprobe sırasıyla 19,028 ve 14,368 saniye, H.264 görüntü ve Opus ses bildirdi. Yerel masaüstü penceresi test oturumunda başlatılamadı. |
| GitHub üzerinden kamuya açık kaynaklar | YouTube ve Shorts bot doğrulamasında başarısız. X, TikTok, Facebook ve Instagram sınırlı aktarım testleri başarılı. |
| HLS, DASH, kuyruk ve dosya yönetimi | macOS testleri başarılı. Denetimli HTTP sunucusundan alınan HLS ve DASH dosyalarının ses ve görüntü akışları doğrulandı. |
| Firefox macOS ve Chromium macOS | Gerçek tarayıcıdan masaüstüne aktarım başarılı. Firefox testinde kapatma, aynı belgede yeni oynatıcı, sayfa geçişi, yenileme ve görev kabulünden sonra gizlenme doğrulandı. XPI geçici kuruldu. İmzalı XPI üretilmedi. |
| Google Chrome ve Edge macOS | Otomatik test uzantıyı yükleme aşamasında başarısız. Tarayıcılar test aracının yükleme komutunu kabul etmedi. |
| Safari | WebKit paket doğrulaması ve yerel köprüyle aktarım başarılı. Etkin uzantıyla gerçek Safari oturumu doğrulanamadı. |
| Windows x64 | c262f9b ara sürümü paketlendi. Son uygulama commit’inde Windows çalıştırıcısı atanmadı. Yeniden denemede ve Windows 2025 yapılandırmasıyla başlatılan çalışmada nihai EXE üretilemedi. |

[Mac ve uzantı paketleri](https://github.com/enginkulakli/kelebek/actions/runs/46771169024/attempts/1) · [Windows ara derlemesi](https://github.com/enginkulakli/kelebek/actions/runs/46769870489/artifacts/15553705465) · [Son derleme girişimi](https://github.com/enginkulakli/kelebek/actions/runs/46801567473)
