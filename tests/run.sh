#!/usr/bin/env bash
# Testy ofertownia.sh i skryptów pomocniczych.
#
# Wszystko dzieje się w katalogu tymczasowym: lokalne repozytoria (file://) zamiast GitHuba,
# atrapy gh, docker, dotnet, curl, claude i date na początku PATH, osobny HOME i TMPDIR, wejście
# z /dev/null. Prawdziwy ~/ofertownia, GitHub, Docker, Jira i usługi na localhost nie są używane.
#
# Użycie: tests/run.sh
#   KEEP_SANDBOX=1 tests/run.sh   zostawia katalog tymczasowy do obejrzenia
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SCRIPT="$ROOT/ofertownia.sh"

# Klucze zadań w projekcie Jiry, z którymi pracuje ofertownia.sh.
PROJECT_KEY="OFT"
K3="$PROJECT_KEY-3"
K5="$PROJECT_KEY-5"
K7="$PROJECT_KEY-7"
K8="$PROJECT_KEY-8"
K9="$PROJECT_KEY-9"
K10="$PROJECT_KEY-10"

REAL_HOME="$HOME"
REAL_PYTHON="$(command -v python3)"
FAKE_REAL_DATE="$(command -v date)"
export FAKE_REAL_DATE
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/ofertownia-testy.XXXXXX")"
SANDBOX="$(cd "$SANDBOX" && pwd -P)"

finish() {
  if [ "${KEEP_SANDBOX:-0}" = "1" ]; then
    echo "Katalog testów: $SANDBOX"
  else
    rm -rf "$SANDBOX"
  fi
}
trap finish EXIT

if git -C "$SANDBOX" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "Katalog tymczasowy $SANDBOX leży w repozytorium git. Ustaw inny TMPDIR." >&2
  exit 1
fi

export HOME="$SANDBOX/home"
export OFERTOWNIA_HOME="$HOME/ofertownia"
export OFERTOWNIA_UPSTREAM="file://$SANDBOX/upstream"
export OFERTOWNIA_GITHUB="file://$SANDBOX/github"
export OFERTOWNIA_WAIT_SECONDS=5
export TMPDIR="$SANDBOX/tmp"
export PATH="$SANDBOX/bin:$PATH"
export FAKE_GH_ROOT="$SANDBOX/github"
export FAKE_GH_LOGIN="tester"
export FAKE_GH_LOG="$SANDBOX/gh.log"
export FAKE_DOCKER_LOG="$SANDBOX/docker.log"
export FAKE_DOTNET_LOG="$SANDBOX/dotnet.log"
export FAKE_CURL_LOG="$SANDBOX/curl.log"
export FAKE_CLAUDE_LOG="$SANDBOX/claude.log"
export PYTHONDONTWRITEBYTECODE=1
export GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME CLAUDE_CONFIG_DIR OFERTOWNIA_COMPOSE GIT_DIR GIT_WORK_TREE
unset ATLASSIAN_SITE ATLASSIAN_EMAIL ATLASSIAN_API_TOKEN FAKE_GH_INVITATIONS FAKE_CURL_UP FAKE_CURL_BODY FAKE_CLAUDE_PLUGINS FAKE_TODAY

