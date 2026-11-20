# ofertownia-platform

Repozytorium uruchomieniowe Ofertowni: konfiguracja kontenerów, dane startowe i skrypty pomocnicze. Kod usług jest w osobnych repozytoriach `ofertownia-<usługa>`. Mapa usług, zdarzeń i portów: `docs/mapa-uslug.md`.

## Co tu jest
- `compose.yaml` (wszystkie kontenery), nakładki `compose.local.yaml` i `compose.build.yaml`, `.env.example`.
- `postgres/init/`: baza i użytkownik dla każdej usługi.
- `seed/`: generator danych startowych i gotowe pliki dla usług.
- `jira/` i `scripts/jira_seed.py`: zadania projektu w Jirze.
- `scripts/check-contracts.sh`: porównanie kopii kontraktów z oryginałami.

## Jak uruchomić
- `./ofertownia.sh help`: lista komend. `./ofertownia.sh setup` przygotowuje wszystko, `./ofertownia.sh check` sprawdza stan.
- `tests/run.sh`: testy skryptów w katalogu tymczasowym (bez GitHuba, Dockera i Jiry).

## Zasady
- Nie czytaj plików `.env`.
- W `seed/` tylko dane wymyślone, bez prawdziwych imion, adresów e-mail i numerów telefonów.
- `ofertownia.sh` musi działać z bashem 3.2 (macOS): bez tablic asocjacyjnych, `mapfile`, `${x,,}` i opcji dostępnych tylko w narzędziach GNU.
- Zmiana w `ofertownia.sh` razem z przypadkiem w `tests/run.sh`.
