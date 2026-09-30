#!/usr/bin/env bash
# Porównuje kopie kontraktów w repozytoriach usług z oryginałami.
#
# Każdy plik contracts/consumed/<usługa>/<plik> w dowolnym repozytorium ofertownia-* musi być
# identyczny z ofertownia-<usługa>/contracts/provided/<plik>. Różnice są wypisywane jako diff.
#
# Użycie: scripts/check-contracts.sh [katalog-z-repozytoriami]
# Domyślnie katalog nadrzędny tego repozytorium. Kod wyjścia 1, gdy którakolwiek kopia się różni
# albo jej oryginału nie ma.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
base_dir="${1:-$(cd "$script_dir/../.." && pwd)}"

if [ ! -d "$base_dir" ]; then
  echo "Nie ma katalogu $base_dir." >&2
  exit 1
fi

repos_found=0
checked=0
mismatched=0

for consumer_dir in "$base_dir"/ofertownia-*; do
  [ -d "$consumer_dir" ] || continue
  repos_found=$((repos_found + 1))
  consumer=$(basename "$consumer_dir")
  consumed_dir="$consumer_dir/contracts/consumed"
  [ -d "$consumed_dir" ] || continue

  copies=$(cd "$consumed_dir" && find . -type f ! -name '.*' | sed 's|^\./||' | LC_ALL=C sort)
  [ -n "$copies" ] || continue

  while IFS= read -r relative; do
    provider=${relative%%/*}
    file=${relative#*/}
    if [ "$provider" = "$relative" ]; then
      echo "✘ $consumer/contracts/consumed/$relative: plik powinien leżeć w katalogu usługi (consumed/<usługa>/)"
      mismatched=$((mismatched + 1))
      continue
    fi
    copy="$consumed_dir/$relative"
    original="$base_dir/ofertownia-$provider/contracts/provided/$file"
    label="$consumer/contracts/consumed/$relative"
    checked=$((checked + 1))

    if [ ! -f "$original" ]; then
      echo "✘ $label: brak oryginału ofertownia-$provider/contracts/provided/$file"
      mismatched=$((mismatched + 1))
    elif cmp -s "$original" "$copy"; then
      echo "✔ $label"
    else
      echo "✘ $label różni się od ofertownia-$provider/contracts/provided/$file:"
      diff -u "$original" "$copy" | sed 's/^/    /' || true
      mismatched=$((mismatched + 1))
    fi
  done <<EOF_COPIES
$copies
EOF_COPIES
done

if [ "$repos_found" -eq 0 ]; then
  echo "W katalogu $base_dir nie ma repozytoriów ofertownia-*." >&2
  exit 1
fi

echo
echo "Sprawdzone kopie: $checked, niezgodne: $mismatched."
if [ "$mismatched" -gt 0 ]; then
  echo "Kopię w contracts/consumed/ zastąp aktualnym plikiem z repozytorium usługi, która go udostępnia."
  exit 1
fi