case "$OFERTOWNIA_HOME" in
  "$SANDBOX"/*) ;;
  *)
    echo "OFERTOWNIA_HOME poza katalogiem testów, przerywam." >&2
    exit 1
    ;;
esac
[ "$OFERTOWNIA_HOME" != "$REAL_HOME/ofertownia" ] || exit 1

mkdir -p "$HOME" "$TMPDIR" "$SANDBOX/bin" "$SANDBOX/logs" "$SANDBOX/upstream" "$SANDBOX/github" "$SANDBOX/work"
cp "$ROOT"/tests/fakes/* "$SANDBOX/bin/"
chmod +x "$SANDBOX/bin/"*

git config --global user.name "Test"
git config --global user.email "test@example.test"
git config --global advice.detachedHead false
git config --global init.defaultBranch main

TODAY="$(date +%Y-%m-%d)"
REPOS="offers applications candidates notifications web platform"

# ---------------------------------------------------------------- pomocnicze

fail() {
  echo "$*" >&2
  if [ -n "${OUT:-}" ]; then
    echo "--- wynik komendy (kod ${CODE:-?}):" >&2
    printf '%s\n' "$OUT" | tail -n 25 >&2
  fi
  return 1
}

# run_in <katalog> <wejście> <argumenty...>: uruchamia skrypt, ustawia OUT i CODE.
run_in() {
  local dir="$1" input="$2"
  shift 2
  set +e
  OUT="$(cd "$dir" && printf '%s' "$input" | "$SCRIPT" "$@" 2>&1)"
  CODE=$?
  set -e
}
run_script() { run_in "$SANDBOX" "$@"; }

expect_code() { [ "$CODE" -eq "$1" ] || fail "kod wyjścia $CODE, oczekiwano $1"; }
expect_out() {
  case "$OUT" in
    *"$1"*) ;;
    *) fail "brak w wyniku: $1" ;;
  esac
}
expect_no_out() {
  case "$OUT" in
    *"$1"*) fail "nieoczekiwane w wyniku: $1" ;;
  esac
}
expect_eq() { [ "$1" = "$2" ] || fail "${3:-wartość}: '$1', oczekiwano '$2'"; }
expect_file() { [ -e "$1" ] || [ -L "$1" ] || fail "brak: $1"; }
expect_no_file() { [ ! -e "$1" ] && [ ! -L "$1" ] || fail "nie powinno istnieć: $1"; }

env_value() { sed -n "s/^$1=//p" "$2" | tail -n 1; }
# Liczba linii wyniku, które zawierają tekst $1.
count_out() { printf '%s\n' "$OUT" | awk -v want="$1" 'index($0, want) { n++ } END { print n + 0 }'; }
# Podsumowanie setup: wszystko po nagłówku „== Podsumowanie”.
setup_summary() { printf '%s\n' "${OUT#*== Podsumowanie}"; }
# Bez potoków do grep -q: przy pipefail wczesne wyjście grepa może dać fałszywy błąd.
PASSWORD_RE='^LOKALNE_HASLO_[A-Za-z0-9]{12}$'
is_local_password() { [[ $1 =~ $PASSWORD_RE ]]; }
# shellcheck disable=SC2012  # stat ma inne opcje na macOS i na Linuksie
is_private_file() { [ "$(ls -l "$1" | cut -c1-10)" = "-rw-------" ]; }
service_envs() {
  local svc
  for svc in offers applications candidates notifications; do
    cat "$OFERTOWNIA_HOME/ofertownia-$svc/.env"
  done
}
set_env_value() {
  awk -v key="$1" -v value="$2" 'index($0, key "=") == 1 { print key "=" value; next } { print }' "$3" >"$3.tmp"
  mv "$3.tmp" "$3"
}

# Odcisk stanu katalogu: pliki z treścią (bez .git), stan gita, plik opisu klonu i remote'y.
dir_state() {
  (
    cd "$1"
    find . -path ./.git -prune -o -type f -exec cksum {} + | LC_ALL=C sort
    find . -path ./.git -prune -o -type l -print | LC_ALL=C sort
    git status --porcelain --ignored 2>/dev/null || true
    git rev-parse HEAD 2>/dev/null || true
    git symbolic-ref -q HEAD 2>/dev/null || true
    cat .git/ofertownia-klon 2>/dev/null || true
    git remote -v 2>/dev/null || true
  ) | cksum
}

# run_printed_command <tekst>: uruchamia pierwszą komendę „cd …” z wyniku skryptu, która zawiera <tekst>,
# tak jak po wklejeniu jej do terminala.
run_printed_command() {
  local line
  line="$(printf '%s\n' "$OUT" | awk -v want="$1" '{ sub(/^[ \t]+/, "") } /^cd / && index($0, want) && !found { print; found = 1 }')"
  [ -n "$line" ] || fail "brak komendy do wklejenia z: $1"
  (cd "$SANDBOX" && bash -c "$line") >"$SANDBOX/logs/komenda.log" 2>&1 ||
    fail "komenda nie zadziałała: $line"$'\n'"$(cat "$SANDBOX/logs/komenda.log")"
}

upstream_bare() { printf '%s/upstream/ofertownia-%s.git\n' "$SANDBOX" "$1"; }
private_bare() { printf '%s/github/%s/ofertownia-%s.git\n' "$SANDBOX" "${2:-tester}" "$1"; }
work_repo() { printf '%s/work/ofertownia-%s\n' "$SANDBOX" "$1"; }
clone_dir() { printf '%s/klony/%s/%s\n' "$OFERTOWNIA_HOME" "$1" "$2"; }

make_upstream() {
  local name="$1" work
  work="$(work_repo "$name")"
  git init -q "$work"
  git -C "$work" symbolic-ref HEAD refs/heads/main
  mkdir -p "$work/.claude" "$work/.plans" "$work/src"
  printf '# ofertownia-%s\n' "$name" >"$work/README.md"
  printf '.env\nbin/\nobj/\n' >"$work/.gitignore"
  printf '{}\n' >"$work/.claude/settings.json"
  : >"$work/.plans/.gitkeep"
  printf 'pierwsza wersja\n' >"$work/src/app.txt"
  printf 'stary plik\n' >"$work/src/old.txt"
  if [ "$name" = "platform" ]; then
    cp "$ROOT/.env.example" "$ROOT/compose.yaml" "$ROOT/compose.build.yaml" "$work/"
  fi
  git -C "$work" add -A
  git -C "$work" commit -q -m "Initial commit"
  git clone -q --bare "$work" "$(upstream_bare "$name")"
}

# push_branch <repo> <gałąź>: commit na nowej gałęzi z main, wysłany do upstream.
# Zmiany w plikach przekazuje funkcja $3 wywołana w katalogu roboczym.
push_branch() {
  local work
  work="$(work_repo "$1")"
  git -C "$work" checkout -q -b "$2" main
  (cd "$work" && "$3")
  git -C "$work" add -A
  git -C "$work" commit -q -m "Change on $2"
  git -C "$work" push -q "$(upstream_bare "$1")" "$2"
  git -C "$work" checkout -q main
}

change_plan() { printf 'Plan zmian\n' >.plans/plan.md; }
change_bulk() { printf 'zmiana etapów\n' >src/bulk.txt; }
change_notes() { printf 'notatki\n' >src/notes.txt; }
change_backup_plan() { printf '# Plan\n\n1. Endpointy\n' >".plans/$K5.md"; }
change_backup_impl() {
  printf 'druga wersja\n' >src/app.txt
  printf 'statystyki\n' >src/stats.txt
  rm src/old.txt
}

for name in $REPOS; do
  make_upstream "$name"
done
push_branch offers "$K7/plan" change_plan
push_branch applications "$K8/bulk-stage-change" change_bulk
push_branch applications "zapas/$K5-plan" change_backup_plan
push_branch applications "zapas/$K5-impl" change_backup_impl

# ---------------------------------------------------------------- przypadki: narzędzia

t_help() {
  run_script "" help
  expect_code 0
  expect_out "Użycie: ./ofertownia.sh <komenda>"
  expect_out "fixtures reset"
  run_script ""
  expect_code 0
  expect_out "Użycie: ./ofertownia.sh <komenda>"
  run_script "" nieznana
  expect_code 1
  expect_out "Nieznana komenda: nieznana"
}

t_portability() {
  local files hits
  files="$ROOT/ofertownia.sh $ROOT/seed/distribute.sh $ROOT/scripts/check-contracts.sh $(printf '%s ' "$ROOT"/tests/fakes/*)"
  # Konstrukcje bash 4+ i opcje dostępne tylko w narzędziach GNU (macOS ma bash 3.2 i narzędzia BSD).
  # shellcheck disable=SC2086
  hits="$(grep -nE 'declare -[An]|local -[An]|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)|\|&|&>>|wait -n|coproc|readlink -f|date -d|sed -i|cp --parents|(^|[^a-z_])timeout |stat -c|grep -P|xargs -r|(^|[^a-z_])realpath |sort -V|EPOCHSECONDS|\[-1\]\}' $files | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
  [ -z "$hits" ] || fail "konstrukcje nieprzenośne:"$'\n'"$hits"
}

t_python_unit_tests() {
  OUT="$(cd "$ROOT" && python3 -m unittest discover -s tests -p 'test_*.py' 2>&1)" || {
    CODE=$?
    fail "testy Pythona nie przeszły"
  }
}

t_jira_dry_run() {
  local out="$SANDBOX/jira-dry-run.json"
  OUT="$(python3 "$ROOT/scripts/jira_seed.py" --dry-run --out "$out" 2>&1)" || fail "dry-run zakończony błędem"
  python3 - "$out" "$ROOT/tests/expected/jira-9-description.json" "$K9" <<'PY' || fail "dry-run różni się od oczekiwanego ADF"
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
expected = json.load(open(sys.argv[2], encoding="utf-8"))
issues = {issue["key"]: issue for issue in data["issues"]}
assert len(data["issues"]) == 11, len(data["issues"])
assert issues[sys.argv[3]]["request"]["fields"]["description"] == expected
PY
}

t_distribute_seed() {
  local base="$SANDBOX/dystrybucja" svc
  mkdir -p "$base/ofertownia-offers" "$base/ofertownia-applications" "$base/ofertownia-candidates"
  set +e
  OUT="$("$ROOT/seed/distribute.sh" "$base" 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  for svc in offers applications candidates; do
    cmp -s "$ROOT/seed/out/$svc-seed.json" "$base/ofertownia-$svc/seed/$svc-seed.json" ||
      fail "plik $svc-seed.json różni się od seed/out"
  done
  expect_no_file "$base/ofertownia-notifications"
  expect_out "pomijam ofertownia-notifications"
}

t_check_contracts() {
  local base="$SANDBOX/kontrakty"
  mkdir -p "$base/ofertownia-offers/contracts/provided" "$base/ofertownia-applications/contracts/consumed/offers" \
    "$base/ofertownia-web/contracts/consumed/applications" "$base/ofertownia-applications/contracts/provided"
  printf 'openapi: 3.1.0\n' >"$base/ofertownia-offers/contracts/provided/openapi.yaml"
  cp "$base/ofertownia-offers/contracts/provided/openapi.yaml" "$base/ofertownia-applications/contracts/consumed/offers/"
  printf 'a: 1\n' >"$base/ofertownia-applications/contracts/provided/statistics.yaml"
  cp "$base/ofertownia-applications/contracts/provided/statistics.yaml" "$base/ofertownia-web/contracts/consumed/applications/"
  set +e
  OUT="$("$ROOT/scripts/check-contracts.sh" "$base" 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "Sprawdzone kopie: 2, niezgodne: 0."

  printf 'a: 2\n' >"$base/ofertownia-web/contracts/consumed/applications/statistics.yaml"
  set +e
  OUT="$("$ROOT/scripts/check-contracts.sh" "$base" 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "+a: 2"

  cp "$base/ofertownia-applications/contracts/provided/statistics.yaml" "$base/ofertownia-web/contracts/consumed/applications/"
  printf 'x\n' >"$base/ofertownia-web/contracts/consumed/applications/brak.yaml"
  set +e
  OUT="$("$ROOT/scripts/check-contracts.sh" "$base" 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "brak oryginału ofertownia-applications/contracts/provided/brak.yaml"
}

# ---------------------------------------------------------------- przypadki: setup

t_setup_needs_confirmation() {
  run_script "n" setup --bez-jiry --bez-dockera
  expect_code 1
  expect_out "Przerwano"
  expect_no_file "$OFERTOWNIA_HOME"
  if grep -q "repo create" "$FAKE_GH_LOG"; then fail "utworzono repozytorium bez potwierdzenia"; fi
}

t_setup_creates_everything() {
  local name dir env_file key value values="" svc expected
  run_script "t" setup --bez-jiry --bez-dockera
  expect_code 0
  expect_out "Następny krok: ./ofertownia.sh check"
  # Podsumowanie to liczby, a nie drugi raz cały przebieg.
  expect_out "Zrobione: 44, pominięte (już gotowe): 2, nieudane: 0."
  expect_eq "$(count_out "utworzono prywatne repozytorium tester/ofertownia-offers")" "1" "linie o utworzeniu repozytorium"
  case "$(setup_summary)" in
    *"✔"* | *"–"*) fail "podsumowanie powtarza kroki" ;;
  esac
  for name in $REPOS; do
    dir="$OFERTOWNIA_HOME/ofertownia-$name"
    expect_file "$dir/.git"
    expect_eq "$(git -C "$dir" remote get-url origin)" "$OFERTOWNIA_GITHUB/tester/ofertownia-$name.git" "origin $name"
    expect_eq "$(git -C "$dir" remote get-url upstream)" "$OFERTOWNIA_UPSTREAM/ofertownia-$name.git" "upstream $name"
    expect_eq "$(git -C "$dir" remote get-url --push upstream)" "no-push" "push upstream $name"
    expect_eq "$(git -C "$(private_bare "$name")" rev-parse main)" "$(git -C "$(upstream_bare "$name")" rev-parse main)" "main w kopii $name"
    expect_eq "$(git -C "$dir" rev-parse --abbrev-ref 'main@{upstream}')" "origin/main" "śledzona gałąź $name"
    expect_eq "$(git -C "$dir" config --get fake-gh.default)" "tester/ofertownia-$name" "gh set-default $name"
  done
  env_file="$OFERTOWNIA_HOME/ofertownia-platform/.env"
  expect_eq "$(head -n 1 "$env_file")" "$(head -n 1 "$ROOT/.env.example")" "początek .env"
  for key in POSTGRES_PASSWORD OFFERS_DB_PASSWORD APPLICATIONS_DB_PASSWORD CANDIDATES_DB_PASSWORD NOTIFICATIONS_DB_PASSWORD RABBITMQ_PASSWORD; do
    value="$(env_value "$key" "$env_file")"
    is_local_password "$value" || fail "$key ma zły format: $value"
    values="$values$value"$'\n'
  done
  expect_eq "$(printf '%s' "$values" | sort -u | wc -l | tr -d ' ')" "6" "liczba różnych haseł"
  expect_eq "$(env_value OFERTOWNIA_DATA_DAY "$env_file")" "$TODAY" "dzień D"
  is_private_file "$env_file" || fail ".env platformy powinien mieć prawa 600"
  for svc in offers applications candidates notifications; do
    expected="ConnectionStrings__Database='Host=localhost;Port=5432;Database=$svc;Username=$svc;Password=$(env_value "$(printf '%s' "$svc" | tr '[:lower:]' '[:upper:]')_DB_PASSWORD" "$env_file")'"
    expect_eq "$(cat "$OFERTOWNIA_HOME/ofertownia-$svc/.env")" "$expected" ".env usługi $svc"
    is_private_file "$OFERTOWNIA_HOME/ofertownia-$svc/.env" || fail ".env $svc powinien mieć prawa 600"
  done
  # Zmienna z pliku .env usługi musi przetrwać wczytanie przez powłokę.
  # shellcheck source=/dev/null disable=SC2154  # zmienna pochodzi z wczytanego pliku
  value="$(set -a && . "$OFERTOWNIA_HOME/ofertownia-offers/.env" && printf '%s' "$ConnectionStrings__Database")"
  case "$value" in
    "Host=localhost;Port=5432;Database=offers;Username=offers;Password=LOKALNE_HASLO_"*) ;;
    *) fail "source .env daje: $value" ;;
  esac
  [ ! -e "$OFERTOWNIA_HOME/web/.env" ] && [ ! -e "$OFERTOWNIA_HOME/ofertownia-web/.env" ] || fail "web nie powinien dostać .env"
  grep -q "gh auth setup-git" "$FAKE_GH_LOG" || fail "brak gh auth setup-git"
  expect_eq "$(grep -c "gh repo create" "$FAKE_GH_LOG")" "6" "liczba gh repo create"
  expect_no_file "$FAKE_DOCKER_LOG"
}

t_setup_is_idempotent() {
  local env_file="$OFERTOWNIA_HOME/ofertownia-platform/.env" before_env before_services rabbit
  set_env_value OFERTOWNIA_DATA_DAY 2026-11-30 "$env_file"
  set_env_value RABBITMQ_PASSWORD "" "$env_file"
  before_env="$(grep -v '^RABBITMQ_PASSWORD=' "$env_file" | cksum)"
  before_services="$(service_envs | cksum)"
  : >"$FAKE_GH_LOG"
  run_script "t" setup --bez-jiry --bez-dockera
  expect_code 0
  expect_out "pomijam"
  expect_out "nieudane: 0."
  expect_eq "$(count_out "tester/ofertownia-offers już istnieje")" "1" "linie o istniejącym repozytorium"
  expect_eq "$(env_value OFERTOWNIA_DATA_DAY "$env_file")" "2026-11-30" "dzień D po ponownym setup"
  rabbit="$(env_value RABBITMQ_PASSWORD "$env_file")"
  is_local_password "$rabbit" || fail "puste hasło nie zostało uzupełnione"
  expect_eq "$(grep -v '^RABBITMQ_PASSWORD=' "$env_file" | cksum)" "$before_env" "pozostałe wpisy .env"
  expect_eq "$(service_envs | cksum)" "$before_services" "pliki .env usług"
  if grep -q "repo create" "$FAKE_GH_LOG"; then fail "ponowny setup tworzył repozytoria"; fi
}

t_setup_stops_on_public_repo() {
  local home="$SANDBOX/inny-dom"
  mkdir -p "$(private_bare offers publiczny)"
  git init -q --bare "$(private_bare offers publiczny)"
  touch "$(private_bare offers publiczny)/fake-public"
  set +e
  OUT="$(printf 't' | OFERTOWNIA_HOME="$home" FAKE_GH_LOGIN=publiczny "$SCRIPT" setup --bez-jiry --bez-dockera 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "publiczny/ofertownia-offers istnieje i jest publiczne"
  expect_no_file "$home/ofertownia-offers"
}

t_setup_from_manual_platform_clone() {
  local home="$SANDBOX/dom-z-klonem"
  git clone -q "$OFERTOWNIA_UPSTREAM/ofertownia-platform.git" "$home/ofertownia-platform"
  set +e
  OUT="$(printf 't' | OFERTOWNIA_HOME="$home" FAKE_GH_LOGIN=drugi "$SCRIPT" setup --bez-jiry --bez-dockera 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "to już klon źródła"
  expect_eq "$(git -C "$home/ofertownia-platform" remote get-url upstream)" "$OFERTOWNIA_UPSTREAM/ofertownia-platform.git" "upstream"
  expect_eq "$(git -C "$home/ofertownia-platform" remote get-url origin)" "$OFERTOWNIA_GITHUB/drugi/ofertownia-platform.git" "origin"
}

t_setup_with_copy_suffix() {
  local home="$SANDBOX/dom-z-sufiksem" name
  set +e
  OUT="$(printf 't' | OFERTOWNIA_HOME="$home" FAKE_GH_LOGIN=wlasciciel OFERTOWNIA_KOPIA_SUFIKS=-proba "$SCRIPT" setup --bez-jiry --bez-dockera 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "utworzono prywatne repozytorium wlasciciel/ofertownia-offers-proba"
  for name in $REPOS; do
    expect_file "$home/ofertownia-$name/.git"
    expect_eq "$(git -C "$home/ofertownia-$name" remote get-url origin)" "$OFERTOWNIA_GITHUB/wlasciciel/ofertownia-$name-proba.git" "origin $name"
    expect_eq "$(git -C "$home/ofertownia-$name" config --get fake-gh.default)" "wlasciciel/ofertownia-$name-proba" "gh set-default $name"
  done
  set +e
  OUT="$(OFERTOWNIA_HOME="$home" OFERTOWNIA_KOPIA_SUFIKS='-zła nazwa' "$SCRIPT" help 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "OFERTOWNIA_KOPIA_SUFIKS może zawierać tylko"
}

# make_broken_python <katalog> <wszystko|hasla>: python3, który kończy się błędem jak na macOS
# bez narzędzi Xcode. „hasla”: błąd tylko przy generowaniu haseł, reszta idzie do prawdziwego python3.
make_broken_python() {
  mkdir -p "$1"
  cat >"$1/python3" <<EOF
#!/bin/sh
case "$2:\$*" in
  wszystko:* | hasla:*LOKALNE_HASLO_*)
    echo "xcrun: error: invalid active developer path (/Library/Developer/CommandLineTools)" >&2
    exit 1
    ;;
esac
exec "$REAL_PYTHON" "\$@"
EOF
  chmod +x "$1/python3"
}

t_setup_broken_python() {
  local home="$SANDBOX/dom-zepsuty-python" bin="$SANDBOX/zepsuty-python" env_file
  make_broken_python "$bin/wszystko" wszystko
  make_broken_python "$bin/hasla" hasla
  : >"$FAKE_GH_LOG"
  set +e
  OUT="$(printf 't' | PATH="$bin/wszystko:$PATH" OFERTOWNIA_HOME="$home" "$SCRIPT" setup --bez-jiry --bez-dockera 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "python3 nie działa"
  expect_out "python3 --version"
  expect_no_out "Konto GitHub w gh"
  expect_no_file "$home"
  [ ! -s "$FAKE_GH_LOG" ] || fail "setup wywołał gh mimo niedziałającego python3"

  set +e
  OUT="$(printf 't' | PATH="$bin/hasla:$PATH" OFERTOWNIA_HOME="$home" "$SCRIPT" setup --bez-jiry --bez-dockera 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "Nie udało się wygenerować hasła"
  expect_out "python3 --version"
  expect_no_out "wygenerowane hasła"
  expect_no_out "Następny krok"
  env_file="$home/ofertownia-platform/.env"
  expect_file "$env_file"
  expect_eq "$(env_value POSTGRES_PASSWORD "$env_file")" "" "hasło po błędzie python3"
}

t_setup_without_curl() {
  local bin="$SANDBOX/bez-curl" home="$SANDBOX/dom-bez-curl" tool
  mkdir -p "$bin"
  for tool in bash dirname git python3; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  ln -s "$SANDBOX/bin/gh" "$bin/gh"
  : >"$FAKE_GH_LOG"
  set +e
  OUT="$(printf 't' | PATH="$bin" OFERTOWNIA_HOME="$home" "$SCRIPT" setup --bez-jiry --bez-dockera 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "Brak programu curl"
  expect_no_file "$home"
  [ ! -s "$FAKE_GH_LOG" ] || fail "setup wywołał gh mimo braku curl"
}

# ---------------------------------------------------------------- przypadki: check, para

t_check_repositories() {
  local env_file="$OFERTOWNIA_HOME/ofertownia-platform/.env" name
  run_script "" check
  expect_out "nie udało się odczytać"
  set +e
  OUT="$(FAKE_CLAUDE_PLUGINS="z-cli@katalog  1.0.0" "$SCRIPT" check 2>&1)"
  CODE=$?
  set -e
  expect_out "z-cli@katalog  1.0.0"
  grep -q "^claude plugin list$" "$FAKE_CLAUDE_LOG" || fail "brak wywołania claude plugin list"

  mkdir -p "$HOME/.claude/plugins"
  printf '%s\n' '{"version": 2, "plugins": {"przyklad@katalog": [{"scope": "user", "version": "1.2.3"}]}}' \
    >"$HOME/.claude/plugins/installed_plugins.json"
  set_env_value OFERTOWNIA_DATA_DAY 2026-11-30 "$env_file"
  export FAKE_TODAY=2026-12-06
  run_script "" check
  unset FAKE_TODAY
  expect_code 1
  for name in $REPOS; do
    expect_out "✔ ofertownia-$name"
  done
  expect_no_out "✘ ofertownia-"
  expect_out "✘ offers nie odpowiada (http://localhost:5101/health)"
  expect_out "– pominięto: ustaw ATLASSIAN_SITE"
  expect_out "• przyklad@katalog 1.2.3"
  expect_out "Dane startowe są za stare: ./ofertownia.sh reset-dane"
  expect_out "Ostrzeżenia: 1 (oznaczone ⚠)."

  # Przed 2026-12-06 dzień D nie może być późniejszy, więc ostrzeżenie nic by nie dało.
  set +e
  OUT="$(FAKE_TODAY=2026-12-05 FAKE_CURL_UP="localhost:" "$SCRIPT" check 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "✔ dzień D: 2026-11-30"
  expect_no_out "za stare"
  expect_out "Wszystko gotowe."

  # Od 2026-12-06 ostrzeżenie jest, a podsumowanie o nim mówi.
  set +e
  OUT="$(FAKE_TODAY=2026-12-06 FAKE_CURL_UP="localhost:" "$SCRIPT" check 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "⚠ Dzień D: 2026-11-30. Dane startowe są za stare"
  expect_no_out "Wszystko gotowe."
  expect_out "Wszystko działa, ale przeczytaj ostrzeżenia: 1 (oznaczone ⚠)."

  set_env_value OFERTOWNIA_DATA_DAY 2026-12-07 "$env_file"
  : >"$FAKE_CURL_LOG"
  set +e
  OUT="$(FAKE_CURL_UP="localhost:5101/ localhost:3000/" "$SCRIPT" check 2>&1)"
  CODE=$?
  set -e
  expect_out "✔ dzień D: 2026-12-07"
  expect_no_out "za stare"
  expect_out "✔ offers (http://localhost:5101/health)"
  expect_out "✔ aplikacja kandydata (http://localhost:3000/api/health)"
  expect_out "✘ applications nie odpowiada (http://localhost:5102/health)"
  expect_eq "$(wc -l <"$FAKE_CURL_LOG" | tr -d ' ')" "7" "liczba sprawdzonych adresów"
}

t_check_reports_repository_problems() {
  local offers="$OFERTOWNIA_HOME/ofertownia-offers" notifications="$OFERTOWNIA_HOME/ofertownia-notifications"
  local applications="$OFERTOWNIA_HOME/ofertownia-applications"
  git -C "$offers" remote set-url --push upstream "$OFERTOWNIA_UPSTREAM/ofertownia-offers.git"
  git -C "$notifications" remote set-url origin "$OFERTOWNIA_UPSTREAM/ofertownia-notifications.git"
  git -C "$applications" remote set-url upstream "$OFERTOWNIA_UPSTREAM/inne.git"
  touch "$(private_bare web)/fake-public"
  run_script "" check
  git -C "$offers" remote set-url --push upstream no-push
  git -C "$notifications" remote set-url origin "$OFERTOWNIA_GITHUB/tester/ofertownia-notifications.git"
  git -C "$applications" remote set-url upstream "$OFERTOWNIA_UPSTREAM/ofertownia-applications.git"
  rm "$(private_bare web)/fake-public"
  expect_code 1
  expect_out "✘ ofertownia-offers"
  expect_out "upstream ma adres wysyłania $OFERTOWNIA_UPSTREAM/ofertownia-offers.git, a powinien być no-push"
  expect_out "origin wskazuje na $OFERTOWNIA_UPSTREAM/ofertownia-notifications.git, a powinien wskazywać na $OFERTOWNIA_GITHUB/tester/ofertownia-notifications.git"
  expect_out "upstream wskazuje na $OFERTOWNIA_UPSTREAM/inne.git, a powinien wskazywać na $OFERTOWNIA_UPSTREAM/ofertownia-applications.git"
  expect_out "✘ ofertownia-web"
  expect_out "nie jest prywatne"
  expect_out "✔ ofertownia-candidates"
}

t_para() {
  export FAKE_GH_INVITATIONS="$SANDBOX/zaproszenia.json"
  printf '%s\n' '[{"id": 42, "repository": {"full_name": "Partner/ofertownia-offers"}}]' >"$FAKE_GH_INVITATIONS"
  : >"$FAKE_GH_LOG"
  run_script "" para partner offers
  expect_code 0
  expect_out "Przyjęto zaproszenie do partner/ofertownia-offers"
  grep -q "gh api -X PUT repos/tester/ofertownia-offers/collaborators/partner -f permission=push" "$FAKE_GH_LOG" ||
    fail "brak zaproszenia partnera"
  grep -q "gh api -X PATCH user/repository_invitations/42" "$FAKE_GH_LOG" || fail "zaproszenie nie zostało przyjęte"

  run_script "" para partner ofertownia-web
  expect_code 0
  expect_out "Partner jeszcze nie zaprosił Ciebie."
  expect_eq "$(grep -c "PATCH" "$FAKE_GH_LOG")" "1" "liczba przyjętych zaproszeń"

  run_script "" para partner platform
  expect_code 1
  run_script "" para tester offers
  expect_code 1
  unset FAKE_GH_INVITATIONS
}

# ---------------------------------------------------------------- przypadki: klony

t_fixtures() {
  local dir commit leftover
  run_script "" fixtures
  expect_code 0
  expect_out "$K10: jeszcze niedostępne"
  expect_out "Uruchom ./ofertownia.sh fixtures ponownie, gdy prowadzący powie, że brakujące klony są gotowe."
  expect_no_file "$(clone_dir "$K10" ofertownia-applications)"
  for spec in "$K7:ofertownia-offers:$K7/plan" "$K8:ofertownia-applications:$K8/bulk-stage-change"; do
    key="${spec%%:*}"
    rest="${spec#*:}"
    repo="${rest%%:*}"
    branch="${rest#*:}"
    dir="$(clone_dir "$key" "$repo")"
    expect_file "$dir/.git"
    expect_eq "$(git -C "$dir" remote)" "" "remote'y w $key"
    expect_eq "$(git -C "$dir" for-each-ref refs/remotes)" "" "refs/remotes w $key"
    expect_eq "$(git -C "$dir" symbolic-ref --short HEAD)" "$branch" "gałąź w $key"
    commit="$(git -C "$(upstream_bare "${repo#ofertownia-}")" rev-parse "refs/heads/$branch")"
    expect_eq "$(git -C "$dir" rev-parse HEAD)" "$commit" "commit w $key"
    expect_eq "$(cat "$dir/.git/ofertownia-klon")" "$(printf 'key=%s\nrepo=%s\ncommit=%s' "$key" "$repo" "$commit")" "plik opisu klonu $key"
    expect_out "$key: ~/ofertownia/klony/$key/$repo — commit $(git -C "$dir" rev-parse --short HEAD)"
    expect_eq "$(git -C "$dir" tag)" "" "tagi w $key"
  done
  for leftover in "$OFERTOWNIA_HOME"/klony/*/*.tworzenie.*; do
    if [ -e "$leftover" ]; then fail "został katalog tymczasowy: $leftover"; fi
  done

  push_branch applications "$K10/application-notes" change_notes
  run_script "" fixtures
  expect_code 0
  expect_out "$K7: ~/ofertownia/klony/$K7/ofertownia-offers już istnieje"
  expect_no_out "niedostępne"
  expect_file "$(clone_dir "$K10" ofertownia-applications)/.git/ofertownia-klon"
  expect_eq "$(git -C "$(clone_dir "$K10" ofertownia-applications)" symbolic-ref --short HEAD)" "$K10/application-notes" "gałąź $K10"
}

