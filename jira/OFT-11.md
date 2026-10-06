---
key: OFT-11
typ: Zadanie
tytul: "Filtry i stronicowanie w dzienniku wysyłek dla administratora"
---

### Kontekst

Wsparcie sprawdza w dzienniku wysyłek, czy kandydat albo pracodawca dostał wiadomość, np. potwierdzenie złożenia aplikacji. `GET /admin/notifications` zwraca dziś ostatnie 50 wpisów, bez filtrów. Starszego wpisu nie da się znaleźć, a przy kilkuset wysyłkach dziennie 50 wpisów to kilka minut.

### Czego potrzebujemy

Filtry i stronicowanie w `GET /admin/notifications`.

### Kryteria akceptacji

- Filtry: identyfikator aplikacji, szablon, wynik wysyłki (wysłano, pominięto, błąd) i zakres dat.
- Filtry łączą się ze sobą: wpis musi spełnić wszystkie podane warunki.
- Wyniki od najnowszych, podzielone na strony.
- Błędna wartość filtra: 400 w formacie błędów z kontraktu.
- Odpowiedź bez danych osobowych, tak jak dziś.
- Kontrakt w `contracts/provided/` uzupełniony.

### Poza zakresem

- Ekran dziennika w panelu.
- Eksport dziennika do pliku.
