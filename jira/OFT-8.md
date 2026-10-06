---
key: OFT-8
typ: Zadanie
tytul: "Masowa zmiana etapu aplikacji w ogłoszeniu"
---

### Kontekst

Przy popularnych ogłoszeniach pracodawca dostaje dziesiątki zgłoszeń i wiele z nich od razu odrzuca albo przenosi do oceny. Dziś robi to pojedynczo, w widoku każdej aplikacji.

### Czego potrzebujemy

Endpoint w API pracodawcy, który zmienia etap wielu aplikacji jednego ogłoszenia naraz.

### Kryteria akceptacji

- `POST /employer/offers/{offerId}/applications/stage` przyjmuje listę identyfikatorów aplikacji i etap docelowy.
- Masowo można przenieść tylko do etapów: w ocenie, rozmowa, odrzucona. Inny etap: 400.
- Najwyżej 100 aplikacji w jednym żądaniu. Więcej: 400.
- Ogłoszenie musi należeć do firmy zalogowanej osoby (inaczej 404, jak w liście aplikacji). Każda aplikacja z listy musi należeć do tego ogłoszenia. Jeśli którakolwiek nie należy albo nie istnieje: 400 i nic się nie zmienia.
- Zmiana jest atomowa: zmieniają się wszystkie wskazane aplikacje albo żadna.
- Aplikacje, które już są w etapie docelowym, pomijamy: bez wpisu w historii i bez zdarzenia.
- Dla każdej faktycznie zmienionej aplikacji: wpis w historii etapów i zdarzenie `ApplicationStageChanged`, tak jak przy zmianie pojedynczej.
- Aplikacja, której nikt z firmy dotąd nie otworzył, zostaje oznaczona jako obejrzana, bo ktoś się nią zajął.
- Odpowiedź podaje liczbę zmienionych i pominiętych aplikacji.
- Kontrakt w `contracts/provided/` uzupełniony o nowy endpoint.

### Uwagi techniczne

- Zmiana tylko w usłudze aplikacji.
- Właściciela ogłoszenia sprawdzamy tak samo jak w liście aplikacji.
- Logi zgodnie z zasadami repozytorium.
