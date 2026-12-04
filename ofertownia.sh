#!/usr/bin/env bash
# ofertownia.sh: przygotowanie i obsługa środowiska Ofertowni na Twoim komputerze.
#
# Działa na macOS (także ze starym bashem 3.2), na Linuksie i w WSL2. Lista komend: ./ofertownia.sh help
#
# Zmienne środowiska (w nawiasach wartości domyślne):
#   OFERTOWNIA_HOME          katalog z repozytoriami ($HOME/ofertownia)
#   OFERTOWNIA_UPSTREAM      repozytoria źródłowe (https://github.com/hculap)
#   OFERTOWNIA_GITHUB        GitHub z Twoimi prywatnymi kopiami (https://github.com)
#   OFERTOWNIA_COMPOSE       polecenie compose (docker compose)
#   OFERTOWNIA_WAIT_SECONDS  jak długo czekać na gotowe kontenery (180)
set -euo pipefail

# Zmienne gita z otoczenia mogłyby skierować polecenia do innego repozytorium.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
OFERTOWNIA_HOME="${OFERTOWNIA_HOME:-$HOME/ofertownia}"
OFERTOWNIA_UPSTREAM="${OFERTOWNIA_UPSTREAM:-https://github.com/hculap}"
OFERTOWNIA_GITHUB="${OFERTOWNIA_GITHUB:-https://github.com}"
OFERTOWNIA_COMPOSE="${OFERTOWNIA_COMPOSE:-docker compose}"
OFERTOWNIA_WAIT_SECONDS="${OFERTOWNIA_WAIT_SECONDS:-180}"
# Tylko do prób na koncie, na którym są już repozytoria źródłowe: prywatne kopie dostają nazwę
# ofertownia-<repozytorium><sufiks>, np. OFERTOWNIA_KOPIA_SUFIKS=-proba. Katalogi lokalne bez zmian.
OFERTOWNIA_KOPIA_SUFIKS="${OFERTOWNIA_KOPIA_SUFIKS:-}"
case "$OFERTOWNIA_KOPIA_SUFIKS" in
  *[!A-Za-z0-9._-]*)
    printf '%s\n' "OFERTOWNIA_KOPIA_SUFIKS może zawierać tylko litery, cyfry, kropkę, podkreślenie i minus." >&2
    exit 1
    ;;
esac

