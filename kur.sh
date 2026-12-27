#!/bin/bash
# Üç uygulamayı da kurar. Biri hata verirse diğerleri yine kurulur.
cd "$(dirname "$0")"
for u in adacik pano raptiye; do
  echo "== $u"
  bash "$u/kur.sh"
  echo
done