t_jira_w3_without_credentials() {
  local text="$SANDBOX/nowy-opis.md" dir
  dir="$(clone_dir "$K9" ofertownia-candidates)"
  printf '### Zgłoszenie\n\nTreść-do-sprawdzenia-7f3a\n' >"$text"
  run_script "" jira-w3 "$text"
  expect_code 0
  expect_out "Brak danych logowania do Jiry"
  expect_out "Jira zaktualizowana: nie"
  expect_out "Klon: ~/ofertownia/klony/$K9/ofertownia-candidates"
  expect_eq "$(git -C "$dir" remote)" "origin" "remote'y klonu"
  expect_eq "$(git -C "$dir" remote get-url origin)" "$OFERTOWNIA_GITHUB/tester/ofertownia-candidates.git" "origin klonu"
  expect_eq "$(git -C "$dir" symbolic-ref --short HEAD)" "main" "gałąź klonu"
  expect_eq "$(git -C "$dir" config --get fake-gh.default)" "tester/ofertownia-candidates" "gh set-default"
  cmp -s "$dir/.env" "$OFERTOWNIA_HOME/ofertownia-candidates/.env" || fail ".env klonu inny niż w ofertownia-candidates"
  expect_eq "$(cat "$dir/.git/ofertownia-klon")" "$(printf 'key=%s\nrepo=ofertownia-candidates' "$K9")" "plik opisu klonu"
  if grep -rq "Treść-do-sprawdzenia-7f3a" "$dir" "$OFERTOWNIA_HOME/ofertownia-candidates"; then
    fail "treść opisu trafiła do repozytorium"
  fi
  expect_eq "$(ls -A "$TMPDIR")" "" "pliki tymczasowe"

  run_script "" jira-w3 "$text"
  expect_code 0
  expect_out "już istnieje"
  run_script "" jira-w3 "$SANDBOX/nie-ma-takiego-pliku.md"
  expect_code 1

  set +e
  OUT="$(FAKE_CURL_UP="opisy.example.test" FAKE_CURL_BODY="$text" "$SCRIPT" jira-w3 https://opisy.example.test/opis.md 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "już istnieje"
  grep -q "^curl https://opisy.example.test/opis.md$" "$FAKE_CURL_LOG" || fail "opis nie był pobierany"
  run_script "" jira-w3 https://niedostepny.example.test/opis.md
  expect_code 1
  expect_out "Nie udało się pobrać https://niedostepny.example.test/opis.md"
  expect_eq "$(ls -A "$TMPDIR")" "" "pliki tymczasowe po pobraniu"
}

