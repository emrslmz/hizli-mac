<p align="center"><img src="assets/icon.png" width="128" alt="HızlıMac simgesi"></p>
<h1 align="center">HızlıMac</h1>
<p align="center">Mac'ini neyin yorduğunu gösteren ve düzeltmene yardım eden küçük bir menü çubuğu uygulaması.<br><a href="README.md">English</a></p>

<p align="center"><img src="assets/screenshot.tr.png" width="360" alt="HızlıMac paneli, örnek verilerle"></p>

## Ne yapar?

<img src="assets/runner.png" width="128" align="right" alt="Arkasında şimşekle koşan laptop">

- **Gerekeni gösterir.** Isı, fan, bellek, boş disk, indirme ve yükleme hızı.
- **Durumu menü çubuğunda gösterir.** İşlemci sıcaklığını, fan modunu ve bellek kullanımını görürsün.
- **Fanı kontrol eder.** Otomatik ya da Full seçersin. Mac ya da ekranı uykuya geçince Full, Otomatik'e döner.
- **Tek düğmeyle temizler.** Çalışırken ilerleme çubuğu, sonunda boş disk ve dolu bellek için önce/sonra. Boşta bekleyen Gradle ve Kotlin süreçlerini de kapatır.
- **Localhost'ları kapatır.** Geliştirme sunucularını portu ve klasörüyle listeler, bağlı bir şey olup olmadığını yazar.
- **Emülatörleri kapatır.** Açık iOS simülatörleri ve Android emülatörleri.
- **Ağır uygulamaları kapatır.** En çok bellek kullanan dört uygulama, alt süreçleriyle birlikte.
- **Ekran kartını değiştirir.** İki ekran kartlı Intel MacBook Pro'larda dişli menüsünden daha serin olan entegre kartta kalabilirsin.

Takip yok, internete bağlanmaz. Arayüz Türkçe ve İngilizce.

## Kurulum

macOS 14 ya da üstü gerekir.

### İndirerek

1. [Son sürümden](https://github.com/emrslmz/hizli-mac/releases/latest) `HizliMac.zip` dosyasını indir ve aç.
2. `HizliMac.app`'i Uygulamalar klasörüne taşı ve aç.
3. Uygulama Apple tarafından onaylanmadığı için macOS ilk seferde engeller. **Sistem Ayarları → Gizlilik ve Güvenlik**'e gir, aşağı in ve **Yine de Aç**'a bas.

### Kendin derleyerek

Bu yolda macOS uyarısı çıkmaz. Xcode Komut Satırı Araçları gerekir (`xcode-select --install`).

```sh
git clone https://github.com/emrslmz/hizli-mac.git
cd hizli-mac
./build.sh
open ~/Applications/HizliMac.app
```

### İlk açılış

Fanı olan Mac'lerde uygulama bir kez şifreni ister ve küçük bir yardımcı kurar, çünkü macOS fan kontrolüne yalnızca root yetkisiyle izin verir. Vazgeçersen fan ve ekran kartı kontrolü dışında her şey çalışır.

## Uyumluluk

| | Intel | Apple silicon (M serisi) |
|---|---|---|
| Temizlik, bellek, uygulama kapatma | Evet | Evet |
| İşlemci sıcaklığı | Evet | Çalışması beklenir, gerçek cihazda denenmedi |
| Fan kontrolü | Evet | Deneysel, gerçek cihazda denenmedi |
| Ekran kartı seçimi | İki ekran kartlı Mac'ler | Gerekmez |

2019 16 inç MacBook Pro ve macOS 15 ile geliştirildi ve denendi. M serisi Mac'in varsa modelini ve şu komutun çıktısını [issue olarak](https://github.com/emrslmz/hizli-mac/issues) yazarsan çok yardımcı olur:

```sh
/Applications/HizliMac.app/Contents/MacOS/HizliMac --scan
```

Çıktıda açık uygulamalarının adları da yer alır, paylaşmak istemediklerini sil.

## Ne siler?

Yalnızca yeniden oluşturulabilen önbellekleri siler, uygulaması açık olan önbelleği atlar. Dosyalar Çöp Sepeti'ne gitmez, kalıcı olarak silinir.

| Önbellek | Silinir |
|---|---|
| Projesi silinmiş Xcode derlemeleri | Her zaman |
| Homebrew indirmeleri | Her zaman |
| pip önbelleği | Her zaman |
| VS Code eklenti kurulum dosyaları | Her zaman |
| Chrome önbelleği | 1 GB'ı geçince |
| npm önbelleği | Diskte 30 GB'tan az boş yer varsa |
| Gradle derleme önbelleği | Diskte 30 GB'tan az boş yer varsa |
| Tüm Xcode derlemeleri | Diskte 30 GB'tan az boş yer varsa |

Son üçü bir sonraki derlemeyi ya da kurulumu yavaşlatır, bu yüzden yalnızca disk azaldığında, önce onay isteyen ikinci bir düğmeyle sunulur. Günlük temizlik bunlara hiç dokunmaz ve sen açana kadar kapalıdır.

## Yardımcı

Yardımcı, [`src/helper.c`](src/helper.c) içinde yaklaşık 100 satır C kodudur. Root olarak çalışır ama yalnızca dört sabit ayarı tanır: fan otomatik ya da full, ekran kartı otomatik ya da entegre. Sayı, yol ya da komut kabul etmez. Normal şekilde durduğunda fanları Apple'a geri bırakır.

## Kaldırma

Önce yardımcıyı kaldır, sonra uygulamadan çıkıp sil:

```sh
sudo sh /Applications/HizliMac.app/Contents/Resources/helper.sh uninstall
```

Kendin derlediysen uygulama `~/Applications` içindedir.

## Lisans

[MIT](LICENSE)
