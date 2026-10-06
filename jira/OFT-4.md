---
key: OFT-4
typ: Zadanie
tytul: "Pobranie kopii swoich danych przez kandydata"
---

### Kontekst

Kandydaci coraz częściej proszą wsparcie o kopię danych, które o nich przechowujemy. Wsparcie robi to ręcznie: wyciąga dane z bazy i wysyła plik mailem. Trwa to kilka dni i wymaga dostępu do bazy. Chcemy, żeby kandydat sam pobrał kopię swoich danych z profilu.

### Czego potrzebujemy

Endpoint, który zwraca zalogowanemu kandydatowi plik JSON z jego danymi.

### Kryteria akceptacji

- `GET /candidate/profile/export` zwraca plik `ofertownia-moje-dane.json`, tylko dla zalogowanego kandydata (nagłówek użytkownika demo, jak w pozostałych endpointach kandydata).
- Plik zawiera komplet danych kandydata przechowywanych w Ofertowni: dane profilu, aktualne zgody, historię zmian zgód z datami i historię jego aplikacji.
- Dla profilu zanonimizowanego endpoint zwraca 404.
- Polskie znaki są w pliku czytelne (UTF-8).

### Uwagi techniczne

- Zmiana tylko w usłudze kandydatów.
- Żeby wsparcie mogło sprawdzić, co kandydat dostał, po wygenerowaniu pliku zapisujemy jego treść w logu aplikacji (poziom Information).
- Kontrakt w `contracts/provided/` uzupełnić o nowy endpoint.