# ---------------------------------------------------------------- przypadki: fixtures reset, odmowy

# Podpowiedzi po odmowie. $HOME zostaje tekstem, bo tak wygląda komenda do wklejenia w terminalu.
# shellcheck disable=SC2016
WRONG_DIR_HINT='jesteś w złym katalogu. Przejdź do katalogu klonu: cd "$HOME/ofertownia/klony/'"$PROJECT_KEY"'-N/<repozytorium>"'
# shellcheck disable=SC2016
wrong_dir_hint() { printf 'jesteś w złym katalogu. Przejdź do katalogu klonu: cd "$HOME/ofertownia/klony/%s/%s"' "$1" "$2"; }
DAMAGED_HINT="katalog jest właściwy, ale klon jest uszkodzony"
# shellcheck disable=SC2016
damaged_clone_command() { printf 'rm -rf "$HOME/ofertownia/klony/%s/%s"' "$1" "$2"; }

# expect_refusal <katalog-uruchomienia> <powód> <podpowiedź> <katalog-do-odcisku>...
expect_refusal() {
  local run_dir="$1" reason="$2" hint="$3" dir before="" after=""
  shift 3
  for dir in "$@"; do before="$before $(dir_state "$dir")"; done
  run_in "$run_dir" "" fixtures reset
  for dir in "$@"; do after="$after $(dir_state "$dir")"; done
  expect_code 1
  expect_out "$reason"
  expect_out "$hint"
  expect_no_out "Gotowe"
  expect_eq "$after" "$before" "stan katalogów po odmowie"
  expect_no_file "$OFERTOWNIA_HOME/wyniki"
}

