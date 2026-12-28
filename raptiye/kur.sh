#!/bin/bash
# Raptiye'yi bu Mac'te derler ve kurar. Yönetici parolası istemez.
set -euo pipefail
cd "$(dirname "$0")"
KOK="$PWD"
HEDEF="$HOME/Applications/Raptiye.app"
KAYIT="$KOK/kurulum-kaydi.txt"
trap 'echo; echo "Kurulum tamamlanamadı. kurulum-kaydi.txt dosyasını ya da şu satırları Claude'"'"'a gönder:"; grep -E "error:|fatal" "$KAYIT" | head -20 || true; tail -5 "$KAYIT"' ERR
: > "$KAYIT"

SURUM=$(sw_vers -productVersion)
if [ "${SURUM%%.*}" -lt 14 ]; then echo "macOS 14 ya da üstü gerekiyor, sende $SURUM var."; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Önce Apple'ın geliştirici araçları gerekiyor. Açılan pencerede Yükle'ye bas,"
  echo "bitince bu komutu tekrar çalıştır."
  xcode-select --install 2>/dev/null || true
  exit 1
fi
{ sw_vers; uname -m; xcrun swiftc --version; } >> "$KAYIT" 2>&1

D="$KOK/derleme"; rm -rf "$D"
APP="$D/Raptiye.app"
mkdir -p "$APP/Contents/MacOS"

echo "1/2 Raptiye derleniyor (bir dakika sürebilir)..."
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-name Raptiye \
  "$KOK"/Kaynak/*.swift "$KOK"/../ortak/*.swift -o "$APP/Contents/MacOS/Raptiye" >> "$KAYIT" 2>&1
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Raptiye</string>
<key>CFBundleIdentifier</key><string>com.yigit.raptiye</string>
<key>CFBundleName</key><string>Raptiye</string>
<key>CFBundleDisplayName</key><string>Raptiye</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>simge</string>
<key>CFBundleShortVersionString</key><string>$(cat "$KOK/SURUM")</string>
<key>CFBundleVersion</key><string>$(cat "$KOK/SURUM")</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSPhotoLibraryUsageDescription</key><string>Raptiye shows photos from the album you pick on your desktop. They stay on this Mac.</string>
</dict></plist>
P

echo "2/2 Kuruluyor..."
mkdir -p "$APP/Contents/Resources"
cp "$KOK/simge.icns" "$APP/Contents/Resources/"
xattr -cr "$APP"
# Sabit kimlik: güncelleme sonrası macOS izinleri yeniden sormasın.
codesign --force --sign - -r='designated => identifier "com.yigit.raptiye"' "$APP" >> "$KAYIT" 2>&1
mkdir -p "$HOME/Applications"
rm -rf "$HEDEF"
cp -R "$APP" "$HEDEF"
# Derleme kopyası kalırsa Spotlight aynı uygulamayı iki kez gösterir.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
rm -rf "$D"
# Finder ve Spotlight yeni simgeyi hemen görsün.
touch "$HEDEF"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HEDEF" 2>/dev/null || true
mdimport "$HEDEF" 2>/dev/null || true
# Yeniden başlatma ayrı bir oturumda: güncellemeyi başlatan uygulama kapanınca bu iş de kesilmesin.
/usr/bin/perl -MPOSIX -e 'fork && exit; POSIX::setsid(); exec @ARGV' /bin/bash -c '
  sleep 1
  pkill -x Raptiye
  for i in $(seq 25); do pgrep -x Raptiye >/dev/null || break; sleep 0.2; done
  open "$0"
' "$HEDEF" </dev/null >/dev/null 2>&1
echo
echo "Raptiye kuruldu. Yeni not ⌃⌘N, fotoğraf ⌃⌘P."
