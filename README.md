# Kelebek 🦋 · v0.2.0

Türkçe masaüstü video indiricisi. Bu sürümün geliştirme dalı `feature/v0.2.0`. Önceki sürüm [v0.1.0 dalında](https://github.com/enginkulakli/kelebek/tree/feature/v0.1.0) bulunur.

## İndirmeleri yönetme

- URL’yi yapıştırıp **Kaliteleri getir** seçeneğini kullanın veya oynatıcı üzerindeki **🦋 Videoyu İndir** düğmesinden kaliteyi seçin. Kelebek kuyruğu, dosya adını ve indirme klasörünü yönetir.
- **Duraklat** gerçek aktarım işlemini durdurur. **Devam Ettir** aynı görevin kısmi dosyalarını ve ilk indirme klasörünü kullanır. Uygulama kapanırken aktarım durdurulur. Kesintiden sonra görev geçmişte görünür.
- Doğrudan Mac indirmelerinde HTTP Range ve If-Range kullanılır. ETag veya Last-Modified ile doğrulama yapılamazsa ya da kaynak devam isteğini reddederse kısmi dosya saklanır. **Yeniden Başlat** o görevin kısmi verisini temizleyerek sıfırdan başlatır. yt-dlp kendi parça ve segment kayıtlarını kullanır. Ayrı ses/görüntü kaynakları için FFmpeg kuruluysa birleştirme yapılabilir. Kesilmiş bir FFmpeg birleştirmesi gerektiğinde mevcut girdilerden tekrar yapılır.
- **Sil → Listeden Kaldır** geçmiş kaydını kaldırır, diskteki baytları korur. **Dosyayla Birlikte Sil** seçildiğinde çalışan görev önce durur. Tamamlanan dosyanın kimliği denetlenir. Çalışma klasörü görev kimliğine bağlıdır. Listeden kaldırılan yarım işin geçici klasörü ilk hedef dizindedir.
- Tamamlanan satıra çift tıklamak Finder veya Dosya Gezgini’nde dosyayı seçer. Aynı işlem satırın düğmesinden de yapılabilir. Taşınmış, değiştirilmiş veya silinmiş dosyalarda Türkçe uyarı gösterilir. v0.1.0’ın kaydetmediği konumlar tahmin edilmez. Eski kayıtta **Sil** ekranından kullanıcının seçtiği dosya ilişkilendirilebilir.
- Mac’te 1–4 eş zamanlı görev, menü çubuğu, arka planda çalışma, bildirim, sistem/açık/koyu görünüm desteklenir. Windows kuyruğu görevleri sırayla işler. Daha önce mevcut olmayan bir dosyayı eski sürüm adına kurtarmak mümkün olmayabilir.

## Mac ve Chrome

GitHub Actions paketindeki PKG’yi kurup **Uygulamalar → Kelebek**’i açın. Apple Silicon, macOS 13 ve üzeri içindir. Test paketi ad hoc uygulama imzası taşır; Developer ID imzalı/noter onaylı genel dağıtım paketi değildir. Doğrudan MP4/WebM sistem curl’üyle iner. Diğer siteler ilk kullanımda resmi yt-dlp ikilisini indirir ve sabit SHA-256 değerini denetler. FFmpeg için Homebrew konumları desteklenir.

Kelebek’te **Ayarlar → Chrome eklenti klasörünü göster**, ardından Chrome’da `chrome://extensions` altında **Geliştirici modu → Paketlenmemiş öğe yükle** seçilir. Klasör `/Applications/Kelebek.app/Contents/Resources/extension`. Windows’ta EXE kurulumundan sonra Kelebek’i bir kez açın, Ayarlar’dan eklenti klasörünü açın. Edge’de `edge://extensions` kullanılır. Windows’ta yt-dlp pakete dahildir, FFmpeg PATH üzerinden bulunur.

## Safari · macOS

1. PKG’yi kurun ve **Uygulamalar → Kelebek**’i bir kez açın. Safari Web Extension, `Kelebek.app/Contents/PlugIns/KelebekSafari.appex` olarak pakettedir.
2. Ücretsiz hesapla kullanılan ad hoc test sürümünde Safari → **Ayarlar → Gelişmiş → Web geliştiricileri için özellikleri göster** seçilir. Safari 17 ve üzerinde **Ayarlar → Geliştirici → İmzasız uzantılara izin ver** ayarını açın. Daha eski sürümlerde seçenek **Geliştir** menüsündedir. Apple’a göre Safari tamamen kapatıldığında bu izin sıfırlanır.
3. **Safari → Ayarlar → Uzantılar → Kelebek** seçeneğini etkinleştirin ve kullanacağınız sitelere erişim izni verin. Profil kullanıyorsanız uzantıyı ilgili profil için etkinleştirin.
4. Masaüstünde **Kelebek → Ayarlar → Safari eşleştirme kodunu kopyala**. Safari araç çubuğunda Kelebek simgesini açıp kodu yapıştırın ve **Eşleştir**’e basın. İndirme sırasında Kelebek açık kalmalıdır; menü çubuğunda arka planda çalışabilir.
5. Videoyu oynatın, **Videoyu İndir**’e basın ve kaliteyi seçin. MP4/WebM, dinamik HTML5 ve site adresleri için ortak Chrome oynatıcı kodu kullanılır. Safari’de belgeye ait Resource Timing kayıtlarındaki MP4/WebM/HLS/DASH adresleri ek adaydır. Site veya tarayıcı bu kayıtları gizleyebilir. Yerel video tam ekranı ve DRM korumalı içerikler sınırlıdır.

Safari JavaScript’i yalnızca kendi yerel uzantı işleyicisine Native Messaging ile ulaşır. İşleyici 127.0.0.1:49736 üzerinden masaüstüne bağlanır. İletiler eşleştirme anahtarıyla ChaCha20-Poly1305 kullanılarak şifrelenir ve doğrulanır; yeniden oynatılan istekler reddedilir. Eşleştirme anahtarını kimseyle paylaşmayın. Masaüstünde Safari eşleştirmesi açılıncaya kadar bağlantı noktası dinlenmez. Chrome kendi sabit kimlikli Native Messaging kanalını kullanır.

### Ücretsiz Apple hesabı ve yerel derleme

- Kişisel Mac’te geliştirici testi için ücretli üyelik gerekmez. Bu pakette App Groups ve ücretli takım sertifikası kullanılmaz. Safari geliştirme ayarıyla ad hoc test yapılabilir.
- Yerelde Xcode’u açıp ilk kurulumu tamamlayın. Proje klasöründe `xcrun --find swiftc`, ardından `bash scripts/package-mac.sh` çalıştırın. Çıktı `build/Kelebek-0.2.0-macOS-arm64.pkg`. Uyumlu bir Apple Development kimliğiniz varsa `KELEBEK_SIGN_ID` ile seçebilirsiniz. Personal Team hesabı App Store, TestFlight, Developer ID genel dağıtımı ve noter onayı yetkisi sağlamaz.
- Apple kaynakları: [Safari’de yerel geliştirme ve imzasız uzantı ayarı](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension) · [Safari yerel mesajlaşması](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension) · [Dağıtım](https://developer.apple.com/documentation/safariservices/distributing-your-safari-web-extension) · [Hesap ve üyelik](https://developer.apple.com/support/compare-memberships/).

## Lisanslar

Youwee’nin MIT lisanslı site eşleştirme ve adres normalleştirme kodları kullanılmıştır; telif bildirimi ve MIT lisansı projede ve eklentide bulunur. Youwee kurulumu gerekmez. yt-dlp kaynak kodu Unlicense ile yayımlanır; dağıtılmış ikililer üçüncü taraf bileşenler içerir. FFmpeg ayrı kurulumdan çağrılır. [Youwee kaynak sürümü](https://github.com/vanloctech/youwee/tree/5fed7acda9c15795224de95582fc2ccd20e91b65) · [yt-dlp lisansları](https://github.com/yt-dlp/yt-dlp#license) · [FFmpeg lisansları](https://ffmpeg.org/legal.html).