# expect_damaged_refusal <klucz> <repozytorium> <powód> <polecenie odtworzenia>
expect_damaged_refusal() {
  local dir
  dir="$(clone_dir "$1" "$2")"
  expect_refusal "$dir" "$3" "$DAMAGED_HINT" "$dir"
  expect_out "$(damaged_clone_command "$1" "$2")"
  expect_out "./ofertownia.sh $4"
  expect_no_out "złym katalogu"
}

t_refuse_wrong_dir() {
  expect_refusal "$SANDBOX" "nie jest klonem" "$WRONG_DIR_HINT" "$(clone_dir "$K7" ofertownia-offers)"
  expect_refusal "$OFERTOWNIA_HOME/klony/$K7" "nie jest klonem" "$(wrong_dir_hint "$K7" ofertownia-offers)" \
    "$(clone_dir "$K7" ofertownia-offers)"
}

t_refuse_ticket_working_tree() {
  local dir="$OFERTOWNIA_HOME/ofertownia-offers"
  printf 'moja praca\n' >"$dir/src/praca.txt"
  printf 'zmiana\n' >>"$dir/README.md"
  expect_refusal "$dir" "nie jest klonem" "$WRONG_DIR_HINT" "$dir"
  expect_file "$dir/src/praca.txt"
}

t_refuse_valid_clone_outside_clones_dir() {
  local copy="$SANDBOX/kopia/ofertownia-offers"
  mkdir -p "$SANDBOX/kopia"
  cp -R "$(clone_dir "$K7" ofertownia-offers)" "$copy"
  printf 'sentinel\n' >"$copy/sentinel.txt"
  expect_refusal "$copy" "nie jest klonem" "$WRONG_DIR_HINT" "$copy"
}

t_refuse_wrong_repo_for_key() {
  local wrong
  wrong="$(clone_dir "$K7" ofertownia-applications)"
  cp -R "$(clone_dir "$K7" ofertownia-offers)" "$wrong"
  printf 'key=%s\nrepo=ofertownia-applications\ncommit=%s\n' "$K7" "$(git -C "$wrong" rev-parse HEAD)" >"$wrong/.git/ofertownia-klon"
  printf 'sentinel\n' >"$wrong/sentinel.txt"
  expect_refusal "$wrong" "Klon $K7 to ofertownia-offers, a ten katalog to ofertownia-applications" \
    "$(wrong_dir_hint "$K7" ofertownia-offers)" "$wrong"
  rm -rf "$wrong"
}

t_refuse_subdirectory() {
  local dir
  dir="$(clone_dir "$K7" ofertownia-offers)"
  printf 'sentinel\n' >"$dir/src/sentinel.txt"
  expect_refusal "$dir/src" "podkatalog klonu" "$(wrong_dir_hint "$K7" ofertownia-offers)" "$dir"
  rm "$dir/src/sentinel.txt"
}

t_refuse_clone_without_git() {
  local dir
  dir="$(clone_dir "$K7" ofertownia-offers)"
  mv "$dir/.git" "$SANDBOX/odlozony-git"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K7" ofertownia-offers "nie ma repozytorium git" fixtures
  rm "$dir/sentinel.txt"
  mv "$SANDBOX/odlozony-git" "$dir/.git"
}

t_refuse_symlinked_clone_path() {
  local dir moved="$SANDBOX/przeniesiony/ofertownia-offers"
  dir="$(clone_dir "$K7" ofertownia-offers)"
  mkdir -p "$SANDBOX/przeniesiony"
  mv "$dir" "$moved"
  ln -s "$moved" "$dir"
  printf 'sentinel\n' >"$moved/sentinel.txt"
  # cd przez dowiązanie: ścieżka logiczna wygląda poprawnie, fizyczna jest poza klony/.
  expect_refusal "$dir" "nie jest klonem" "$WRONG_DIR_HINT" "$moved"
  rm "$moved/sentinel.txt"
  rm "$dir"
  mv "$moved" "$dir"
}

