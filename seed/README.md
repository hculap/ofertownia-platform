# Dane startowe

Dane startowe Ofertowni są wymyślone i deterministyczne: `seed/generate.py` używa stałego ziarna
losowania, więc każde uruchomienie daje te same pliki.

## Pliki

| Plik | Dla kogo | Zawartość |
|---|---|---|
| `out/offers-seed.json` | ofertownia-offers | pracodawcy, osoby z firm, ogłoszenia, wyświetlenia ogłoszeń |
| `out/applications-seed.json` | ofertownia-applications | aplikacje, historia etapów, wyświetlenia formularza |
| `out/candidates-seed.json` | ofertownia-candidates | kandydaci, aktualne zgody, historia zgód |
| `out/notifications-seed.json` | ofertownia-notifications | dziennik wysyłek |
| `out/expected.json` | testy i atrapy | liczby kontrolne dla ogłoszeń |

Nazwy pól odpowiadają kolumnom w bazie usługi (`salaryMin` → `salary_min`).

## Daty

Daty są zapisane względem dnia D, np. `D-18T10:15` oznacza: dzień D o 00:00 UTC, minus 18 dni,
plus 10 godzin i 15 minut. Usługa zamienia je na prawdziwe daty przy ładowaniu, na podstawie
ustawienia `Seed__DataDay` (w compose to `OFERTOWNIA_DATA_DAY` z pliku `.env`). Dzięki temu dane
wyglądają aktualnie bez względu na to, kiedy zostały wygenerowane.

Wyświetlenia są zapisane zwięźle, jako tablice:

- `offerViews`: `[offerId, czas, źródło]`
- `formViews`: `[offerId, czas, źródło, candidateId albo null]`

## Ładowanie w usługach

Usługa ładuje swój plik przy starcie, gdy `Seed__Enabled=true` i jej baza jest pusta. Jeśli w bazie
są już dane, ładowanie jest pomijane. Dane od nowa, z dniem D ustawionym na dziś:
`./ofertownia.sh reset-dane`.

## Zmiana danych

1. Zmień `seed/generate.py`. Plików w `out/` nie edytujemy ręcznie.
2. `python3 seed/generate.py`
3. `seed/distribute.sh` kopiuje cztery pliki usług do repozytoriów obok
   (`../ofertownia-<usługa>/seed/`). Repozytoria w innym miejscu: `seed/distribute.sh <katalog>`.
4. W każdym repozytorium usługi zatwierdź nowy plik razem ze zmianą kodu, która go potrzebuje.

W danych są tylko wymyślone osoby i adresy w domenie `example.test`.