case "$OFERTOWNIA_HOME" in
  /*) ;;
  *) OFERTOWNIA_HOME="$PWD/$OFERTOWNIA_HOME" ;;
esac
OFERTOWNIA_HOME="${OFERTOWNIA_HOME%/}"
OFERTOWNIA_UPSTREAM="${OFERTOWNIA_UPSTREAM%/}"
OFERTOWNIA_GITHUB="${OFERTOWNIA_GITHUB%/}"
export OFERTOWNIA_HOME  # compose.build.yaml buduje obrazy z $OFERTOWNIA_HOME/ofertownia-<usługa>

PLATFORM_DIR="$OFERTOWNIA_HOME/ofertownia-platform"
REPOS="offers applications candidates notifications web platform"
SERVICE_REPOS="offers applications candidates notifications"
PAIR_REPOS="offers applications candidates notifications web"
BUILDABLE_SERVICES="offers applications candidates notifications candidate-web employer-web"
PASSWORD_KEYS="POSTGRES_PASSWORD OFFERS_DB_PASSWORD APPLICATIONS_DB_PASSWORD CANDIDATES_DB_PASSWORD NOTIFICATIONS_DB_PASSWORD RABBITMQ_PASSWORD"
DATA_DAY_MINIMUM="2026-12-06"
CLONE_INFO_FILE="ofertownia-klon"
BACKUP_STATE_FILE="ofertownia-zapas"

# ---------------------------------------------------------------- wspólne

say() { printf '%s\n' "$*"; }
warn() { printf 'Uwaga: %s\n' "$*" >&2; }
die() {
  printf 'Błąd: %s\n' "$*" >&2
  exit 1
}

require_tool() {
  command -v "$1" >/dev/null 2>&1 || die "Brak programu $1. Instalacja: $2"
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
upper() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

in_list() {
  case " $2 " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# Ścieżka do wyświetlenia: ~ zamiast katalogu domowego.
# shellcheck disable=SC2088  # tylda ma zostać tekstem
display_path() {
  case "$1" in
    "$HOME") printf '~\n' ;;
    "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# Ścieżka do wklejenia w terminalu: w cudzysłowie, z $HOME zamiast katalogu domowego.
# shellcheck disable=SC2016  # $HOME ma zostać tekstem
quoted_path() {
  local path="$1" prefix=""
  case "$path" in
    "$HOME"/*)
      prefix='$HOME/'
      path="${path#"$HOME"/}"
      ;;
  esac
  printf '"%s%s"\n' "$prefix" "$(printf '%s' "$path" | sed 's/[\\"$`]/\\&/g')"
}

# Pyta o potwierdzenie. Zgoda tylko po odpowiedzi „t”.
confirm() {
  local answer=""
  printf '%s ' "$1"
  # Bez || true ostatnia linia bez znaku nowej linii (np. printf t | ...) ginęłaby.
  read -r answer || true
  case "$answer" in
    t | T) return 0 ;;
  esac
  return 1
}

today() { date +%Y-%m-%d; }

PYTHON_HELP="Sprawdź w terminalu: python3 --version. Na macOS zwykle brakuje narzędzi Xcode do wiersza poleceń: zainstaluj je komendą xcode-select --install albo zainstaluj Pythona ze strony https://www.python.org/downloads/."

# Na macOS bez narzędzi Xcode program python3 istnieje, ale kończy się błędem.
require_working_python() {
  python3 -c 'import json, secrets' >/dev/null ||
    die "python3 nie działa (uruchomienie zakończyło się błędem). $PYTHON_HELP Potem uruchom setup ponownie."
}

random_password() {
  local value
  value="$(python3 -c 'import secrets, string; a = string.ascii_letters + string.digits; print("LOKALNE_HASLO_" + "".join(secrets.choice(a) for _ in range(12)))')" ||
    return 1
  case "$value" in
    LOKALNE_HASLO_?*) printf '%s\n' "$value" ;;
    *) return 1 ;;
  esac
}

# Pliki i katalogi tymczasowe usuwane przy każdym zakończeniu skryptu.
CLEANUP_PATHS=""
remove_on_exit() { CLEANUP_PATHS="$CLEANUP_PATHS$1"$'\n'; }
cleanup() {
  local path
  [ -n "$CLEANUP_PATHS" ] || return 0
  while IFS= read -r path; do
    if [ -n "$path" ]; then rm -rf "$path"; fi
  done <<EOF
$CLEANUP_PATHS
EOF
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Odczyt i zapis zmiennych w plikach .env (KLUCZ=wartość).
env_get() {
  [ -f "$2" ] || return 0
  awk -v key="$1" '
    index($0, key "=") == 1 { value = substr($0, length(key) + 2) }
    END {
      if (value ~ /^".*"$/ || value ~ /^\047.*\047$/) value = substr(value, 2, length(value) - 2)
      print value
    }' "$2"
}

env_set() {
  local key="$1" value="$2" file="$3" tmp
  tmp="$(mktemp "$file.XXXXXX")"
  awk -v key="$key" -v value="$value" '
    index($0, key "=") == 1 { if (!done) print key "=" value; done = 1; next }
    { print }
    END { if (!done) print key "=" value }' "$file" >"$tmp"
  mv "$tmp" "$file"
}

port_of() {
  local value
  value="$(env_get "$1" "$PLATFORM_DIR/.env")"
  printf '%s\n' "${value:-$2}"
}

gh_login() {
  local login
  if ! login="$(gh api user --jq .login 2>/dev/null)" || [ -z "$login" ]; then
    die "Nie udało się odczytać konta GitHub. Zaloguj się: gh auth login"
  fi
  printf '%s\n' "$login"
}

repo_dir() { printf '%s/ofertownia-%s\n' "$OFERTOWNIA_HOME" "$1"; }
upstream_url() { printf '%s/ofertownia-%s.git\n' "$OFERTOWNIA_UPSTREAM" "$1"; }
private_name() { printf 'ofertownia-%s%s\n' "$1" "$OFERTOWNIA_KOPIA_SUFIKS"; }
private_url() { printf '%s/%s/%s.git\n' "$OFERTOWNIA_GITHUB" "$2" "$(private_name "$1")"; }

# Adresy porównujemy bez końcowego .git i bez wielkości liter.
url_key() {
  local url="${1%/}"
  lower "${url%.git}"
}
same_url() { [ -n "$1" ] && [ "$(url_key "$1")" = "$(url_key "$2")" ]; }

# "offers" albo "ofertownia-offers" -> "offers", jeśli nazwa jest na liście $2.
repo_name_from_arg() {
  local name="${1#ofertownia-}"
  in_list "$name" "$2" || return 1
  printf '%s\n' "$name"
}

# Plik .env usługi z połączeniem do Postgresa z compose. Wartość jest w apostrofach,
# bo zawiera średniki, a plik bywa wczytywany przez: set -a; source .env; set +a
write_service_env() {
  local svc="$1" dir="$2" password port
  password="$(env_get "$(upper "$svc")_DB_PASSWORD" "$PLATFORM_DIR/.env")"
  port="$(port_of POSTGRES_HOST_PORT 5432)"
  if [ -z "$password" ]; then
    warn "Brak hasła $(upper "$svc")_DB_PASSWORD w $(display_path "$PLATFORM_DIR")/.env, pomijam .env dla $svc."
    return 1
  fi
  (
    umask 077
    printf "ConnectionStrings__Database='Host=localhost;Port=%s;Database=%s;Username=%s;Password=%s'\n" \
      "$port" "$svc" "$svc" "$password" >"$dir/.env"
  )
}

# ---------------------------------------------------------------- compose

compose() {
  # OFERTOWNIA_COMPOSE może mieć kilka słów, np. "docker compose".
  # shellcheck disable=SC2086
  (cd "$PLATFORM_DIR" && $OFERTOWNIA_COMPOSE "$@")
}

require_platform() {
  [ -f "$PLATFORM_DIR/compose.yaml" ] ||
    die "Nie ma $(display_path "$PLATFORM_DIR")/compose.yaml. Najpierw uruchom ./ofertownia.sh setup."
  [ -f "$PLATFORM_DIR/.env" ] ||
    die "Nie ma pliku $(display_path "$PLATFORM_DIR")/.env. Najpierw uruchom ./ofertownia.sh setup."
}

# Czeka, aż kontenery działają i są zdrowe. Bez argumentów: wszystkie usługi z compose.yaml.
wait_healthy() {
  local services="$*" deadline status pending failed svc line state health
  if [ -z "$services" ]; then
    services="$(compose config --services | tr '\n' ' ')"
  fi
  deadline=$(($(date +%s) + OFERTOWNIA_WAIT_SECONDS))
  say "Czekam, aż kontenery będą gotowe (najwyżej ${OFERTOWNIA_WAIT_SECONDS} s)..."
  while :; do
    status="$(compose ps --all --format '{{.Service}} {{.State}} {{.Health}}' 2>/dev/null || true)"
    pending=""
    failed=""
    for svc in $services; do
      line="$(printf '%s\n' "$status" | awk -v s="$svc" '$1 == s && !found { print $2 " " $3; found = 1 }')"
      state="${line%% *}"
      health="${line#* }"
      if [ "$state" = "running" ] && { [ "$health" = "healthy" ] || [ -z "$health" ]; }; then
        continue
      fi
      case "$state" in
        exited | dead) failed="$failed $svc" ;;
        *) pending="$pending $svc" ;;
      esac
    done
    if [ -n "$failed" ]; then
      warn "Kontenery zatrzymały się:$failed"
      say "Logi: cd $(display_path "$PLATFORM_DIR") && docker compose logs$failed"
      return 1
    fi
    if [ -z "$pending" ]; then
      say "Kontenery gotowe."
      return 0
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      warn "Po ${OFERTOWNIA_WAIT_SECONDS} s nadal niegotowe:$pending"
      say "Logi: cd $(display_path "$PLATFORM_DIR") && docker compose logs$pending"
      return 1
    fi
    sleep 3
  done
}

print_urls() {
  say "  Aplikacja kandydata:  http://localhost:$(port_of CANDIDATE_WEB_HOST_PORT 3000)"
  say "  Panel pracodawcy:     http://localhost:$(port_of EMPLOYER_WEB_HOST_PORT 3001)"
  say "  Poczta (Mailpit):     http://localhost:$(port_of MAILPIT_HOST_PORT 8025)"
}

# ---------------------------------------------------------------- Jira

# Dane logowania z ATLASSIAN_* albo z pytań w terminalu. Token nie jest nigdzie zapisywany.
jira_credentials() {
  JIRA_SITE="${ATLASSIAN_SITE:-}"
  JIRA_EMAIL="${ATLASSIAN_EMAIL:-}"
  JIRA_TOKEN="${ATLASSIAN_API_TOKEN:-}"
  if [ -n "$JIRA_SITE" ] && [ -n "$JIRA_EMAIL" ] && [ -n "$JIRA_TOKEN" ]; then
    return 0
  fi
  [ -t 0 ] || return 1
  if [ -z "$JIRA_SITE" ]; then
    printf 'Adres Jiry (https://<nazwa>.atlassian.net): '
    read -r JIRA_SITE || return 1
  fi
  if [ -z "$JIRA_EMAIL" ]; then
    printf 'E-mail konta Atlassian: '
    read -r JIRA_EMAIL || return 1
  fi
  if [ -z "$JIRA_TOKEN" ]; then
    printf 'Token API Atlassian (nie będzie widoczny): '
    read -rs JIRA_TOKEN || {
      printf '\n'
      return 1
    }
    printf '\n'
  fi
  [ -n "$JIRA_SITE" ] && [ -n "$JIRA_EMAIL" ] && [ -n "$JIRA_TOKEN" ]
}

run_jira_seed() {
  ATLASSIAN_SITE="$JIRA_SITE" ATLASSIAN_EMAIL="$JIRA_EMAIL" ATLASSIAN_API_TOKEN="$JIRA_TOKEN" \
    python3 "$SCRIPT_DIR/scripts/jira_seed.py" "$@"
}

# ---------------------------------------------------------------- setup

STEPS_DONE=0
STEPS_SKIPPED=0
STEPS_FAILED=0
FAILED_LINES=""
step_done() {
  say "  ✔ $*"
  STEPS_DONE=$((STEPS_DONE + 1))
}
step_skipped() {
  say "  – $* (pomijam)"
  STEPS_SKIPPED=$((STEPS_SKIPPED + 1))
}
step_failed() {
  say "  ✘ $*"
  STEPS_FAILED=$((STEPS_FAILED + 1))
  FAILED_LINES="${FAILED_LINES}  ✘ $*"$'\n'
}

setup_repo() {
  local name="$1" login="$2" full dir private_repo private_git upstream_git is_private origin_url tracking current
  full="ofertownia-$name"
  dir="$(repo_dir "$name")"
  private_repo="$login/$(private_name "$name")"
  private_git="$(private_url "$name" "$login")"
  upstream_git="$(upstream_url "$name")"
  say "-- $full"

  if is_private="$(gh repo view "$private_repo" --json isPrivate --jq .isPrivate 2>/dev/null)"; then
    [ "$is_private" = "true" ] ||
      die "Repozytorium $private_repo istnieje i jest publiczne. Zmień je na prywatne albo usuń, potem uruchom setup ponownie."
    step_skipped "$private_repo już istnieje"
  else
    gh repo create "$private_repo" --private >/dev/null
    step_done "utworzono prywatne repozytorium $private_repo"
  fi

  if [ -d "$dir/.git" ]; then
    if git -C "$dir" remote get-url upstream >/dev/null 2>&1; then
      step_skipped "$(display_path "$dir") jest już sklonowane"
    elif same_url "$(git -C "$dir" remote get-url origin 2>/dev/null || true)" "$upstream_git"; then
      step_skipped "$(display_path "$dir") to już klon źródła"
    else
      die "$(display_path "$dir") jest repozytorium git, ale nie klonem $upstream_git. Przenieś ten katalog w inne miejsce i uruchom setup ponownie."
    fi
  elif [ -e "$dir" ]; then
    die "$(display_path "$dir") istnieje i nie jest repozytorium git. Przenieś go w inne miejsce i uruchom setup ponownie."
  else
    mkdir -p "$OFERTOWNIA_HOME"
    git clone -q "$upstream_git" "$dir"
    step_done "sklonowano $upstream_git"
  fi

  if ! git -C "$dir" remote get-url upstream >/dev/null 2>&1; then
    git -C "$dir" remote rename origin upstream
    step_done "remote origin przemianowany na upstream"
  fi
  git -C "$dir" remote set-url --push upstream no-push

  if origin_url="$(git -C "$dir" remote get-url origin 2>/dev/null)"; then
    same_url "$origin_url" "$private_git" ||
      die "W $(display_path "$dir") remote origin wskazuje na $origin_url zamiast $private_git. Popraw: git -C $(display_path "$dir") remote set-url origin $private_git"
  else
    git -C "$dir" remote add origin "$private_git"
    step_done "remote origin: $private_git"
  fi

  if git -C "$dir" ls-remote --exit-code --heads origin refs/heads/main >/dev/null 2>&1; then
    step_skipped "main jest już w $private_repo"
    tracking="$(git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name 'main@{upstream}' 2>/dev/null || true)"
    if [ "$tracking" != "origin/main" ]; then
      git -C "$dir" fetch -q origin
      git -C "$dir" branch -q --set-upstream-to=origin/main main
    fi
  else
    git -C "$dir" push -q -u origin main
    step_done "wysłano main do $private_repo"
  fi

  current="$(cd "$dir" && gh repo set-default --view 2>/dev/null || true)"
  if [ "$(lower "$current")" = "$(lower "$private_repo")" ]; then
    step_skipped "gh: domyślne repozytorium to już $private_repo"
  else
    (cd "$dir" && gh repo set-default "$private_repo" >/dev/null)
    step_done "gh: domyślne repozytorium $private_repo"
  fi
}

setup_platform_env() {
  local env_file="$PLATFORM_DIR/.env" key password generated=0 day
  [ -f "$PLATFORM_DIR/.env.example" ] || die "Brak pliku $(display_path "$PLATFORM_DIR")/.env.example."
  if [ -f "$env_file" ]; then
    step_skipped "$(display_path "$env_file") już istnieje"
  else
    (
      umask 077
      cp "$PLATFORM_DIR/.env.example" "$env_file"
    )
    step_done "utworzono $(display_path "$env_file") z .env.example"
  fi
  for key in $PASSWORD_KEYS; do
    if [ -z "$(env_get "$key" "$env_file")" ]; then
      password="$(random_password)" ||
        die "Nie udało się wygenerować hasła $key, bo python3 nie działa. $PYTHON_HELP Potem uruchom setup ponownie."
      env_set "$key" "$password" "$env_file"
      generated=$((generated + 1))
    fi
  done
  if [ "$generated" -gt 0 ]; then
    step_done "wygenerowane hasła: $generated"
  else
    step_skipped "hasła są już w .env"
  fi
  day="$(env_get OFERTOWNIA_DATA_DAY "$env_file")"
  if [ -z "$day" ]; then
    env_set OFERTOWNIA_DATA_DAY "$(today)" "$env_file"
    step_done "dzień D danych startowych: $(today)"
  else
    step_skipped "dzień D danych startowych już ustawiony: $day"
  fi
}

setup_service_envs() {
  local svc dir
  for svc in $SERVICE_REPOS; do
    dir="$(repo_dir "$svc")"
    if [ -f "$dir/.env" ]; then
      step_skipped "$(display_path "$dir")/.env już istnieje"
    elif write_service_env "$svc" "$dir"; then
      step_done "utworzono $(display_path "$dir")/.env"
    else
      step_failed "nie utworzono $(display_path "$dir")/.env"
    fi
  done
}

setup_docker() {
  say "Pobieram obrazy..."
  if ! compose pull; then
    step_failed "nie udało się pobrać obrazów (szczegóły wyżej)"
    return 0
  fi
  if ! compose up -d; then
    step_failed "nie udało się uruchomić kontenerów (szczegóły wyżej)"
    return 0
  fi
  if wait_healthy; then
    step_done "kontenery działają"
    print_urls
  else
    step_failed "kontenery nie są gotowe (szczegóły wyżej)"
  fi
}

setup_jira() {
  say "Zadania trafią do projektu OFT w Jirze. Użyj osobnego konta Atlassian, nie konta firmowego."
  if ! jira_credentials; then
    step_failed "Jira: brak danych logowania (ATLASSIAN_SITE, ATLASSIAN_EMAIL, ATLASSIAN_API_TOKEN)"
    return 0
  fi
  say "Jira: $JIRA_SITE, konto $JIRA_EMAIL"
  if ! confirm "Czy to osobne konto Atlassian, a nie konto firmowe? [t/N]"; then
    step_failed "Jira: konto niepotwierdzone, zadania nie zostały założone"
    return 0
  fi
  if run_jira_seed; then
    step_done "zadania OFT-1 … OFT-11 w Jirze"
  else
    step_failed "Jira: nie udało się założyć zadań (szczegóły wyżej)"
  fi
}

cmd_setup() {
  local use_jira=1 use_docker=1 arg login name
  for arg in "$@"; do
    case "$arg" in
      --bez-jiry) use_jira=0 ;;
      --bez-dockera) use_docker=0 ;;
      *) die "Nieznana opcja: $arg (dozwolone: --bez-jiry, --bez-dockera)" ;;
    esac
  done

  say "== Krok 0: narzędzia i konto GitHub"
  require_tool git "https://git-scm.com/downloads"
  require_tool gh "https://cli.github.com"
  require_tool python3 "https://www.python.org/downloads/"
  require_working_python
  require_tool curl "https://curl.se/download.html"
  if [ "$use_docker" -eq 1 ]; then
    require_tool docker "https://docs.docker.com/get-started/get-docker/"
    # shellcheck disable=SC2086
    $OFERTOWNIA_COMPOSE version >/dev/null 2>&1 ||
      die "Brak docker compose v2. Zainstaluj aktualnego Dockera albo uruchom z --bez-dockera."
  fi
  login="$(gh_login)"
  say "Konto GitHub w gh: $login"
  if ! confirm "Czy to Twoje prywatne konto GitHub (nie firmowe)? [t/N]"; then
    say "Przerwano. Zaloguj się na prywatne konto (gh auth login) i uruchom setup ponownie."
    exit 1
  fi

  say "== Krok 1: logowanie gita przez gh"
  gh auth setup-git
  step_done "git wysyła zmiany przez HTTPS z tokenem gh"

  say "== Krok 2: repozytoria w $(display_path "$OFERTOWNIA_HOME")"
  for name in $REPOS; do
    setup_repo "$name" "$login"
  done

  say "== Krok 3: plik .env platformy"
  setup_platform_env

  say "== Krok 4: pliki .env usług"
  setup_service_envs

  say "== Krok 5: kontenery"
  if [ "$use_docker" -eq 1 ]; then
    setup_docker
  else
    step_skipped "kontenery (--bez-dockera)"
  fi

  say "== Krok 6: Jira"
  if [ "$use_jira" -eq 1 ]; then
    setup_jira
  else
    step_skipped "Jira (--bez-jiry)"
  fi

  say ""
  say "== Podsumowanie"
  say "  Zrobione: $STEPS_DONE, pominięte (już gotowe): $STEPS_SKIPPED, nieudane: $STEPS_FAILED."
  printf '%s' "$FAILED_LINES"
  if [ "$STEPS_FAILED" -ne 0 ]; then
    say "Nie wszystko się udało. Popraw problemy oznaczone ✘ i uruchom ./ofertownia.sh setup ponownie."
    exit 1
  fi
  say "Następny krok: ./ofertownia.sh check"
}

# ---------------------------------------------------------------- check

CHECK_FAILURES=0
CHECK_WARNINGS=0
ok() { say "  ✔ $*"; }
attention() {
  say "  ⚠ $*"
  CHECK_WARNINGS=$((CHECK_WARNINGS + 1))
}
bad() {
  say "  ✘ $*"
  CHECK_FAILURES=$((CHECK_FAILURES + 1))
}

check_repo() {
  local name="$1" login="$2" full dir problems="" private url push visibility current copy
  full="ofertownia-$name"
  copy="$login/$(private_name "$name")"
  dir="$(repo_dir "$name")"
  if [ ! -d "$dir/.git" ]; then
    bad "$full: nie ma klonu w $(display_path "$dir")"
    return 0
  fi
  private="$(private_url "$name" "$login")"
  url="$(git -C "$dir" remote get-url origin 2>/dev/null || true)"
  same_url "$url" "$private" ||
    problems="${problems}origin wskazuje na ${url:-(brak)}, a powinien wskazywać na $private"$'\n'
  url="$(git -C "$dir" remote get-url upstream 2>/dev/null || true)"
  same_url "$url" "$(upstream_url "$name")" ||
    problems="${problems}upstream wskazuje na ${url:-(brak)}, a powinien wskazywać na $(upstream_url "$name")"$'\n'
  push="$(git -C "$dir" remote get-url --push upstream 2>/dev/null || true)"
  [ "$push" = "no-push" ] ||
    problems="${problems}upstream ma adres wysyłania ${push:-(brak)}, a powinien być no-push"$'\n'
  visibility="$(gh repo view "$copy" --json isPrivate --jq .isPrivate 2>/dev/null || true)"
  [ "$visibility" = "true" ] ||
    problems="${problems}$copy na GitHubie nie istnieje albo nie jest prywatne"$'\n'
  current="$(cd "$dir" && gh repo set-default --view 2>/dev/null || true)"
  [ "$(lower "$current")" = "$(lower "$copy")" ] ||
    problems="${problems}gh repo set-default: ${current:-(brak)}, powinno być $copy"$'\n'
  if [ -z "$problems" ]; then
    ok "$full"
  else
    bad "$full"
    printf '%s' "$problems" | sed 's/^/      /'
  fi
}

check_url() {
  if curl -fsS -o /dev/null --max-time 5 "$2" 2>/dev/null; then
    ok "$1 ($2)"
  else
    bad "$1 nie odpowiada ($2)"
  fi
}

PY_LIST_PLUGINS='
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
plugins = data.get("plugins") if isinstance(data, dict) else None
if not isinstance(plugins, dict):
    sys.exit(1)
for name in sorted(plugins):
    entries = plugins[name]
    if isinstance(entries, dict):
        entries = [entries]
    versions = sorted({str(e.get("version") or "?") for e in entries if isinstance(e, dict)}) or ["?"]
    print(name + " " + ", ".join(versions))
'

list_claude_plugins() {
  local file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" out
  if [ -f "$file" ] && out="$(python3 -c "$PY_LIST_PLUGINS" "$file" 2>/dev/null)"; then
    if [ -n "$out" ]; then
      printf '%s\n' "$out" | sed 's/^/  • /'
    else
      say "  (brak zainstalowanych wtyczek)"
    fi
  elif command -v claude >/dev/null 2>&1 && out="$(claude plugin list 2>/dev/null)"; then
    printf '%s\n' "$out" | sed 's/^/  /'
  else
    say "  nie udało się odczytać"
  fi
}

check_w2() {
  [ $# -eq 1 ] || die "Użycie: ./ofertownia.sh check --w2 <repozytorium> ($PAIR_REPOS)"
  local name login tmp clone url start end result=0
  name="$(repo_name_from_arg "$1" "$PAIR_REPOS")" || die "Nieznane repozytorium: $1 (dozwolone: $PAIR_REPOS)"
  if [ "$name" = "web" ]; then
    require_tool pnpm "https://pnpm.io/installation"
  else
    require_tool dotnet "https://dotnet.microsoft.com/download"
    require_tool docker "https://docs.docker.com/get-started/get-docker/"
    docker info >/dev/null 2>&1 ||
      die "Testy usługi uruchamiają bazę danych w kontenerze Dockera, a Docker nie odpowiada (docker info kończy się błędem). Uruchom Dockera (na macOS i Windows: Docker Desktop) i spróbuj ponownie."
  fi
  login="$(gh_login)"
  url="$(private_url "$name" "$login")"
  tmp="$(mktemp -d)"
  remove_on_exit "$tmp"
  clone="$tmp/ofertownia-$name"
  say "Klonuję main z $url do katalogu tymczasowego..."
  git clone -q --depth 1 --branch main "$url" "$clone" || die "Nie udało się sklonować $url."
  start="$(date +%s)"
  if [ "$name" = "web" ]; then
    (cd "$clone" && pnpm install && pnpm test) || result=$?
  else
    (cd "$clone" && dotnet test --filter Category=Smoke) || result=$?
  fi
  end="$(date +%s)"
  rm -rf "$tmp"
  say "Czas: $((end - start)) s"
  if [ "$result" -ne 0 ]; then
    say "✘ Wynik: testy nie przeszły (kod $result)"
    say "Testy sprawdzały main Twojej kopii na GitHubie, a nie pliki w Twoim katalogu. Przyczyna jest w komunikatach testów wyżej."
    if [ "$name" != "web" ]; then
      say "Jeśli komunikaty mówią o Dockerze albo kontenerach, sprawdź, czy Docker działa: docker info"
    fi
    exit 1
  fi
  say "✔ Wynik: testy przeszły"
}

cmd_check() {
  if [ "${1:-}" = "--w2" ]; then
    shift
    check_w2 "$@"
    return 0
  fi
  [ $# -eq 0 ] || die "Użycie: ./ofertownia.sh check [--w2 <repozytorium>]"
  local login name day output
  login="$(gh_login)"

  say "Repozytoria (konto GitHub: $login)"
  for name in $REPOS; do
    check_repo "$name" "$login"
  done

  say "Usługi"
  check_url "offers" "http://localhost:$(port_of OFFERS_HOST_PORT 5101)/health"
  check_url "applications" "http://localhost:$(port_of APPLICATIONS_HOST_PORT 5102)/health"
  check_url "candidates" "http://localhost:$(port_of CANDIDATES_HOST_PORT 5103)/health"
  check_url "notifications" "http://localhost:$(port_of NOTIFICATIONS_HOST_PORT 5104)/health"
  check_url "aplikacja kandydata" "http://localhost:$(port_of CANDIDATE_WEB_HOST_PORT 3000)/api/health"
  check_url "panel pracodawcy" "http://localhost:$(port_of EMPLOYER_WEB_HOST_PORT 3001)/api/health"
  check_url "Mailpit" "http://localhost:$(port_of MAILPIT_HOST_PORT 8025)/"

  say "Jira"
  if [ -n "${ATLASSIAN_SITE:-}" ] && [ -n "${ATLASSIAN_EMAIL:-}" ] && [ -n "${ATLASSIAN_API_TOKEN:-}" ]; then
    if output="$(python3 "$SCRIPT_DIR/scripts/jira_seed.py" --check 2>&1)"; then
      ok "zadania OFT-1 … OFT-11 istnieją"
    else
      bad "Jira: brakuje zadań albo nie udało się połączyć"
      printf '%s\n' "$output" | sed 's/^/      /'
    fi
  else
    say "  – pominięto: ustaw ATLASSIAN_SITE, ATLASSIAN_EMAIL i ATLASSIAN_API_TOKEN, żeby sprawdzić zadania w Jirze"
  fi

  say "Wtyczki Claude Code"
  list_claude_plugins

  say "Dane startowe"
  day="$(env_get OFERTOWNIA_DATA_DAY "$PLATFORM_DIR/.env")"
  if [ -z "$day" ]; then
    bad "brak OFERTOWNIA_DATA_DAY w $(display_path "$PLATFORM_DIR")/.env (./ofertownia.sh setup)"
  elif [[ "$day" < "$DATA_DAY_MINIMUM" ]] && ! [[ "$(today)" < "$DATA_DAY_MINIMUM" ]]; then
    # Przed DATA_DAY_MINIMUM dzień D nie może być późniejszy, więc ostrzeżenie ma sens dopiero od tej daty.
    attention "Dzień D: $day. Dane startowe są za stare: ./ofertownia.sh reset-dane"
  else
    ok "dzień D: $day"
  fi

  say ""
  if [ "$CHECK_FAILURES" -gt 0 ]; then
    say "Do poprawy: $CHECK_FAILURES (oznaczone ✘)."
    if [ "$CHECK_WARNINGS" -gt 0 ]; then
      say "Ostrzeżenia: $CHECK_WARNINGS (oznaczone ⚠)."
    fi
    exit 1
  fi
  if [ "$CHECK_WARNINGS" -gt 0 ]; then
    say "Wszystko działa, ale przeczytaj ostrzeżenia: $CHECK_WARNINGS (oznaczone ⚠)."
    return 0
  fi
  say "Wszystko gotowe."
}

# ---------------------------------------------------------------- para

PY_FIND_INVITATION='
import json, sys
wanted = sys.argv[1].lower()
for invitation in json.load(sys.stdin):
    repository = invitation.get("repository") or {}
    if str(repository.get("full_name", "")).lower() == wanted:
        print(invitation["id"])
        break
'

cmd_para() {
  [ $# -eq 2 ] || die "Użycie: ./ofertownia.sh para <login partnera> <repozytorium> ($PAIR_REPOS)"
  local partner="$1" name me copy invitations invitation_id
  name="$(repo_name_from_arg "$2" "$PAIR_REPOS")" || die "Nieznane repozytorium: $2 (dozwolone: $PAIR_REPOS)"
  case "$partner" in
    '' | *[!A-Za-z0-9-]*) die "Nieprawidłowy login GitHub: $partner" ;;
  esac
  me="$(gh_login)"
  [ "$(lower "$partner")" != "$(lower "$me")" ] || die "Podaj login partnera, nie swój."
  copy="$(private_name "$name")"

  gh api -X PUT "repos/$me/$copy/collaborators/$partner" -f permission=push >/dev/null
  say "✔ Zaproszono $partner do $me/$copy (prawo zapisu)."

  invitations="$(gh api 'user/repository_invitations?per_page=100')" ||
    die "Nie udało się pobrać Twoich zaproszeń z GitHuba."
  invitation_id="$(printf '%s' "$invitations" | python3 -c "$PY_FIND_INVITATION" "$partner/$copy")"
  if [ -z "$invitation_id" ]; then
    # shellcheck disable=SC1111  # polski cudzysłów w komunikacie
    say "Partner jeszcze nie zaprosił Ciebie. Uruchom tę komendę jeszcze raz, gdy wykona u siebie „para”."
    return 0
  fi
  gh api -X PATCH "user/repository_invitations/$invitation_id" >/dev/null
  say "✔ Przyjęto zaproszenie do $partner/$copy."
}

# ---------------------------------------------------------------- rebuild, reset-dane

build_source_dir() {
  case "$1" in
    candidate-web | employer-web) repo_dir web ;;
    *) repo_dir "$1" ;;
  esac
}

cmd_rebuild() {
  [ $# -eq 1 ] || die "Użycie: ./ofertownia.sh rebuild <usługa> ($BUILDABLE_SERVICES)"
  local svc="$1" source
  in_list "$svc" "$BUILDABLE_SERVICES" || die "Nieznana usługa: $svc (dozwolone: $BUILDABLE_SERVICES)"
  require_platform
  source="$(build_source_dir "$svc")"
  [ -d "$source" ] || die "Nie ma katalogu $(display_path "$source")."
  in_list postgres "$(compose ps --services --status running | tr '\n' ' ')" ||
    die "Kontenery nie działają. Uruchom je: cd $(display_path "$PLATFORM_DIR") && docker compose up -d"

  say "Buduję $svc z $(display_path "$source")..."
  compose -f compose.yaml -f compose.build.yaml build "$svc"
  compose -f compose.yaml -f compose.build.yaml up -d --no-deps "$svc"
  wait_healthy "$svc" || exit 1
  say "Gotowe: $svc działa z Twojego kodu."
}

PY_POSTGRES_VOLUME='
import json, sys
print(json.load(sys.stdin)["volumes"]["postgres-data"]["name"])
'

cmd_reset_dane() {
  [ $# -eq 0 ] || die "Użycie: ./ofertownia.sh reset-dane"
  local volume
  require_platform
  if ! confirm "To usunie wszystkie zmiany w danych aplikacji. Kontynuować? [t/N]"; then
    say "Przerwano, nic nie zostało zmienione."
    exit 1
  fi
  volume="$(compose config --format json | python3 -c "$PY_POSTGRES_VOLUME")"
  compose down
  if docker volume inspect "$volume" >/dev/null 2>&1; then
    docker volume rm "$volume" >/dev/null
    say "✔ Usunięto wolumen bazy: $volume"
  else
    say "– Wolumenu $volume nie było."
  fi
  env_set OFERTOWNIA_DATA_DAY "$(today)" "$PLATFORM_DIR/.env"
  say "✔ Dzień D danych startowych: $(today)"
  compose up -d
  wait_healthy || exit 1
  print_urls
}

# ---------------------------------------------------------------- aktualizuj

# Po wysłaniu zmian do origin: co z lokalnym katalogiem, który skrypt zostawia bez zmian.
print_local_update_hint() {
  local dir="$1" branch
  branch="$(git -C "$dir" symbolic-ref -q --short HEAD || true)"
  if [ "$branch" = "main" ]; then
    [ "$(git -C "$dir" rev-parse HEAD)" != "$(git -C "$dir" rev-parse refs/remotes/upstream/main)" ] || return 0
    say "  Pliki w $(display_path "$dir") się nie zmieniły. Jesteś na main, więc pobierz zmiany:"
    say "    cd $(quoted_path "$dir") && git pull"
    say "  (zamiast git pull możesz użyć: git merge --ff-only origin/main)"
  elif [ -n "$branch" ]; then
    say "  Twoja gałąź $branch i pliki w $(display_path "$dir") się nie zmieniły."
  else
    say "  Pliki w $(display_path "$dir") się nie zmieniły."
  fi
}

cmd_aktualizuj() {
  [ $# -eq 0 ] || die "Użycie: ./ofertownia.sh aktualizuj"
  local name dir problems=0
  for name in $REPOS; do
    dir="$(repo_dir "$name")"
    if [ ! -d "$dir/.git" ]; then
      say "ofertownia-$name: nie ma klonu w $(display_path "$dir"), pomijam"
      problems=$((problems + 1))
      continue
    fi
    if ! git -C "$dir" fetch -q upstream || ! git -C "$dir" fetch -q origin; then
      say "ofertownia-$name: nie udało się pobrać zmian"
      problems=$((problems + 1))
      continue
    fi
    if ! git -C "$dir" rev-parse -q --verify refs/remotes/upstream/main >/dev/null; then
      say "ofertownia-$name: w upstream nie ma gałęzi main"
      problems=$((problems + 1))
    elif git -C "$dir" rev-parse -q --verify refs/remotes/origin/main >/dev/null &&
      [ "$(git -C "$dir" rev-parse refs/remotes/origin/main)" = "$(git -C "$dir" rev-parse refs/remotes/upstream/main)" ]; then
      say "ofertownia-$name: bez zmian"
    elif ! git -C "$dir" rev-parse -q --verify refs/remotes/origin/main >/dev/null ||
      git -C "$dir" merge-base --is-ancestor refs/remotes/origin/main refs/remotes/upstream/main; then
      if git -C "$dir" push -q origin refs/remotes/upstream/main:refs/heads/main; then
        say "ofertownia-$name: zaktualizowano"
        print_local_update_hint "$dir"
      else
        say "ofertownia-$name: nie udało się wysłać zmian do origin"
        problems=$((problems + 1))
      fi
    else
      say "ofertownia-$name: nie da się przewinąć — zgłoś to prowadzącemu"
      problems=$((problems + 1))
    fi
  done
  [ "$problems" -eq 0 ] || exit 1
}

# ---------------------------------------------------------------- fixtures

# klucz:repozytorium:gałąź
FIXTURES="OFT-7:offers:OFT-7/plan OFT-8:applications:OFT-8/bulk-stage-change OFT-10:applications:OFT-10/application-notes"

clone_repo_for_key() {
  case "$1" in
    OFT-7) printf 'ofertownia-offers\n' ;;
    OFT-8 | OFT-10) printf 'ofertownia-applications\n' ;;
    OFT-9) printf 'ofertownia-candidates\n' ;;
    *) printf '\n' ;;
  esac
}

FIXTURES_PENDING=0
create_fixture() {
  local key="$1" repo="$2" branch="$3" dest url tmp rc=0
  dest="$OFERTOWNIA_HOME/klony/$key/$repo"
  if [ -e "$dest" ]; then
    say "$key: $(display_path "$dest") już istnieje (pomijam)"
    return 0
  fi
  url="$OFERTOWNIA_UPSTREAM/$repo.git"
  git ls-remote --exit-code --heads "$url" "refs/heads/$branch" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -eq 2 ]; then
    say "$key: jeszcze niedostępne"
    FIXTURES_PENDING=1
    return 0
  elif [ "$rc" -ne 0 ]; then
    warn "$key: nie udało się połączyć z $url"
    return 0
  fi

  mkdir -p "$(dirname "$dest")"
  tmp="$dest.tworzenie.$$"
  remove_on_exit "$tmp"
  git clone -q --no-tags --single-branch --branch main "$url" "$tmp"
  git -C "$tmp" fetch -q origin "refs/heads/$branch:refs/heads/$branch"
  git -C "$tmp" checkout -q "$branch" --
  git -C "$tmp" remote remove origin
  printf 'key=%s\nrepo=%s\ncommit=%s\n' "$key" "$repo" "$(git -C "$tmp" rev-parse HEAD)" \
    >"$tmp/.git/$CLONE_INFO_FILE"
  mv "$tmp" "$dest"
  say "$key: $(display_path "$dest") — commit $(git -C "$dest" rev-parse --short HEAD)"
}

cmd_fixtures() {
  if [ "${1:-}" = "reset" ]; then
    shift
    fixtures_reset "$@"
    return 0
  fi
  [ $# -eq 0 ] || die "Użycie: ./ofertownia.sh fixtures [reset]"
  local entry key rest
  for entry in $FIXTURES; do
    key="${entry%%:*}"
    rest="${entry#*:}"
    create_fixture "$key" "ofertownia-${rest%%:*}" "${rest#*:}"
  done
  if [ "$FIXTURES_PENDING" -eq 1 ]; then
    say "Uruchom ./ofertownia.sh fixtures ponownie, gdy prowadzący powie, że brakujące klony są gotowe."
  fi
}

# Odmowy kończą komendę, zanim cokolwiek się zmieni.
# refuse_wrong_dir <powód> [klucz]: komenda uruchomiona poza klonem. Z kluczem podaje dokładną ścieżkę.
refuse_wrong_dir() {
  local target="$OFERTOWNIA_HOME/klony/OFT-N/<repozytorium>" repo=""
  [ -z "${2:-}" ] || repo="$(clone_repo_for_key "$2")"
  [ -z "$repo" ] || target="$OFERTOWNIA_HOME/klony/$2/$repo"
  {
    printf '%s\n' "$1"
    say "Komenda odmówiła: jesteś w złym katalogu. Przejdź do katalogu klonu: cd $(quoted_path "$target")"
  } >&2
  exit 1
}

# refuse_damaged <powód> <klucz> <repozytorium>: katalog jest właściwy, ale klon nie nadaje się do przywrócenia.
refuse_damaged() {
  local again="fixtures"
  [ "$2" != "OFT-9" ] || again="jira-w3 <plik|adres>"
  {
    printf '%s\n' "$1"
    say "Komenda odmówiła: katalog jest właściwy, ale klon jest uszkodzony. Możesz utworzyć go od nowa."
    say "Najpierw skopiuj w inne miejsce pliki, które chcesz zachować, a potem uruchom:"
    say "  cd $(quoted_path "$SCRIPT_DIR")"
    say "  rm -rf $(quoted_path "$OFERTOWNIA_HOME/klony/$2/$3")"
    say "  ./ofertownia.sh $again"
    if [ "$2" = "OFT-9" ]; then
      say "W miejsce <plik|adres> podaj ten sam plik albo adres co poprzednio."
    fi
  } >&2
  exit 1
}

# Gałąź, na której klon zaczyna pracę: z tabeli FIXTURES, a dla klonu z jira-w3 main.
clone_branch_for_key() {
  local entry
  for entry in $FIXTURES; do
    case "$entry" in
      "$1":*)
        printf '%s\n' "${entry##*:}"
        return 0
        ;;
    esac
  done
  printf 'main\n'
}

clone_info_value() {
  awk -v key="$1" 'index($0, key "=") == 1 && !found { print substr($0, length(key) + 2); found = 1 }' "$2"
}

# Kopiuje ścieżki (rozdzielone znakiem NUL, względne) z bieżącego katalogu do $1. Wypisuje ich liczbę.
copy_paths_to() {
  local dest="$1" path count=0
  while IFS= read -r -d '' path; do
    if [ -e "$path" ] || [ -L "$path" ]; then
      mkdir -p "$dest/$(dirname "$path")"
      cp -pRP "$path" "$dest/$path"
      count=$((count + 1))
    fi
  done
  printf '%s\n' "$count"
}

fixtures_reset() {
  [ $# -eq 0 ] || die "Użycie: ./ofertownia.sh fixtures reset (w katalogu klonu)"
  local here home rel key="" repo expected top info info_key info_repo info_commit remotes origin_url \
    push_url login private changes stamp results n copied base branch current env_content had_env=0
  local sha_re='^([0-9a-f]{40}|[0-9a-f]{64})$'

  # 1. Trzy sprawdzenia. Każde kończy komendę, zanim cokolwiek się zmieni.
  here="$(pwd -P)"
  home="$(cd "$OFERTOWNIA_HOME" 2>/dev/null && pwd -P)" ||
    refuse_wrong_dir "Nie ma katalogu $(display_path "$OFERTOWNIA_HOME")."
  case "$here" in
    "$home"/klony/*)
      key="${here#"$home"/klony/}"
      key="${key%%/*}"
      ;;
  esac
  case "$here" in
    "$home"/klony/*/*) ;;
    *) refuse_wrong_dir "Ten katalog ($here) nie jest klonem w $(display_path "$OFERTOWNIA_HOME")/klony/." "$key" ;;
  esac
  rel="${here#"$home"/klony/}"
  repo="${rel#*/}"
  case "$repo" in
    */*) refuse_wrong_dir "To podkatalog klonu, a nie jego główny katalog ($here)." "$key" ;;
  esac
  expected="$(clone_repo_for_key "$key")"
  [ -n "$expected" ] || refuse_wrong_dir "$key nie ma klonu do przywracania (dozwolone: OFT-7, OFT-8, OFT-9, OFT-10)."
  [ "$repo" = "$expected" ] || refuse_wrong_dir "Klon $key to $expected, a ten katalog to $repo." "$key"

  # Katalog jest właściwy. Dalsze odmowy dotyczą stanu klonu.
  [ -d "$here/.git" ] || refuse_damaged "W tym katalogu nie ma repozytorium git (.git)." "$key" "$repo"
  top="$(git -C "$here" rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -z "$top" ] || [ "$(cd "$top" && pwd -P)" != "$here" ]; then
    refuse_damaged "Ten katalog nie jest głównym katalogiem repozytorium git." "$key" "$repo"
  fi

  info="$here/.git/$CLONE_INFO_FILE"
  [ -f "$info" ] ||
    refuse_damaged "Brak pliku .git/$CLONE_INFO_FILE: ten katalog nie powstał przez ./ofertownia.sh fixtures ani jira-w3." "$key" "$repo"
  info_key="$(clone_info_value key "$info")"
  info_repo="$(clone_info_value repo "$info")"
  info_commit="$(clone_info_value commit "$info")"
  [ "$info_key" = "$key" ] && [ "$info_repo" = "$repo" ] ||
    refuse_damaged "Plik .git/$CLONE_INFO_FILE opisuje ${info_key:-?}/${info_repo:-?}, a ten katalog to $key/$repo." "$key" "$repo"
  if [ "$key" != "OFT-9" ]; then
    [[ "$info_commit" =~ $sha_re ]] ||
      refuse_damaged "Plik .git/$CLONE_INFO_FILE nie ma poprawnego wpisu commit=." "$key" "$repo"
    git -C "$here" cat-file -e "$info_commit^{commit}" 2>/dev/null ||
      refuse_damaged "Commitu $info_commit z pliku .git/$CLONE_INFO_FILE nie ma w tym repozytorium." "$key" "$repo"
  fi

  remotes="$(git -C "$here" remote)"
  if [ "$key" = "OFT-9" ]; then
    [ "$remotes" = "origin" ] ||
      refuse_damaged "Klon OFT-9 musi mieć dokładnie jeden remote, origin (ma: $(printf '%s' "${remotes:-brak}" | tr '\n' ' '))." "$key" "$repo"
    login="$(gh_login)"
    private="$(private_url candidates "$login")"
    origin_url="$(git -C "$here" remote get-url origin)"
    push_url="$(git -C "$here" remote get-url --push origin)"
    same_url "$origin_url" "$private" ||
      refuse_damaged "origin wskazuje na $origin_url, a powinien wskazywać na Twoją kopię $private. Popraw: git remote set-url origin $private" "$key" "$repo"
    same_url "$push_url" "$private" ||
      refuse_damaged "Adres wysyłania zmian (push) dla origin to $push_url, a powinien to być adres Twojej kopii $private. Popraw: git remote set-url --push origin $private" "$key" "$repo"
  else
    [ -z "$remotes" ] ||
      refuse_damaged "Klon $key nie może mieć zdalnych repozytoriów (ma: $(printf '%s' "$remotes" | tr '\n' ' '))." "$key" "$repo"
  fi

  # 2. OFT-9: ustawienia w .claude/ muszą być zatwierdzone, bo przywracanie je usunie.
  if [ "$key" = "OFT-9" ]; then
    changes="$(git -C "$here" status --porcelain --untracked-files=all -- .claude)"
    if [ -n "$changes" ]; then
      {
        say "W katalogu .claude/ są niezatwierdzone zmiany:"
        printf '%s\n' "$changes" | sed 's/^/  /'
        say "Najpierw zatwierdź ustawienia (git add .claude && git commit), potem uruchom komendę ponownie."
        say "Nic nie zostało zmienione."
      } >&2
      exit 1
    fi
  fi

  # 3. Wynik pracy zapisany poza klonem.
  stamp="$(date +%Y-%m-%d_%H-%M-%S)"
  results="$OFERTOWNIA_HOME/wyniki/$key/$stamp"
  n=2
  while [ -e "$results" ]; do
    results="$OFERTOWNIA_HOME/wyniki/$key/${stamp}_$n"
    n=$((n + 1))
  done
  mkdir -p "$results/pliki"
  # Punkt wyjścia: commit z pliku opisu klonu, a dla klonu błędu ostatni commit.
  base="$info_commit"
  [ "$key" != "OFT-9" ] || base="HEAD"
  git -C "$here" diff HEAD --binary >"$results/zmiany.patch"
  if [ "$key" != "OFT-9" ] && [ "$(git -C "$here" rev-parse HEAD)" != "$info_commit" ]; then
    git -C "$here" diff "$info_commit" HEAD --binary >"$results/commity.patch"
    say "W klonie są nowe commity: ich zmiany zapisano w commity.patch."
  fi
  copied="$(cd "$here" && {
    git diff "$base" --name-only -z
    git ls-files --others --exclude-standard -z
  } | copy_paths_to "$results/pliki")"
  say "Wynik zapisany w $(display_path "$results") (zmiany.patch, plików w pliki/: $copied)."

  # 4. Powrót na gałąź klonu i do stanu początkowego.
  branch="$(clone_branch_for_key "$key")"
  current="$(git -C "$here" symbolic-ref -q --short HEAD || true)"
  if [ "$key" = "OFT-9" ]; then
    if [ -f "$here/.env" ]; then
      had_env=1
      env_content="$(
        cat "$here/.env"
        printf x
      )"
      env_content="${env_content%x}"
    fi
    git -C "$here" checkout -q -f "$branch"
  else
    git -C "$here" checkout -q -f -B "$branch" "$info_commit"
  fi
  git -C "$here" clean -q -fdx
  if [ "$had_env" -eq 1 ]; then
    (
      umask 077
      printf '%s' "$env_content" >"$here/.env"
    )
  fi
  if [ -n "$current" ] && [ "$current" != "$branch" ]; then
    say "Gałąź $current została w klonie. Klon jest z powrotem na gałęzi $branch."
  fi
  if [ "$key" = "OFT-9" ]; then
    say "Gotowe: klon wrócił do ostatniego commita na gałęzi $branch."
  else
    say "Gotowe: klon wrócił do stanu początkowego."
  fi
}

# ---------------------------------------------------------------- zapas

backup_repo_for_key() {
  case "$1" in
    OFT-2) printf 'notifications\n' ;;
    OFT-3) printf 'offers\n' ;;
    OFT-4) printf 'candidates\n' ;;
    OFT-5) printf 'applications\n' ;;
    OFT-6) printf 'web\n' ;;
    *) printf '\n' ;;
  esac
}

apply_backup_impl() {
  local dir="$1" sha="$2" list status path
  list="$(mktemp)"
  remove_on_exit "$list"
  git -C "$dir" diff --no-renames --name-status -z main "$sha" >"$list"
  while IFS= read -r -d '' status && IFS= read -r -d '' path; do
    case "$status" in
      D)
        rm -f "$dir/$path"
        say "  usunięty: $path"
        ;;
      A)
        git -C "$dir" checkout -q "$sha" -- "$path"
        say "  nowy:     $path"
        ;;
      *)
        git -C "$dir" checkout -q "$sha" -- "$path"
        say "  zmieniony: $path"
        ;;
    esac
  done <"$list"
  git -C "$dir" reset -q
}

# Stan plików w katalogu roboczym (śledzone i nowe, bez ignorowanych) jako drzewo gita.
worktree_tree() {
  local index="$1/.git/$BACKUP_STATE_FILE.index" tree rc=0
  rm -f "$index"
  tree="$(GIT_INDEX_FILE="$index" git -C "$1" add -A && GIT_INDEX_FILE="$index" git -C "$1" write-tree)" || rc=$?
  rm -f "$index"
  [ "$rc" -eq 0 ] || return "$rc"
  printf '%s\n' "$tree"
}

print_stash_advice() {
  local key="$1" here
  here="$(quoted_path "$2")"
  # shellcheck disable=SC1111  # polski cudzysłów w komunikacie
  say "Twoje niezatwierdzone zmiany są w schowku gita: „przed zapasem $key”."
  say "  Podgląd:"
  say "    cd $here && git stash show -p --include-untracked"
  say "  Powrót do Twojej wersji (usuwa kopię z zapasu i wszystko, co zmieniłeś po niej):"
  say "    cd $here && git checkout -- . && git clean -fd && git stash pop"
}

cmd_zapas() {
  [ $# -eq 2 ] || die "Użycie: ./ofertownia.sh zapas OFT-N plan|impl (OFT-2 … OFT-6)"
  local key="$1" kind="$2" name dir branch sha state rc=0
  case "$kind" in
    plan | impl) ;;
    *) die "Drugi argument to plan albo impl." ;;
  esac
  name="$(backup_repo_for_key "$key")"
  [ -n "$name" ] || die "Zapas jest dla OFT-2 … OFT-6, a nie dla $key."
  dir="$(repo_dir "$name")"
  [ -d "$dir/.git" ] || die "Nie ma repozytorium $(display_path "$dir"). Najpierw uruchom ./ofertownia.sh setup."
  branch="zapas/$key-$kind"

  git -C "$dir" ls-remote --exit-code --heads upstream "refs/heads/$branch" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -eq 2 ]; then
    say "Zapas jeszcze niedostępny. Uruchom ./ofertownia.sh zapas $key $kind ponownie, gdy prowadzący powie, że jest gotowy."
    exit 1
  elif [ "$rc" -ne 0 ]; then
    die "Nie udało się połączyć z upstream w $(display_path "$dir")."
  fi
  git -C "$dir" fetch -q upstream "refs/heads/$branch"
  sha="$(git -C "$dir" rev-parse FETCH_HEAD)"

  # Niezmieniona kopia z poprzedniego zapasu nie trafia do schowka. Dzięki temu na górze schowka
  # zostają zmiany sprzed pierwszego zapasu i jedno „git stash pop” do nich wraca.
  state="$dir/.git/$BACKUP_STATE_FILE"
  if [ -n "$(git -C "$dir" status --porcelain)" ]; then
    if [ -f "$state" ] && [ "$(cat "$state")" = "$(worktree_tree "$dir")" ]; then
      say "Zmiany w $(display_path "$dir") to tylko niezmieniona kopia z poprzedniego zapasu, więc nie trafiają do schowka."
    else
      git -C "$dir" stash push -q -u -m "przed zapasem $key"
    fi
  fi

  if [ "$kind" = "plan" ]; then
    git -C "$dir" cat-file -e "$sha:.plans" 2>/dev/null || die "Zapas $branch nie ma katalogu .plans/."
    git -C "$dir" checkout -q "$sha" -- .plans/
    git -C "$dir" reset -q -- .plans/
    say "Skopiowano plan do $(display_path "$dir")/.plans/:"
    git -C "$dir" status --porcelain --untracked-files=all -- .plans/ | sed 's/^/  /'
    say "Następny krok: przejrzyj plan w .plans/ i przejdź do implementacji. Nic nie zostało zatwierdzone."
  else
    say "Skopiowano implementację do $(display_path "$dir"):"
    apply_backup_impl "$dir" "$sha"
    say "Następny krok: przejrzyj zmiany (git status, git diff) i uruchom testy. Nic nie zostało zatwierdzone."
  fi
  worktree_tree "$dir" >"$state" || rm -f "$state"

  case "$(git -C "$dir" stash list -n 1)" in
    *": przed zapasem $key") print_stash_advice "$key" "$dir" ;;
  esac
}

# ---------------------------------------------------------------- jira-w3

cmd_jira_w3() {
  [ $# -eq 1 ] || die "Użycie: ./ofertownia.sh jira-w3 <plik|adres>"
  local source="$1" text jira_updated="nie" dest tmp login
  text="$(mktemp)"
  remove_on_exit "$text"
  case "$source" in
    http*) curl -fsSL "$source" -o "$text" || die "Nie udało się pobrać $source." ;;
    *)
      [ -f "$source" ] || die "Nie ma pliku $source."
      cp "$source" "$text"
      ;;
  esac

  say "== Jira: nowy opis OFT-9"
  if jira_credentials; then
    if run_jira_seed --replace-description OFT-9 --file "$text"; then
      jira_updated="tak"
    else
      say "Nie udało się zaktualizować OFT-9 (błąd wyżej). Klon przygotuję mimo to."
    fi
  else
    say "Brak danych logowania do Jiry (ATLASSIAN_SITE, ATLASSIAN_EMAIL, ATLASSIAN_API_TOKEN): pomijam."
  fi

  say "== Klon ofertownia-candidates"
  dest="$OFERTOWNIA_HOME/klony/OFT-9/ofertownia-candidates"
  if [ -e "$dest" ]; then
    say "$(display_path "$dest") już istnieje. Powrót do stanu początkowego:"
    say "  cd $(display_path "$dest") && $(display_path "$SCRIPT_DIR")/ofertownia.sh fixtures reset"
  else
    login="$(gh_login)"
    mkdir -p "$(dirname "$dest")"
    tmp="$dest.tworzenie.$$"
    remove_on_exit "$tmp"
    git clone -q --branch main "$(private_url candidates "$login")" "$tmp"
    (cd "$tmp" && gh repo set-default "$login/$(private_name candidates)" >/dev/null)
    write_service_env candidates "$tmp" || true
    printf 'key=OFT-9\nrepo=ofertownia-candidates\n' >"$tmp/.git/$CLONE_INFO_FILE"
    mv "$tmp" "$dest"
    say "Utworzono $(display_path "$dest")."
  fi

  say ""
  say "Podsumowanie:"
  say "  Jira zaktualizowana: $jira_updated"
  say "  Klon: $(display_path "$dest")"
}

# ---------------------------------------------------------------- pomoc

usage() {
  local home
  home="$(display_path "$OFERTOWNIA_HOME")"
  cat <<EOF
Ofertownia: przygotowanie i obsługa środowiska na Twoim komputerze.

Użycie: ./ofertownia.sh <komenda> [argumenty]

Komendy:
  setup [--bez-jiry] [--bez-dockera]
      Przygotowuje wszystko: prywatne kopie repozytoriów na GitHubie, klony w $home,
      pliki .env, kontenery i zadania w Jirze. Można uruchamiać wielokrotnie.
  check [--w2 <repozytorium>]
      Sprawdza repozytoria, usługi, Jirę, wtyczki Claude Code i datę danych startowych.
      Z --w2 klonuje main Twojej kopii do katalogu tymczasowego i uruchamia szybkie testy.
  para <login partnera> <repozytorium>
      Zaprasza partnera do Twojej kopii repozytorium i przyjmuje jego zaproszenie.
  rebuild <usługa>
      Buduje obraz usługi z Twojego kodu i uruchamia go ponownie
      ($BUILDABLE_SERVICES).
  reset-dane
      Usuwa dane aplikacji i ładuje dane startowe od nowa, z dniem D ustawionym na dziś.
  aktualizuj
      Przenosi nowe zmiany z repozytoriów źródłowych do Twoich kopii na GitHubie.
  fixtures
      Tworzy brakujące klony zadań OFT-7, OFT-8 i OFT-10 w $home/klony/.
  fixtures reset
      W katalogu klonu: zapisuje wynik w $home/wyniki/ i przywraca klon do stanu początkowego.
  zapas OFT-N plan|impl
      Kopiuje gotowy plan albo implementację zadania (OFT-2 … OFT-6) do repozytorium, bez commita.
  jira-w3 <plik|adres>
      Podmienia opis OFT-9 w Jirze i tworzy klon $home/klony/OFT-9/ofertownia-candidates.
  help
      Ta pomoc.
EOF
}

main() {
  local command="${1:-help}"
  if [ $# -gt 0 ]; then shift; fi
  case "$command" in
    setup) cmd_setup "$@" ;;
    check) cmd_check "$@" ;;
    para) cmd_para "$@" ;;
    rebuild) cmd_rebuild "$@" ;;
    reset-dane) cmd_reset_dane "$@" ;;
    aktualizuj) cmd_aktualizuj "$@" ;;
    fixtures) cmd_fixtures "$@" ;;
    zapas) cmd_zapas "$@" ;;
    jira-w3) cmd_jira_w3 "$@" ;;
    help | -h | --help) usage ;;
    *)
      printf 'Nieznana komenda: %s\n\n' "$command" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