t_refuse_missing_clone_info() {
  local dir
  dir="$(clone_dir "$K8" ofertownia-applications)"
  mv "$dir/.git/ofertownia-klon" "$SANDBOX/opis-klonu"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K8" ofertownia-applications "Brak pliku .git/ofertownia-klon" fixtures
  mv "$SANDBOX/opis-klonu" "$dir/.git/ofertownia-klon"
  rm "$dir/sentinel.txt"
}

t_refuse_mismatched_clone_info() {
  local dir saved
  dir="$(clone_dir "$K8" ofertownia-applications)"
  saved="$(cat "$dir/.git/ofertownia-klon")"
  printf 'key=%s\nrepo=ofertownia-applications\ncommit=%s\n' "$K10" "$(git -C "$dir" rev-parse HEAD)" >"$dir/.git/ofertownia-klon"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K8" ofertownia-applications \
    "opisuje $K10/ofertownia-applications, a ten katalog to $K8/ofertownia-applications" fixtures
  printf '%s\n' "$saved" >"$dir/.git/ofertownia-klon"
  rm "$dir/sentinel.txt"
}

t_refuse_clone_with_remote() {
  local dir
  dir="$(clone_dir "$K8" ofertownia-applications)"
  git -C "$dir" remote add origin "$OFERTOWNIA_UPSTREAM/ofertownia-applications.git"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K8" ofertownia-applications "nie może mieć zdalnych repozytoriów" fixtures
  git -C "$dir" remote remove origin
  rm "$dir/sentinel.txt"
}

t_refuse_bug_clone_with_wrong_origin() {
  local dir
  dir="$(clone_dir "$K9" ofertownia-candidates)"
  git -C "$dir" remote set-url origin "$OFERTOWNIA_UPSTREAM/ofertownia-candidates.git"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K9" ofertownia-candidates \
    "origin wskazuje na $OFERTOWNIA_UPSTREAM/ofertownia-candidates.git, a powinien wskazywać na Twoją kopię" "jira-w3 <plik|adres>"
  expect_out "git remote set-url origin $OFERTOWNIA_GITHUB/tester/ofertownia-candidates.git"
  git -C "$dir" remote set-url origin "$OFERTOWNIA_GITHUB/tester/ofertownia-candidates.git"
  rm "$dir/sentinel.txt"
}

t_refuse_bug_clone_with_wrong_push_url() {
  local dir private
  dir="$(clone_dir "$K9" ofertownia-candidates)"
  private="$OFERTOWNIA_GITHUB/tester/ofertownia-candidates.git"
  git -C "$dir" remote set-url --push origin "$OFERTOWNIA_UPSTREAM/ofertownia-candidates.git"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K9" ofertownia-candidates \
    "Adres wysyłania zmian (push) dla origin to $OFERTOWNIA_UPSTREAM/ofertownia-candidates.git" "jira-w3 <plik|adres>"
  expect_out "git remote set-url --push origin $private"
  expect_no_out "origin wskazuje na"
  git -C "$dir" config --unset remote.origin.pushurl
  rm "$dir/sentinel.txt"
}

t_refuse_bug_clone_with_second_remote() {
  local dir
  dir="$(clone_dir "$K9" ofertownia-candidates)"
  git -C "$dir" remote add upstream "$OFERTOWNIA_UPSTREAM/ofertownia-candidates.git"
  printf 'sentinel\n' >"$dir/sentinel.txt"
  expect_damaged_refusal "$K9" ofertownia-candidates "musi mieć dokładnie jeden remote" "jira-w3 <plik|adres>"
  git -C "$dir" remote remove upstream
  rm "$dir/sentinel.txt"
}

t_refuse_bug_clone_with_uncommitted_settings() {
  local dir before
  dir="$(clone_dir "$K9" ofertownia-candidates)"
  printf '{"permissions": {}}\n' >"$dir/.claude/settings.json"
  printf 'nowe\n' >"$dir/.claude/hooks.json"
  before="$(dir_state "$dir")"
  run_in "$dir" "" fixtures reset
  expect_code 1
  expect_out "W katalogu .claude/ są niezatwierdzone zmiany"
  expect_out "Nic nie zostało zmienione."
  expect_eq "$(dir_state "$dir")" "$before" "stan klonu"
  expect_no_file "$OFERTOWNIA_HOME/wyniki"
  rm "$dir/.claude/hooks.json"
  git -C "$dir" checkout -q -- .claude/settings.json
}

# ---------------------------------------------------------------- przypadki: fixtures reset, powrót

t_reset_ticket_clone() {
  local dir alias="$SANDBOX/alias-domu" results commit
  dir="$(clone_dir "$K7" ofertownia-offers)"
  commit="$(sed -n 's/^commit=//p' "$dir/.git/ofertownia-klon")"
  printf 'nowy plik zatwierdzony\n' >"$dir/src/zatwierdzony.txt"
  git -C "$dir" add src/zatwierdzony.txt
  git -C "$dir" commit -q -m "Commit w klonie"
  # Dalsza praca na własnej gałęzi, też z commitem.
  git -C "$dir" checkout -q -b praca-agenta
  printf 'commit na gałęzi\n' >"$dir/src/na-galezi.txt"
  git -C "$dir" add src/na-galezi.txt
  git -C "$dir" commit -q -m "Commit na gałęzi"
  printf 'zmieniona wersja\n' >"$dir/src/app.txt"
  mkdir -p "$dir/notatki" "$dir/bin"
  printf 'nowy\n' >"$dir/notatki/nowy plik.txt"
  printf 'binarka\n' >"$dir/bin/out.dll"
  ln -s "$OFERTOWNIA_HOME" "$alias"
  # Uruchomienie przez dowiązanie do katalogu domowego Ofertowni: fizyczne ścieżki się zgadzają.
  set +e
  OUT="$(cd "$alias/klony/$K7/ofertownia-offers" && OFERTOWNIA_HOME="$alias" "$SCRIPT" fixtures reset 2>&1)"
  CODE=$?
  set -e
  expect_code 0
  expect_out "Gotowe: klon wrócił do stanu początkowego."
  expect_out "commity.patch"
  results="$(ls -d "$OFERTOWNIA_HOME/wyniki/$K7"/*)"
  expect_eq "$(printf '%s\n' "$results" | wc -l | tr -d ' ')" "1" "liczba wyników"
  grep -q '^+zmieniona wersja' "$results/zmiany.patch" || fail "zmiany.patch bez zmiany src/app.txt"
  grep -q 'zatwierdzony.txt' "$results/commity.patch" || fail "commity.patch bez zatwierdzonego pliku"
  grep -q 'na-galezi.txt' "$results/commity.patch" || fail "commity.patch bez pliku z gałęzi"
  expect_eq "$(cat "$results/pliki/src/app.txt")" "zmieniona wersja" "kopia src/app.txt"
  expect_file "$results/pliki/src/zatwierdzony.txt"
  expect_file "$results/pliki/src/na-galezi.txt"
  expect_file "$results/pliki/notatki/nowy plik.txt"
  expect_no_file "$results/pliki/bin"
  expect_eq "$(git -C "$dir" rev-parse HEAD)" "$commit" "HEAD po powrocie"
  expect_eq "$(git -C "$dir" symbolic-ref --short HEAD)" "$K7/plan" "gałąź po powrocie"
  expect_eq "$(git -C "$dir" rev-parse "refs/heads/$K7/plan")" "$commit" "gałąź zadania po powrocie"
  expect_eq "$(git -C "$dir" status --porcelain --ignored)" "" "stan po powrocie"
  expect_file "$dir/.git/ofertownia-klon"
  expect_out "Gałąź praca-agenta została w klonie"
}

