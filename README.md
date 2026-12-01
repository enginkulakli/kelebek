# Kelebek v0.3.0

macOS Apple Silicon ve Windows x64 için Türkçe video indirme yöneticisi. Uygulama penceresinin sol altında kurulu paket sürümünü görebilirsiniz.

## Paketler

[macOS ARM64](https://github.com/enginkulakli/kelebek/actions/runs/46755121408/artifacts/15545199012) · [Windows x64](https://github.com/enginkulakli/kelebek/actions/runs/46755121408/artifacts/15544742648) · [Chrome / Edge](https://github.com/enginkulakli/kelebek/actions/runs/46755121408/artifacts/15544168603) · [Firefox](https://github.com/enginkulakli/kelebek/actions/runs/46755121408/artifacts/15545184009) · [Safari kaynakları](https://github.com/enginkulakli/kelebek/actions/runs/46755121408/artifacts/15544959561)

## Kurulum

- **macOS:** Mac artifact ZIP’ini açın, içindeki PKG’yi kurun ve `/Applications/Kelebek.app` uygulamasını açın. Eski bir Kelebek açıksa önce menü çubuğu menüsünden çıkın. Birden fazla kopya olduğunda uygulama /Applications içindeki kopyayı tarayıcı kaydı için önceliklendirir.
- **Windows:** Windows artifact ZIP’ini açın, EXE’yi çalıştırın ve Kelebek’i bir kez açın.
- **Chrome ve Edge:** Eklenti ZIP’ini açın. `chrome://extensions` veya `edge://extensions` → **Geliştirici modu** → **Paketlenmemiş öğe yükle** üzerinden klasörü seçin. Mac ve Windows’ta aynı paket kullanılır.
- **Firefox:** ZIP’in içindeki XPI’yi çıkarın. `about:debugging#/runtime/this-firefox` → **Geçici eklenti yükle** üzerinden XPI’yi seçin. Normal Firefox sürümünde kalıcı kurulum için Mozilla imzası gerekir; bu XPI imzasızdır. Geçici kurulum tarayıcı kapanınca kaldırılır. [Mozilla kılavuzu](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Temporary_Installation_in_Firefox)
- **Safari:** Eklenti Mac PKG’ye gömülüdür. Safari 17 ve üzerinde **Ayarlar → Gelişmiş → Web geliştiricileri için özellikleri göster**, ardından **Ayarlar → Geliştirici → İmzasız uzantılara izin ver**. **Ayarlar → Uzantılar → Kelebek** ve site iznini etkinleştirin. Kelebek → **Ayarlar → Safari eşleştirme kodunu kopyala** ve Safari araç çubuğundaki Kelebek simgesine yapıştırın. Ayrı Safari artifact’i eklenti kaynakları içindir; masaüstü bağlantısı için gömülü uzantıyı kullanın.

Safari’nin imzasız uzantı izni tamamen kapatıldığında sıfırlanır. Personal Team ile yerel geliştirme ve test yapılabilir. Kalıcı dağıtım için uygun Apple sertifikaları gerekir. İmzalama makinesinde `KELEBEK_SIGN_ID`, `KELEBEK_INSTALLER_ID` ve `KELEBEK_NOTARY_PROFILE` ile `scripts/package-mac.sh` çalıştırıldığında Developer ID ve noter onayı yolu kullanılır. Varsayılan Actions paketi ad hoc imzalıdır. [Safari geliştirici kurulumu](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension)

## İndirmeler ve tanılama

- URL’yi **Bağlantıdan İndir** ekranına yapıştırın, gerçek kalite listesinden seçim yapın. Videonun üstündeki **Videoyu İndir** düğmesi de aynı akışı kullanır. Görev ID’si kayıtlı kuyruktan geldikten sonra başarı gösterilir, ardından kuyruk durumu izlenir.
- Mevcut geçmiş aynı veri dizininde kalır. Bozuk veya okunamayan geçmişin üzerine yazılmaz. Finder ve Dosya Gezgini mutlak çıktı yolunu kullanır. Eski kayıtlar için uygun klasörde dosya adı doğrulanır; birden fazla aday olduğunda elle seçim gerekir. Tahmini eşleşmeden dosya silinmez.
- **Duraklat**, **Devam Ettir**, **Yeniden Başlat** ve iki silme seçeneği kullanılabilir. Tamamlanan indirmeye çift tıklayınca dosya yöneticisi dosyayı seçer.
- **Ayarlar** tarayıcı kaydı, Safari servis durumu ve geçmiş hatasını ayrı gösterir. Mac günlüğü `~/Library/Application Support/Kelebek/kelebek.log`, Windows günlüğü `%LOCALAPPDATA%\Kelebek\Veriler\kelebek.log`. Safari servisi hata sonrası yeniden bağlanmayı dener.
- Kelebek güncel sabitlenmiş yt-dlp (2026.11.23) kullanır. YouTube çözümlemesi için Deno, ayrı video ve ses akışlarını birleştirmek için FFmpeg gerekebilir. Mac’te Homebrew konumları ve PATH, Windows’ta PATH kullanılır. Tarayıcı çerezleri veya giriş bilgileri otomatik aktarılmaz. [yt-dlp JavaScript gereksinimleri](https://github.com/yt-dlp/yt-dlp/wiki/EJS)

## Lisanslar

Youwee’nin MIT lisanslı site eşleştirme ve adres normalleştirme kodları kullanılmıştır; telif bildirimi ve MIT lisansı projede ve eklentide bulunur. Youwee kurulumu gerekmez. yt-dlp kaynak kodu Unlicense ile yayımlanır; dağıtılmış ikililer üçüncü taraf bileşenler içerir. FFmpeg ayrı kurulumdan çağrılır. [Youwee kaynak sürümü](https://github.com/vanloctech/youwee/tree/5fed7acda9c15795224de95582fc2ccd20e91b65) · [yt-dlp lisansları](https://github.com/yt-dlp/yt-dlp#license) · [FFmpeg lisansları](https://ffmpeg.org/legal.html).


## Test sonuçları

| Deneme | Sonuç |
|---|---|
| Mac doğrudan MP4 | Başarılı. Herkese açık MDN MP4 dosyası gerçek masaüstü motoruyla indirildi. URL yapıştırma ve kurulum kullanıcının Mac’inde elle doğrulanmayı bekliyor. |
| Firefox Mac ve Windows | Başarılı. Gerçek Firefox’a XPI geçici yüklendi; video algılama, kalite düğmesi, Native Messaging, kuyruk ve kaynakla bayt eşitliği doğrulandı. |
| Chrome ve Edge | Başarılı, macOS Chromium üzerinde ortak MV3 paketi uçtan uca geçti. Markalı Chrome ve Edge kurulumları ile Windows’taki Chromium yolu ayrıca doğrulanmadı. |
| YouTube ve Shorts | Başarısız. GitHub makinesinde YouTube giriş/bot doğrulaması istedi. DRM tespit edilmedi; oturum veya çerez kullanılmadı. |
| X, TikTok, Facebook, Instagram Reels | Başarılı. yt-dlp gerçek kaynaklardan test modunda sınırlı video aktarımı yaptı. Tam dosya ve tarayıcı üstü siteye özgü akışlar ayrıca doğrulanmadı. |
| HLS ve DASH | Başarılı. Kontrollü HTTP sunucusundan gerçek Kelebek motoruyla indirilen iki çıktı FFmpeg üzerinden ses ve görüntüyle doğrulandı. |
| Safari | SafariServices gerçek Safari’den uzantıyı devre dışı olarak tanıdı. Safari WebDriver oturumu açılamadı. WebKit’te test bağlantısıyla oynatıcıdan gerçek yerel Swift işleyicisine, şifreli köprüye, kalıcı kuyruğa ve dosya indirmeye kadar akış geçti. Etkin gerçek Safari profilinde uçtan uca aktarım doğrulanmadı. |
| Geçmiş, Ayarlar ve Finder | Başarılı. Yeni tamamlanan dosya, eski kayıtta isim/kaliteyle arama, bulunamayan dosya, bozuk geçmişin korunması ve bir tarayıcı kayıt hatasının diğerlerini etkilememesi test edildi. Fiziksel Mac geçmişi okunmadı. |
| Duraklatma, silme ve kuyruk | Başarılı. Mac’te ağ kesintisi, HTTP Range, oturumlar arası devam, seçime göre silme, kuyruk ve çift tıklama çalıştı. Windows işçi süreci durdurma ve devam ile yeni dosyanın Explorer yolunu seçme geçti. Eski Windows kaydının elle kontrolü bekliyor. |
| Sürüm | Mac uygulama ve Safari paketi 0.3.0; Windows EXE ve arayüz sürüm kaynağı 0.3.0. Kullanıcının fiziksel cihazlarında sol alt gösterim ayrıca gözlemlenmedi. |

[Ayrıntılı Actions çıktısı](https://github.com/enginkulakli/kelebek/actions/runs/46755121408) · [Gerçek kaynak testlerinin JSON raporu](https://github.com/enginkulakli/kelebek/actions/runs/46755121408/artifacts/15544638179)

### Mac’inizde ilk kontrol

Eski Kelebek kopyaları açıksa kapatın ve /Applications içindeki yeni uygulamayı açın. Sol alttaki v0.3.0 yazısını ve Ayarlar’daki tarayıcı durumunu kontrol edin. Ardından önce Firefox’ta kısa bir video, sonra daha önce indirdiğiniz bir dosyada Finder’da Göster ve son olarak Safari’de bir indirme deneyin. Tarayıcı onay mesajından sonra görev Kelebek’in **İndirilenler** ekranında görünmelidir; hızlı bir dosya doğrudan **Tamamlananlar** listesine geçebilir.
