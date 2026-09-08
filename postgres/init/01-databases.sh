#!/bin/bash
# Zakłada użytkownika i bazę dla każdej usługi.
#
# Obraz Postgresa uruchamia ten plik tylko przy pierwszym starcie, gdy katalog danych jest pusty.
# Hasła przychodzą ze zmiennych środowiska ustawionych w compose.yaml (OFFERS_DB_PASSWORD itd.).
# Każdy użytkownik jest właścicielem tylko swojej bazy i nie może łączyć się z bazami innych usług.
set -euo pipefail

create_service_database() {
  local name="$1" password="$2"
  if [ -z "$password" ]; then
    echo "Brak hasła dla bazy $name (zmienna ${name^^}_DB_PASSWORD)." >&2
    exit 1
  fi
  echo "Tworzę użytkownika i bazę: $name"
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
    --set=name="$name" --set=password="$password" <<'SQL'
CREATE ROLE :"name" WITH LOGIN PASSWORD :'password';
CREATE DATABASE :"name" OWNER :"name";
REVOKE ALL ON DATABASE :"name" FROM PUBLIC;
SQL
}

create_service_database offers "${OFFERS_DB_PASSWORD:-}"
create_service_database applications "${APPLICATIONS_DB_PASSWORD:-}"
create_service_database candidates "${CANDIDATES_DB_PASSWORD:-}"
create_service_database notifications "${NOTIFICATIONS_DB_PASSWORD:-}"
