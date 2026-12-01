# Kelebek 🦋

Türkçe masaüstü video indiricisi, v0.1.0 geliştirme sürümü. macOS 13 ve üzeri, Apple Silicon. Geliştirme dalı `feature/v0.1.0`.

[macOS ARM64 kurulum paketi](https://github.com/enginkulakli/kelebek/actions/runs/46636338972/artifacts/15480709731) · [Windows x64 kurulum paketi](https://github.com/enginkulakli/kelebek/actions/runs/46636338972/artifacts/15480014765) · [Chrome eklentisi](https://github.com/enginkulakli/kelebek/actions/runs/46636338972/artifacts/15481986666) · [Derleme ve test kaydı](https://github.com/enginkulakli/kelebek/actions/runs/46636338972)

## Mac’te kurulum

1. `Kelebek-0.1.0-macOS-arm64.pkg` paketini açın. Uygulamalar klasöründeki Kelebek’i bir kez başlatın. Bu test paketi ad hoc uygulama imzası taşır. Developer ID imzası ve noter onayı bulunmadığından Gatekeeper ilk açılışta onay isteyebilir.
2. Doğrudan MP4/WebM adresini **Bağlantıdan İndir** alanına yapıştırın. **Kaliteleri getir** düğmesine basın, dosya adını ve kaliteyi seçip indirmeyi başlatın.
3. Chrome için **Kelebek → Ayarlar → Chrome eklenti klasörünü göster** seçeneğini açın. Chrome’da `chrome://extensions` sayfasında **Geliştirici modu → Paketlenmemiş öğe yükle** ile gösterilen `extension` klasörünü seçin. Finder yolunu seçim penceresine ⌘⇧G ile de girebilirsiniz: `/Applications/Kelebek.app/Contents/Resources/extension`.
4. Bir videoyu oynatın. Sağ üstte **Videoyu İndir** ile kaliteleri açın ve **İndir** düğmesine basın. İndirme, Kelebek’in kuyruğunda görünür. Tarayıcı izinleri HTTP ve HTTPS sayfalarında oynatıcıları ve medya yanıtlarını görebilmek için kullanılır.

## Motor ve arayüz

Mac uygulaması doğrudan MP4 ve WebM dosyalarını sistemdeki curl ile alır. Diğer adreslerde ilk analiz sırasında resmi yt-dlp macOS çalıştırılabilir dosyasını GitHub’dan alır ve sabit SHA-256 özeti ile doğrular. Bu ilk işlem internet erişimi gerektirir. FFmpeg, Homebrew konumlarında kuruluysa ayrı ses ve görüntü akışları birleştirilebilir. Özel oturum çerezleri aktarılmaz.

Kuyruk ve geçmiş diskte tutulur. Mac’te eş zamanlı 1–4 indirme, klasör seçimi, başarısız indirmeyi yeniden deneme, açık/koyu tema, menü çubuğu ve tamamlanma bildirimi bulunur. Doğrudan bağlantı tek dosya sunduğunda kalite listesi yalnızca özgün formatı gösterir. Tahminler kaynak yeterli veri sağladığında gösterilir. İndirme tamamlanırken aynı isimdeki dosya korunur.

Chrome eklentisi oynatma olaylarını ve sekme/çerçeveye ait ağ yanıtlarını dinler. Küçük, sessiz döngülü veya bilinen reklam alanındaki videolar filtrelenebilir. HLS ve DASH kaynakları analiz için yt-dlp’ye iletilir. Eklenti sabit kimlikle Native Messaging kullanır. Masaüstü uygulamasında herkese açık dinleme portu yoktur. Korunan oynatıcılar ve DRM olarak işaretlenmiş formatlar dışlanır.

## Sınırlar ve doğrulama

- Yerel Mac derlemesi, paketin içeriği, ARM64 mimarisi, ad hoc imza ve paketlenmiş uygulamanın dört Native Messaging testi doğrulandı. JavaScript testleri sentetik medya yanıtlarını, oynatma olayını, düğmeyi ve kuyruk mesajını sınar.
- `tests/transfer.py` geçici bir HTTP sunucusunda dosya bütünlüğünü, aynı adlı iki indirmeyi ve 404 durumunu sınar. Yerel çalışma ortamı dinleme soketi açılmasını engelledi. GitHub Actions macOS makinesinde dosya karşılaştırması, 404, ad çakışması ve gerçek yt-dlp ile HTML sayfasından indirme testleri geçti.
- Gerçek Chromium’da dinamik WebM oynatımı, iki indirme düğmesi, Native Messaging, Mac kuyruğu ve dosyanın kaynakla bayt düzeyinde eşleşmesi test edildi. Markalı Chrome’da elle kurulum, üçüncü taraf sitelerde HLS/DASH ve tam ekran davranışı gerçek cihazda doğrulanmayı bekliyor. Yerel video öğesinin kendisi tam ekrandayken Chrome ayrı katmanı göstermeyebilir. Kapsayıcı oynatıcı tam ekranda desteklenir. Arka plan servisinin yeniden başlaması geçici medya adaylarını temizler.
- Mac ve Windows v0.1.0’da doğrudan dosyalar için paralel HTTP Range ve kullanıcı kontrollü duraklat/devam et tamamlanmadı. Sayfada birden fazla belirsiz ağ adayı varsa eklenti sayfa adresini analiz eder. Firefox için paket hazırlanmamıştır.
- Windows x64 için Tk arayüzü, ayrıcalıksız Native Messaging kaydı, yt-dlp, kalıcı kuyruk ve Inno Setup derleme tarifi bulunur. Windows x64 derlemesi GitHub Actions üzerinde geçti. Windows cihazında kurulum ve oynatıcıdan indirme testi bekliyor. Windows kurulumunda Chrome/Edge için Kelebek’i bir kez başlatın. FFmpeg birleştirmesi için çalıştırılabilir dosyanın PATH üzerinde olması gerekir.
- Safari araştırma aşamasında. Safari Web Extension, bir taşıyıcı uygulama ve SafariServices mesaj işleyicisi gerektirir. Mac’te Xcode ile yerel geliştirme ve Safari’nin imzasız uzantılara izin veren geliştirici ayarıyla test yapılabilir. Ücretsiz Personal Team yerel geliştirme içindir. App Store dağıtımı ve Developer ID ile imzalama ücretli Apple Developer Program üyeliği gerektirir. [Apple geliştirme](https://developer.apple.com/documentation/safariservices/building-and-testing-a-safari-web-extension) · [Dağıtım](https://developer.apple.com/documentation/safariservices/distributing-your-safari-web-extension)

## Kaynak ve lisans

Youwee’nin MIT lisanslı tarayıcı kodundan adres doğrulama, alan adı eşleme ve site bağlantısı normalleştirme işlevleri uyarlanmıştır. Telif ve lisans metni LICENSE dosyasında ve Mac paketinde bulunur. SwiftUI masaüstü uygulaması, yerel köprü, ağ gözlemi, kuyruk ve paketleme Kelebek için yazılmıştır. Youwee kurulumu gerekmez. [Kaynak sürüm](https://github.com/vanloctech/youwee/tree/5fed7acda9c15795224de95582fc2ccd20e91b65)

yt-dlp kaynak kodu Unlicense ile yayımlanır, paketlenmiş ikililer ek üçüncü taraf bileşenleri ve lisansları içerir. Mac sürümü resmi ikiliyi ilk ihtiyaçta indirir. FFmpeg bağımsız bir kurulumdan çağrılır. [yt-dlp lisans bilgileri](https://github.com/yt-dlp/yt-dlp#license) · [FFmpeg lisans bilgileri](https://ffmpeg.org/legal.html)

## Geliştirme

Mac için Xcode komut satırı araçlarıyla `scripts/package-mac.sh` çalıştırın. Testler için `python3 tests/native.py`, `node tests/extension.cjs` ve `node tests/overlay.cjs` kullanın. HTTP testi öncesi `swiftc -swift-version 5 mac/Engine.swift tests/main.swift -o build/test-transfer` çalıştırın. GitHub Actions dal gönderiminde macOS ve Windows işlerini başlatır.
