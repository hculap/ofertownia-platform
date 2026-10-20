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

# Pyta o potwierdzenie. Zgoda tylko po odpowiedzi „t”.
confirm() {
  local answer=""
  printf '%s ' "$1"
  read -r answer || answer=""
  case "$answer" in
    t | T) return 0 ;;
  esac
  return 1
}

today() { date +%Y-%m-%d; }

random_password() {
  python3 -c 'import secrets, string; a = string.ascii_letters + string.digits; print("LOKALNE_HASLO_" + "".join(secrets.choice(a) for _ in range(12)))'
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
private_url() { printf '%s/%s/ofertownia-%s.git\n' "$OFERTOWNIA_GITHUB" "$2" "$1"; }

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

SUMMARY=""
SETUP_FAILED=0
step_done() {
  say "  ✔ $*"
  SUMMARY="${SUMMARY}  ✔ $*"$'\n'
}
step_skipped() {
  say "  – $* (pomijam)"
  SUMMARY="${SUMMARY}  – $*"$'\n'
}
step_failed() {
  say "  ✘ $*"
  SUMMARY="${SUMMARY}  ✘ $*"$'\n'
  SETUP_FAILED=1
}

setup_repo() {
  local name="$1" login="$2" full dir private_repo private_git upstream_git is_private origin_url tracking current
  full="ofertownia-$name"
  dir="$(repo_dir "$name")"
  private_repo="$login/$full"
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
  local env_file="$PLATFORM_DIR/.env" key generated=0 day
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
      env_set "$key" "$(random_password)" "$env_file"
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
  printf '%s' "$SUMMARY"
  if [ "$SETUP_FAILED" -ne 0 ]; then
    say "Nie wszystko się udało. Popraw problemy oznaczone ✘ i uruchom ./ofertownia.sh setup ponownie."
    exit 1
  fi
  say "Następny krok: ./ofertownia.sh check"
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
  help
      Ta pomoc.
EOF
}

main() {
  local command="${1:-help}"
  if [ $# -gt 0 ]; then shift; fi
  case "$command" in
    setup) cmd_setup "$@" ;;
    help | -h | --help) usage ;;
    *)
      printf 'Nieznana komenda: %s\n\n' "$command" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