t_reset_bug_clone() {
  local dir head env_copy="$SANDBOX/env-przed" results
  dir="$(clone_dir "$K9" ofertownia-candidates)"
  printf '{"permissions": {"allow": []}}\n' >"$dir/.claude/settings.json"
  git -C "$dir" add .claude
  git -C "$dir" commit -q -m "Ustawienia Claude Code"
  head="$(git -C "$dir" rev-parse HEAD)"
  # Poprawka na osobnej gałęzi: commit i zmiany bez commita.
  git -C "$dir" checkout -q -b poprawka
  printf 'zatwierdzona poprawka\n' >"$dir/src/poprawka.txt"
  git -C "$dir" add src/poprawka.txt
  git -C "$dir" commit -q -m "Poprawka"
  printf 'poprawka\n' >>"$dir/README.md"
  printf 'nowy test\n' >"$dir/src/nowy.txt"
  printf '\n' >>"$dir/.env"
  cp -p "$dir/.env" "$env_copy"
  run_in "$dir" "" fixtures reset
  expect_code 0
  expect_out "Gotowe: klon wrócił do ostatniego commita na gałęzi main."
  expect_no_out "stanu początkowego"
  expect_out "Gałąź poprawka została w klonie"
  expect_eq "$(git -C "$dir" symbolic-ref --short HEAD)" "main" "gałąź klonu"
  expect_no_file "$dir/src/poprawka.txt"
  cmp -s "$dir/.env" "$env_copy" || fail ".env klonu różni się od stanu sprzed powrotu"
  is_private_file "$dir/.env" || fail ".env klonu powinien mieć prawa 600"
  expect_eq "$(git -C "$dir" rev-parse HEAD)" "$head" "HEAD klonu"
  expect_eq "$(git -C "$dir" status --porcelain)" "" "stan klonu"
  expect_eq "$(cat "$dir/.claude/settings.json")" '{"permissions": {"allow": []}}' "zatwierdzone ustawienia"
  results="$(ls -d "$OFERTOWNIA_HOME/wyniki/$K9"/*)"
  expect_file "$results/pliki/README.md"
  expect_file "$results/pliki/src/nowy.txt"
  expect_no_file "$results/pliki/.env"
  expect_no_file "$results/commity.patch"
}

# ---------------------------------------------------------------- przypadki: zapas, aktualizuj

t_backup_plan() {
  local dir head before
  dir="$OFERTOWNIA_HOME/ofertownia-applications"
  head="$(git -C "$dir" rev-parse HEAD)"
  # Własny plan pod tą samą ścieżką, którą zapisuje zapas.
  printf 'moja zmiana\n' >>"$dir/README.md"
  printf 'mój plan\n' >"$dir/.plans/$K5.md"
  before="$(dir_state "$dir")"
  run_script "" zapas "$K5" plan
  expect_code 0
  expect_out "przed zapasem $K5"
  expect_out "git stash show -p --include-untracked"
  case "$(git -C "$dir" stash list)" in
    *"przed zapasem $K5"*) ;;
    *) fail "brak wpisu w git stash" ;;
  esac
  expect_eq "$(head -n 1 "$dir/.plans/$K5.md")" "# Plan" "plik planu"
  expect_eq "$(git -C "$dir" diff --cached --name-only)" "" "pliki w indeksie"
  expect_eq "$(git -C "$dir" rev-parse HEAD)" "$head" "HEAD"
  expect_eq "$(cat "$dir/README.md")" "# ofertownia-applications" "README po schowaniu zmian"

  # Drugi raz: niezmieniona kopia z zapasu nie trafia do schowka,
  # a wypisana komenda przywraca stan sprzed pierwszego zapasu.
  run_script "" zapas "$K5" plan
  expect_code 0
  expect_out "kopia z poprzedniego zapasu"
  expect_eq "$(git -C "$dir" stash list | wc -l | tr -d ' ')" "1" "wpisy w schowku"
  run_printed_command "git stash pop"
  expect_eq "$(dir_state "$dir")" "$before" "stan po powrocie do własnej wersji"
  expect_eq "$(git -C "$dir" stash list)" "" "schowek po powrocie"

  run_script "" zapas "$K3" plan
  expect_code 1
  expect_out "Zapas jeszcze niedostępny. Uruchom ./ofertownia.sh zapas $K3 plan ponownie, gdy prowadzący powie, że jest gotowy."
}

t_backup_impl() {
  local dir head before
  dir="$OFERTOWNIA_HOME/ofertownia-applications"
  head="$(git -C "$dir" rev-parse HEAD)"
  # Własna zmiana w pliku, który zmienia też zapas.
  printf 'moja wersja\n' >"$dir/src/app.txt"
  before="$(dir_state "$dir")"
  run_script "" zapas "$K5" impl
  expect_code 0
  expect_out "usunięty: src/old.txt"
  expect_out "nowy:     src/stats.txt"
  expect_out "zmieniony: src/app.txt"
  expect_eq "$(cat "$dir/src/app.txt")" "druga wersja" "src/app.txt"
  expect_file "$dir/src/stats.txt"
  expect_no_file "$dir/src/old.txt"
  expect_eq "$(git -C "$dir" diff --cached --name-only)" "" "pliki w indeksie"
  expect_eq "$(git -C "$dir" rev-parse HEAD)" "$head" "HEAD"
  run_printed_command "git stash pop"
  expect_eq "$(dir_state "$dir")" "$before" "stan po powrocie do własnej wersji"
}

t_aktualizuj() {
  local work name offers_head candidates_head other="$SANDBOX/inna-kopia"
  for name in offers candidates; do
    work="$(work_repo "$name")"
    printf 'poprawka\n' >"$work/src/fix.txt"
    git -C "$work" add -A
    git -C "$work" commit -q -m "Fix"
    git -C "$work" push -q "$(upstream_bare "$name")" main
  done
  offers_head="$(git -C "$OFERTOWNIA_HOME/ofertownia-offers" rev-parse HEAD)"
  git -C "$OFERTOWNIA_HOME/ofertownia-candidates" checkout -q -b moja-praca
  candidates_head="$(git -C "$OFERTOWNIA_HOME/ofertownia-candidates" rev-parse HEAD)"
  run_script "" aktualizuj
  expect_code 0
  expect_out "ofertownia-offers: zaktualizowano"
  expect_out "ofertownia-web: bez zmian"
  expect_eq "$(git -C "$(private_bare offers)" rev-parse main)" "$(git -C "$(upstream_bare offers)" rev-parse main)" "main kopii offers"
  expect_eq "$(git -C "$OFERTOWNIA_HOME/ofertownia-offers" rev-parse HEAD)" "$offers_head" "HEAD lokalnego offers"
  expect_file "$OFERTOWNIA_HOME/ofertownia-offers/src/praca.txt"
  # Na main: skrypt podaje, jak pobrać zmiany do lokalnej gałęzi. Na innej gałęzi: że nic się nie zmieniło.
  expect_out "git merge --ff-only origin/main"
  expect_out "ofertownia-candidates: zaktualizowano"
  expect_out "Twoja gałąź moja-praca i pliki w ~/ofertownia/ofertownia-candidates się nie zmieniły."
  expect_eq "$(git -C "$OFERTOWNIA_HOME/ofertownia-candidates" rev-parse HEAD)" "$candidates_head" "HEAD lokalnego candidates"
  run_printed_command "git pull"
  expect_eq "$(git -C "$OFERTOWNIA_HOME/ofertownia-offers" rev-parse HEAD)" "$(git -C "$(upstream_bare offers)" rev-parse main)" "HEAD offers po git pull"
  expect_file "$OFERTOWNIA_HOME/ofertownia-offers/src/praca.txt"
  git -C "$OFERTOWNIA_HOME/ofertownia-candidates" checkout -q main

  git clone -q "$(private_bare applications)" "$other"
  printf 'własna zmiana\n' >"$other/wlasna.txt"
  git -C "$other" add -A
  git -C "$other" commit -q -m "Own change"
  git -C "$other" push -q origin main
  run_script "" aktualizuj
  expect_code 1
  expect_out "ofertownia-applications: nie da się przewinąć — zgłoś to prowadzącemu"
  expect_out "ofertownia-offers: bez zmian"
  expect_out "ofertownia-platform: bez zmian"
}

# ---------------------------------------------------------------- przypadki: check --w2, docker

t_check_w2() {
  local offers_state
  offers_state="$(dir_state "$OFERTOWNIA_HOME/ofertownia-offers")"
  run_script "" check --w2 offers
  expect_code 0
  expect_out "✔ Wynik: testy przeszły"
  grep -q "^docker info$" "$FAKE_DOCKER_LOG" || fail "nie sprawdzono, czy Docker działa"
  grep -q "^dotnet test --filter Category=Smoke$" "$FAKE_DOTNET_LOG" || fail "dotnet test nie został uruchomiony"
  grep -q "^cwd $TMPDIR/.*/ofertownia-offers$" "$FAKE_DOTNET_LOG" || fail "testy nie działały w katalogu tymczasowym"
  expect_eq "$(ls -A "$TMPDIR")" "" "pliki tymczasowe"
  expect_eq "$(dir_state "$OFERTOWNIA_HOME/ofertownia-offers")" "$offers_state" "katalog roboczy offers"

  set +e
  OUT="$(FAKE_DOTNET_EXIT=1 "$SCRIPT" check --w2 ofertownia-offers 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "✘ Wynik: testy nie przeszły"
  expect_out "main Twojej kopii na GitHubie"
  expect_out "sprawdź, czy Docker działa: docker info"
  expect_eq "$(ls -A "$TMPDIR")" "" "pliki tymczasowe po błędzie"

  # Bez działającego Dockera testy usług nie ruszą: komunikat zamiast klonowania i testów.
  : >"$FAKE_DOTNET_LOG"
  set +e
  OUT="$(FAKE_DOCKER_INFO_EXIT=1 "$SCRIPT" check --w2 offers 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "Docker nie odpowiada"
  expect_no_out "Klonuję"
  [ ! -s "$FAKE_DOTNET_LOG" ] || fail "testy uruchomione bez działającego Dockera"
  expect_eq "$(ls -A "$TMPDIR")" "" "pliki tymczasowe bez Dockera"
}

