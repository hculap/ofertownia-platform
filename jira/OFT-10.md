---
key: OFT-10
typ: Zadanie
tytul: "Wewnętrzne notatki pracodawcy przy aplikacji"
---

### Kontekst

Osoby z firmy ustalają między sobą rzeczy o kandydacie w mailach i na czacie, np. „dzwoniłam, oddzwoni w piątek”. Druga osoba prowadząca to samo ogłoszenie nie wie, co już ustalono. Chcą krótkich notatek przy aplikacji, widocznych tylko dla firmy.

### Czego potrzebujemy

Dwa endpointy w API pracodawcy: dodanie notatki do aplikacji i lista notatek aplikacji.

### Kryteria akceptacji

- `POST /employer/applications/{id}/notes` przyjmuje treść notatki i zwraca 201 z zapisaną notatką.
- Treść po obcięciu spacji z obu końców ma od 1 do 1000 znaków. Inaczej: 400 w formacie błędów z kontraktu.
- `GET /employer/applications/{id}/notes` zwraca notatki od najnowszej: identyfikator, treść, autor (identyfikator osoby z firmy), czas dodania. Notatek przy jednej aplikacji jest zwykle kilka, więc lista jest bez stronicowania.
- Notatki dodaje i czyta tylko osoba z firmy, do której należy ogłoszenie tej aplikacji. Inaczej 404, tak jak `GET /employer/applications/{id}`. Nieistniejąca aplikacja: 404.
- Kandydat notatek nie widzi: endpointy kandydata bez zmian.
- Dodanie notatki nie zmienia etapu ani oznaczenia „obejrzana” i nie publikuje zdarzenia.
- Notatek nie edytujemy i nie usuwamy.
- Kontrakt w `contracts/provided/` uzupełniony o oba endpointy.

### Uwagi techniczne

- Zmiana tylko w usłudze aplikacji. Notatki w nowej tabeli, migracja tylko dodająca.
- Właściciela sprawdzamy tak samo jak w widoku aplikacji.
- Logi zgodnie z zasadami repozytorium.

### Poza zakresem

- Notatki w panelu pracodawcy (osobne zadanie).
- Edycja, usuwanie i powiadomienia o notatkach.
