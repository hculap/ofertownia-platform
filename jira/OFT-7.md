---
key: OFT-7
typ: Zadanie
tytul: "Tryb pracy w ogłoszeniu: stacjonarna, hybrydowa, zdalna"
---

### Kontekst

Kandydaci coraz częściej szukają pracy zdalnej albo hybrydowej i piszą do wsparcia, że nie da się jej odfiltrować. Pracodawcy wpisują tryb pracy w treść ogłoszenia, każdy inaczej.

### Czego potrzebujemy

Ogłoszenie dostaje pole „tryb pracy” z trzema wartościami: stacjonarna, hybrydowa, zdalna. Pracodawca ustawia je w API pracodawcy. Kandydat widzi je w ogłoszeniu i filtruje po nim listę.

### Kryteria akceptacji

- Publiczna lista `GET /offers` przyjmuje filtr trybu pracy, także kilka wartości naraz (np. hybrydowa i zdalna).
- `GET /offers/{id}` i odpowiedzi API pracodawcy zwracają tryb pracy.
- Pracodawca ustawia tryb pracy przy tworzeniu i edycji ogłoszenia.
- Nieznana wartość trybu pracy w filtrze albo w treści żądania: 400 w formacie błędów z kontraktu.
- Zdarzenie publikacji ogłoszenia zawiera tryb pracy.
- Kontrakt w `contracts/provided/` uzupełniony.

### Poza zakresem

- Zmiany w aplikacji kandydata i w panelu pracodawcy (osobne zadania).
