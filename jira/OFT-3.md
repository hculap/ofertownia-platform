---
key: OFT-3
typ: Zadanie
tytul: "Wznowienie wygasłego ogłoszenia przez pracodawcę"
---

### Kontekst

Ogłoszenie wygasa samo po dacie ważności. Pracodawcy, którzy nikogo jeszcze nie zatrudnili, piszą do wsparcia z prośbą o „przywrócenie” ogłoszenia. Dziś muszą utworzyć nowe ogłoszenie i tracą przy tym aplikacje i statystyki starego. Chcemy, żeby pracodawca sam wznowił wygasłe ogłoszenie i miał je znowu widoczne przez pełne 30 dni.

### Czego potrzebujemy

Akcja „wznów” dla wygasłego ogłoszenia w API pracodawcy. Wznowione ogłoszenie znowu widzą kandydaci i znowu przyjmuje aplikacje. Dotychczasowe aplikacje i statystyki zostają przy nim.

### Kryteria akceptacji

- `POST /employer/offers/{id}/renew` dla ogłoszenia w statusie „wygasłe” zmienia status na „opublikowane”.
- Nowa data wygaśnięcia to dotychczasowa data wygaśnięcia plus 30 dni.
- Wznowione ogłoszenie dostaje nową datę publikacji, równą dniu wznowienia, żeby kandydaci widzieli je jako świeże.
- Wznowić można tylko ogłoszenie, które wygasło najwyżej 30 dni temu. Dla starszych, archiwalnych, szkiców i opublikowanych: 409 z komunikatem.
- Wznawia tylko osoba z firmy, do której należy ogłoszenie, tak jak przy publikacji i archiwizacji.
- Zadanie w tle, które oznacza ogłoszenia jako wygasłe, obsługuje wznowione ogłoszenie jak każde inne.

### Uwagi techniczne

- Zmiana tylko w usłudze ogłoszeń. Przycisk w panelu pracodawcy to osobne zadanie.
- Kontrakt w `contracts/provided/` uzupełnić o nową akcję.
