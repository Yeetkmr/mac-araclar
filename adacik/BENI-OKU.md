# Adacık

Çentiksiz Mac'ler için menü çubuğunun ortasında duran müzik adacığı. macOS 14 ve üstü.

## Kurulum
Terminal'de: `bash kur.sh` (bu klasörün içinden)

## Kullanım
- Tıkla: açılır. Boş yere tıkla ya da fareyi uzaklaştır: kapanır.
- Birden fazla uygulama çalıyorsa açılan bölümde sağ alttaki simgelerden geç.
- İki parmakla sola kaydır: sonraki şarkı. Sağa kaydır: önceki.
- Dosyayı ekranın üst ortasına sürükle: raf açılır, bırak. Oradan istediğin yere sürükle. × yalnızca raftan çıkarır.
- Arsenal ya da Fenerbahçe oynarken skor solda belirir. Ayarlardaki Dene düğmesi örnek gösterir.
- ⌃⌘A: çalışma sayacını başlatır, yeniden basınca duraklatır. Kenardaki halka süreyi gösterir.
- Pano'da biriken kelimeleri ara ara sorar. Çalışma sürerken sormaz.
- Kapağa tıkla: çalan uygulama açılır.
- Açılan bölümde sağ üstteki dişli ya da sağ tık: Renkler penceresi, açılışta başlatma, çıkış.
- Müzik yokken ayarlar için: Spotlight'ta Adacık yazıp yeniden aç.
- Duraklatınca 2 dakika sonra, müzik kapanınca hemen kaybolur. Tam ekranda görünmez.

## Kaldırma
Ayarlardan çık, `~/Applications/Adacik.app` dosyasını sil.

## Yapı
- `Kaynak/`: uygulama (Swift)
- `Yardimci/mediaremote-adapter/`: çalan şarkıyı okuyan açık kaynak araç, ungive, BSD-3-Clause, sürüm 9e9dcbe. `players.m` ile `players`, `sendto` ve `release` komutları bizim ekimiz (hedefli komut yöntemi: github.com/3x-haust/Orbit, MIT)
