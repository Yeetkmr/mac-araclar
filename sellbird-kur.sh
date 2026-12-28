#!/bin/bash
# Sellbird'ü (github.com/ethanplusai/sellbird, AGPL-3.0) ~/sellbird klasörüne kurar.
# Kullanım: curl -fsSL .../sellbird-kur.sh | bash
set -euo pipefail
ana() {
  # Kurulumdan önce incelenen sürüm.
  local S=b9787e4 K="$HOME/sellbird"
  command -v git >/dev/null || { echo "git bulunamadı."; return 1; }
  export PATH="$HOME/.local/bin:$PATH"
  if ! command -v uv >/dev/null; then
    echo "1/4 Python aracı (uv) kuruluyor..."
    curl -LsSf https://astral.sh/uv/install.sh | sh
  fi
  if [ -d "$K/.git" ]; then
    echo "2/4 Sellbird zaten indirilmiş."
  elif [ -e "$K" ]; then
    echo "$K başka bir şey için kullanılıyor, dokunmadım."; return 1
  else
    echo "2/4 Sellbird indiriliyor..."
    git clone -q https://github.com/ethanplusai/sellbird "$K"
    git -C "$K" checkout -q -B kurulu "$S"
  fi
  cd "$K"
  echo "3/4 Kuruluyor (birkaç dakika sürebilir)..."
  [ -d .venv ] || uv venv -q --python 3.13 .venv
  uv pip install -q --python .venv/bin/python -e .
  mkdir -p "$HOME/.local/bin"
  ln -sf "$K/.venv/bin/sellbird" "$HOME/.local/bin/sellbird"
  echo "4/4 Claude'a bağlanıyor. Ne ekleyeceğini gösterip soracak:"
  if [ -r /dev/tty ]; then .venv/bin/sellbird connect </dev/tty || true; fi
  echo
  .venv/bin/python -c 'import importlib.metadata as m; print("Sellbird", m.version("sellbird"), "kuruldu.")'
  if command -v claude >/dev/null; then
    echo "Şimdi şunu yaz:  cd ~/sellbird && claude"
    echo "Açılınca de ki:  set up Sellbird for me"
  else
    echo "Claude Code komutu bulunamadı. Sellbird onunla çalışıyor, kurup giriş yapman gerekiyor."
  fi
}
ana
