# ofertownia-platform

Repozytorium uruchomieniowe Ofertowni. Uruchamia wszystkie usługi w kontenerach, zakłada bazy danych,
trzyma dane startowe i skrypt `ofertownia.sh`, który przygotowuje środowisko na Twoim komputerze.
Kod usług jest w osobnych repozytoriach `ofertownia-<usługa>`.

## Co tu jest

| Ścieżka | Co to jest |
|---|---|
| `ofertownia.sh` | przygotowanie i obsługa środowiska, lista komend niżej |
| `ofertownia.ps1` | to samo na Windows, przez WSL2 |
| `compose.yaml` | dziewięć kontenerów: cztery usługi .NET, dwie aplikacje web, Postgres, RabbitMQ i Mailpit |
| `compose.local.yaml` | nakładka, która buduje wszystkie obrazy z repozytoriów leżących obok tego |
| `compose.build.yaml` | nakładka dla `./ofertownia.sh rebuild`: buduje jedną usługę z `~/ofertownia/ofertownia-<usługa>` |
| `.env.example` | wzór pliku `.env`: hasła, dzień D danych startowych, obrazy i porty |
| `postgres/init/` | zakłada bazę i użytkownika dla każdej usługi przy pierwszym starcie Postgresa |
| `seed/` | generator danych startowych, gotowe pliki i skrypt, który kopiuje je do repozytoriów usług |
| `jira/` | opisy zadań projektu w Jirze |
| `scripts/jira_seed.py` | zakłada te zadania w Jirze |
| `scripts/check-contracts.sh` | porównuje kopie kontraktów z oryginałami |
| `docs/mapa-uslug.md` | usługi, porty, wywołania między usługami, zdarzenia i diagram |
| `tests/` | testy skryptów |

## Wymagania

- git, GitHub CLI (`gh`) zalogowany na Twoje prywatne konto, Docker z Compose v2, Python 3, curl.
- Do `check --w2`: .NET SDK 10 i działający Docker (usługi, bo testy uruchamiają bazę w kontenerze) albo
  Node.js z pnpm (`ofertownia-web`).
- macOS, Linux albo Windows z WSL2. Skrypt działa także z bashem 3.2, który jest domyślny na macOS.

## Szybki start

```bash
git clone https://github.com/hculap/ofertownia-platform.git
cd ofertownia-platform
./ofertownia.sh setup
./ofertownia.sh check
```

`setup` najpierw pyta, czy `gh` jest zalogowany na Twoje prywatne konto. Po potwierdzeniu:

1. ustawia logowanie gita przez `gh`,
2. tworzy na Twoim koncie prywatne kopie sześciu repozytoriów i klonuje je do `~/ofertownia`.
   `origin` to Twoja kopia, `upstream` to repozytorium źródłowe, z którego można tylko pobierać,
3. tworzy `~/ofertownia/ofertownia-platform/.env` z wygenerowanymi hasłami i dniem D,
4. zapisuje plik `.env` z adresem bazy w każdym repozytorium usługi .NET,
5. pobiera obrazy i uruchamia kontenery,
6. zakłada zadania w Jirze (pyta o adres, e-mail i token API, chyba że są w `ATLASSIAN_SITE`,
   `ATLASSIAN_EMAIL` i `ATLASSIAN_API_TOKEN`). Użyj osobnego konta Atlassian, nie firmowego.

`setup` można uruchamiać wielokrotnie: pomija to, co już jest gotowe, i nie zmienia istniejących haseł
ani dnia D. Opcje `--bez-dockera` i `--bez-jiry` pomijają kroki 5 i 6.

Po starcie:

- aplikacja kandydata: http://localhost:3000
- panel pracodawcy: http://localhost:3001
- podgląd wysłanych e-maili (Mailpit): http://localhost:8025

## Komendy `ofertownia.sh`

| Komenda | Co robi |
|---|---|
| `setup [--bez-jiry] [--bez-dockera]` | przygotowuje wszystko, opis wyżej |
| `check` | sprawdza repozytoria, usługi, Jirę, wtyczki Claude Code i datę danych startowych |
| `check --w2 <repozytorium>` | klonuje `main` Twojej kopii do katalogu tymczasowego i uruchamia szybkie testy |
| `para <login> <repozytorium>` | zaprasza partnera do Twojej kopii repozytorium i przyjmuje jego zaproszenie do jego kopii |
| `rebuild <usługa>` | buduje obraz usługi z kodu w `~/ofertownia` i uruchamia go ponownie |
| `reset-dane` | usuwa dane z bazy i ładuje dane startowe od nowa, z dniem D ustawionym na dziś (pyta o zgodę) |
| `aktualizuj` | przenosi nowe commity z repozytoriów źródłowych do `main` Twoich kopii na GitHubie |
| `fixtures` | tworzy brakujące klony gałęzi zadań w `~/ofertownia/klony/<klucz>/<repozytorium>` |
| `fixtures reset` | uruchomione w katalogu klonu: zapisuje zmiany w `~/ofertownia/wyniki/<klucz>/` i przywraca klon do stanu początkowego |
| `zapas <klucz> plan\|impl` | kopiuje gotowy plan albo implementację zadania do repozytorium, bez commita |
| `jira-w3 <plik\|adres>` | podmienia opis zgłoszenia błędu w Jirze i tworzy klon `ofertownia-candidates` w `~/ofertownia/klony/` |
| `help` | lista komend |