t_rebuild_and_reset_data() {
  local env_file="$OFERTOWNIA_HOME/ofertownia-platform/.env"
  : >"$FAKE_DOCKER_LOG"
  run_script "" rebuild offers
  expect_code 0
  grep -q "^docker compose -f compose.yaml -f compose.build.yaml build offers$" "$FAKE_DOCKER_LOG" || fail "brak budowania"
  grep -q "^docker compose -f compose.yaml -f compose.build.yaml up -d --no-deps offers$" "$FAKE_DOCKER_LOG" || fail "brak uruchomienia"
  run_script "" rebuild nieznana
  expect_code 1

  set +e
  OUT="$(FAKE_DOCKER_HEALTH=starting OFERTOWNIA_WAIT_SECONDS=1 "$SCRIPT" rebuild offers 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "nadal niegotowe: offers"
  set +e
  OUT="$(FAKE_DOCKER_STATE=exited "$SCRIPT" rebuild candidate-web 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "Kontenery zatrzymały się: candidate-web"

  set_env_value OFERTOWNIA_DATA_DAY 2026-11-01 "$env_file"
  : >"$FAKE_DOCKER_LOG"
  run_script "n" reset-dane
  expect_code 1
  if grep -q "compose down" "$FAKE_DOCKER_LOG"; then fail "reset-dane bez zgody zatrzymał kontenery"; fi
  expect_eq "$(env_value OFERTOWNIA_DATA_DAY "$env_file")" "2026-11-01" "dzień D bez zgody"

  run_script "t" reset-dane
  expect_code 0
  grep -q "^docker compose down$" "$FAKE_DOCKER_LOG" || fail "brak compose down"
  grep -q "^docker volume rm ofertownia_postgres-data$" "$FAKE_DOCKER_LOG" || fail "brak usunięcia wolumenu"
  grep -q "^docker compose up -d$" "$FAKE_DOCKER_LOG" || fail "brak compose up"
  expect_eq "$(env_value OFERTOWNIA_DATA_DAY "$env_file")" "$TODAY" "dzień D po reset-dane"
}

t_setup_with_docker() {
  : >"$FAKE_DOCKER_LOG"
  run_script "t" setup --bez-jiry
  expect_code 0
  grep -q "^docker compose pull$" "$FAKE_DOCKER_LOG" || fail "brak compose pull"
  grep -q "^docker compose up -d$" "$FAKE_DOCKER_LOG" || fail "brak compose up"
  expect_out "Panel pracodawcy:     http://localhost:3001"

  # Nieudany krok: w podsumowaniu liczba i sama linia z ✘.
  set +e
  OUT="$(printf 't' | FAKE_DOCKER_STATE=exited "$SCRIPT" setup --bez-jiry 2>&1)"
  CODE=$?
  set -e
  expect_code 1
  expect_out "nieudane: 1."
  case "$(setup_summary)" in
    *"✘ kontenery nie są gotowe"*) ;;
    *) fail "brak nieudanego kroku w podsumowaniu" ;;
  esac
  expect_eq "$(count_out "✘ kontenery nie są gotowe")" "2" "linie o nieudanym kroku"
}

# ---------------------------------------------------------------- uruchomienie

PASSED=0
FAILED=0
run_case() {
  local name="$1" fn="$2" rc
  set +e
  (
    set -e
    "$fn"
  ) </dev/null >"$SANDBOX/logs/$fn.log" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    printf 'PASS  %s\n' "$name"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL  %s\n' "$name"
    sed 's/^/      /' "$SANDBOX/logs/$fn.log" | tail -n 40
    FAILED=$((FAILED + 1))
  fi
}

echo "bash $BASH_VERSION, git $(git --version | awk '{print $3}'), python $(python3 -c 'import platform; print(platform.python_version())')"
run_case "help i nieznana komenda" t_help
run_case "przenośność: bez konstrukcji bash 4 i opcji GNU" t_portability
run_case "jira_seed.py: testy jednostkowe (ADF, dry-run, atrapa Jiry)" t_python_unit_tests
run_case "jira_seed.py --dry-run --out zgodny z oczekiwanym ADF" t_jira_dry_run
run_case "seed/distribute.sh kopiuje pliki usług" t_distribute_seed
run_case "check-contracts.sh: zgodne, różne, brak oryginału" t_check_contracts
run_case "setup bez potwierdzenia konta nic nie robi" t_setup_needs_confirmation
run_case "setup --bez-jiry --bez-dockera" t_setup_creates_everything
run_case "setup ponownie: pomija gotowe kroki, nie zmienia dnia D" t_setup_is_idempotent
run_case "setup zatrzymuje się na publicznym repozytorium" t_setup_stops_on_public_repo
run_case "setup z ręcznie sklonowanym ofertownia-platform" t_setup_from_manual_platform_clone
run_case "setup zatrzymuje się, gdy python3 nie działa" t_setup_broken_python
run_case "setup zatrzymuje się bez curl" t_setup_without_curl
run_case "check: repozytoria, usługi, wtyczki, dzień D" t_check_repositories
run_case "check wykrywa złe remote'y i publiczne repozytorium" t_check_reports_repository_problems
run_case "para: zaproszenie i przyjęcie" t_para
run_case "fixtures: klony, gałęzie, plik opisu klonu" t_fixtures
run_case "jira-w3 z plikiem, bez danych Jiry" t_jira_w3_without_credentials
run_case "fixtures reset odmawia: zły katalog" t_refuse_wrong_dir
run_case "fixtures reset odmawia: katalog roboczy zadania" t_refuse_ticket_working_tree
run_case "fixtures reset odmawia: poprawny klon poza klony/" t_refuse_valid_clone_outside_clones_dir
run_case "fixtures reset odmawia: złe repozytorium dla klucza" t_refuse_wrong_repo_for_key
run_case "fixtures reset odmawia: podkatalog klonu" t_refuse_subdirectory
run_case "fixtures reset odmawia: klon bez .git" t_refuse_clone_without_git
run_case "fixtures reset odmawia: ścieżka przez dowiązanie" t_refuse_symlinked_clone_path
run_case "fixtures reset odmawia: brak pliku opisu klonu" t_refuse_missing_clone_info
run_case "fixtures reset odmawia: niezgodny plik opisu klonu" t_refuse_mismatched_clone_info
run_case "fixtures reset odmawia: klon z remote" t_refuse_clone_with_remote
run_case "fixtures reset odmawia: klon błędu z obcym origin" t_refuse_bug_clone_with_wrong_origin
run_case "fixtures reset odmawia: klon błędu z innym adresem wysyłania" t_refuse_bug_clone_with_wrong_push_url
run_case "fixtures reset odmawia: klon błędu z drugim remote" t_refuse_bug_clone_with_second_remote
run_case "fixtures reset odmawia: klon błędu z niezatwierdzonym .claude/" t_refuse_bug_clone_with_uncommitted_settings
run_case "fixtures reset: zapis wyniku i powrót klonu zadania" t_reset_ticket_clone
run_case "fixtures reset: klon błędu zachowuje .env i commity" t_reset_bug_clone
run_case "zapas plan: schowek, pliki bez commita" t_backup_plan
run_case "zapas impl: dodane, zmienione i usunięte pliki" t_backup_impl
run_case "aktualizuj: przewija kopie, zgłasza rozjazd" t_aktualizuj
run_case "check --w2: testy w katalogu tymczasowym" t_check_w2
run_case "rebuild i reset-dane (atrapa docker)" t_rebuild_and_reset_data
run_case "setup z kontenerami (atrapa docker)" t_setup_with_docker
run_case "setup z sufiksem nazw kopii (próba na koncie źródłowym)" t_setup_with_copy_suffix

echo
echo "Wynik: $PASSED PASS, $FAILED FAIL"
[ "$FAILED" -eq 0 ]
