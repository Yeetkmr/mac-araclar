#!/bin/bash
# Son sürümü indirip üç uygulamayı da kurar. Kullanım: curl -fsSL .../guncelle.sh | bash
ana() {
  local K="$HOME/Downloads/mac-araclar" G T
  mkdir -p "$K" || { echo "Klasör açılamadı: $K"; return 1; }
  G="$K/son-guncelleme.txt"
  T=$(mktemp -d)
  {
    date
    echo "İndiriliyor..."
    if curl -fsSL --retry 3 "https://codeload.github.com/Yeetkmr/mac-araclar/tar.gz/refs/heads/main" -o "$T/p.tgz" \
       && tar -xzf "$T/p.tgz" --strip-components=1 -C "$K"; then
      bash "$K/kur.sh"
      echo "Kurulu sürümler:"
      for u in Adacik Pano Raptiye; do
        echo "  $u $(defaults read "$HOME/Applications/$u.app/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo yok)"
      done
    else
      echo "İndirilemedi. İnternet bağlantını kontrol edip yeniden dene."
    fi
  } 2>&1 | tee "$G"
  rm -rf "$T"
}
ana </dev/null