`fixtures reset` niczego nie zmienia, jeśli nie jest uruchomione w głównym katalogu klonu z
`~/ofertownia/klony/`. Najpierw sprawdza katalog i stan klonu, a dopiero potem zapisuje wynik
i przywraca pliki.

Zmienne środowiska zmieniają domyślne ustawienia skryptu (opis na początku `ofertownia.sh`):
`OFERTOWNIA_HOME` (katalog z repozytoriami, domyślnie `~/ofertownia`), `OFERTOWNIA_UPSTREAM`,
`OFERTOWNIA_GITHUB`, `OFERTOWNIA_COMPOSE`, `OFERTOWNIA_WAIT_SECONDS`.

## Kontenery bez skryptu

Wszystkie komendy uruchamiaj w katalogu z plikiem `.env` (`cp .env.example .env` i uzupełnij puste
wartości, albo użyj `./ofertownia.sh setup`).

```bash
docker compose up -d                 # gotowe obrazy z GitHub Container Registry
docker compose ps                    # stan kontenerów
docker compose logs -f offers        # logi jednej usługi
docker compose down                  # zatrzymanie, dane w bazie zostają
docker compose down -v               # zatrzymanie i usunięcie danych
```

Obrazy zbudowane z repozytoriów leżących obok tego (np. wszystkie w `~/ofertownia`):

```bash
docker compose -f compose.yaml -f compose.local.yaml up -d --build
```

Porty na komputerze są dostępne tylko pod `127.0.0.1`. Zajęty port zmienisz w `.env` (zmienne
`*_HOST_PORT`). Po zmianie `POSTGRES_HOST_PORT` popraw też pliki `.env` w repozytoriach usług.
Pełna lista portów i połączeń między usługami: [docs/mapa-uslug.md](docs/mapa-uslug.md).

## Dane startowe

Każda usługa ładuje swoje dane startowe przy pierwszym starcie z pustą bazą. Daty w danych liczą się
względem dnia D (`OFERTOWNIA_DATA_DAY` w `.env`). `./ofertownia.sh check` ostrzega, gdy dzień D jest za
wczesny, a `./ofertownia.sh reset-dane` ładuje dane od nowa z dzisiejszą datą. Szczegóły, w tym jak
zmienić dane: [seed/README.md](seed/README.md).

## Kontrakty

```bash
scripts/check-contracts.sh [katalog-z-repozytoriami]
```

Porównuje każdy plik `contracts/consumed/<usługa>/` w repozytoriach `ofertownia-*` z oryginałem
w `contracts/provided/` repozytorium tej usługi i pokazuje różnice. Domyślnie szuka repozytoriów obok
tego repozytorium. Kończy się kodem 1, gdy któraś kopia się różni albo nie ma oryginału.

## Zadania w Jirze

```bash
python3 scripts/jira_seed.py --dry-run --out zadania.json   # bez łączenia z Jirą
python3 scripts/jira_seed.py                                # zakłada zadania w projekcie OFT
python3 scripts/jira_seed.py --check                        # sprawdza, czy wszystkie istnieją
```

Skrypt zakłada zadania w kolejności numerów i sprawdza, czy Jira nadała im oczekiwane klucze. Ponowne
uruchomienie pomija zadania, które już istnieją. Jeśli klucze się nie zgadzają, skrypt zatrzymuje się
i opisuje, jak założyć projekt od nowa.

## Testy

```bash
tests/run.sh
```

Testy działają w katalogu tymczasowym: lokalne repozytoria zamiast GitHuba, atrapy `gh`, `docker`,
`dotnet`, `curl`, `claude` i `date`, osobny katalog domowy. Nie dotykają `~/ofertownia`, GitHuba, Dockera, Jiry
ani usług uruchomionych na tym komputerze. Wynik to PASS albo FAIL dla każdego przypadku. Testy konwersji opisów zadań do formatu Jiry są w
`tests/test_jira_seed.py` (uruchamia je też `tests/run.sh`).

## Windows

Skrypt działa w WSL2. Najprościej sklonować repozytorium i uruchamiać `./ofertownia.sh` w terminalu
Ubuntu. Z PowerShella można użyć `.\ofertownia.ps1 <komenda>`, który przekazuje wszystkie argumenty
do `./ofertownia.sh` w WSL2. Docker Desktop musi mieć włączoną integrację z WSL2.
