#!/usr/bin/env bash
# Kopiuje pliki danych startowych z seed/out/ do katalogów seed/ w repozytoriach usług.
#
# Użycie: seed/distribute.sh [katalog-z-repozytoriami]
# Domyślnie katalog nadrzędny repozytorium ofertownia-platform,
# czyli repozytoria usług leżą obok niego: ../ofertownia-<usługa>.
set -euo pipefail

seed_dir="$(cd "$(dirname "$0")" && pwd)"
base_dir="${1:-$(cd "$seed_dir/../.." && pwd)}"
services="offers applications candidates notifications"

if [ ! -d "$base_dir" ]; then
  echo "Nie ma katalogu $base_dir." >&2
  exit 1
fi

for svc in $services; do
  if [ ! -f "$seed_dir/out/$svc-seed.json" ]; then
    echo "Brak pliku seed/out/$svc-seed.json. Najpierw uruchom: python3 seed/generate.py" >&2
    exit 1
  fi
done

copied=0
for svc in $services; do
  repo="$base_dir/ofertownia-$svc"
  if [ ! -d "$repo" ]; then
    echo "pomijam ofertownia-$svc: nie ma katalogu $repo"
    continue
  fi
  mkdir -p "$repo/seed"
  cp "$seed_dir/out/$svc-seed.json" "$repo/seed/$svc-seed.json"
  echo "ofertownia-$svc: zapisano seed/$svc-seed.json"
  copied=$((copied + 1))
done

echo "Skopiowane pliki: $copied z 4."
