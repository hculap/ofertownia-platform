---
key: OFT-1
typ: Epik
tytul: "Statystyki ogłoszenia dla pracodawcy"
---

### Problem

Na liście ogłoszeń pracodawca widzi tytuły, statusy i daty, ale żadnych liczb. Żeby wiedzieć, ile osób się zgłosiło i czy ktoś czeka na odpowiedź, otwiera każde ogłoszenie po kolei i przegląda tabelę kandydatów. Nie wie też, czy ogłoszenie w ogóle ktoś ogląda i którędy ludzie trafiają do formularza, choć te dane zbieramy od dawna.

### Kto i kiedy z tego korzysta

- W poniedziałek po weekendzie osoba z firmy wraca do swoich ogłoszeń. Z listy chce wybrać to, od którego zacząć: gdzie przybyło zgłoszeń, których nikt jeszcze nie otworzył.
- Kilka dni po publikacji firma zastanawia się, czy poprawić treść ogłoszenia. Chce zobaczyć, czy ludzie je oglądają i czy przechodzą dalej, do formularza.
- Gdy ogłoszenie przestaje przyjmować zgłoszenia, firma podsumowuje nabór i sprawdza, która droga do ogłoszenia dała najwięcej zgłoszeń.

### Zakres

1. Na kaflu ogłoszenia dwie liczby: ile osób się zgłosiło i ile zgłoszeń czeka na przejrzenie.
2. Przycisk „Statystyki” na kaflu otwiera panel boczny, bez wychodzenia z listy. W panelu:
   - wyświetlenia ogłoszenia, wyświetlenia formularza, aplikacje i liczba osób, w tej kolejności, czyli droga od obejrzenia do zgłoszenia;
   - wyświetlenia formularza i aplikacje według źródła wejścia: lista ogłoszeń, wyszukiwarka, link bezpośredni.

### Zasady

- Aplikacja to jedno zgłoszenie, a osoba to jeden kandydat. Kandydat może zgłosić się na to samo ogłoszenie drugi raz, np. z nowym CV. Wtedy rosną aplikacje, a liczba osób zostaje ta sama.
- „Do przejrzenia” to zgłoszenie, którego nikt z firmy jeszcze nie otworzył. Zgłoszenie odrzucone nie czeka już na nikogo, więc się nie liczy, nawet nieotwarte.
- Kafel pokazuje to, co pomaga w danym statusie:
  - szkic nie ma jeszcze zgłoszeń, więc kafel jest bez liczb;
  - ogłoszenie opublikowane albo wygasłe można dalej prowadzić: liczba osób jest zawsze widoczna, także zero, a „do przejrzenia” pojawia się tylko wtedy, gdy jest co przejrzeć;
  - ogłoszenie archiwalne jest zamknięte i nikt już nie przegląda zgłoszeń, więc kafel pokazuje tylko liczbę osób.
- Liczby obejmują cały czas od publikacji. Firma podsumowuje nabór dopiero po jego końcu, dlatego panel działa dla każdego statusu poza szkicem.
- Wyświetlenie ogłoszenia to każde otwarcie jego strony w aplikacji kandydata. Kolejne wejścia tej samej osoby też się liczą.
- Link do formularza krąży też poza stroną ogłoszenia, np. przesłany znajomemu. W jednym źródle wyświetleń formularza może więc być więcej niż wyświetleń ogłoszenia. Pokazujemy liczby takie, jakie są, bez wyrównywania.

### Poza zakresem

- Zestawienia kilku ogłoszeń naraz.
- Eksport statystyk do pliku.
- Odświeżanie liczb na żywo, bez przeładowania listy.
- Wykres dzień po dniu i rozkład etapów rekrutacji (później).

### Podział na zadania

- OFT-5: endpointy statystyk w usłudze aplikacji.
- OFT-6: liczby na kaflu i panel statystyk w panelu pracodawcy.

Kontrakt statystyk zespoły uzgodniły z góry. Leży w repozytorium usługi aplikacji (`contracts/provided/`), a kopia w repozytorium web (`contracts/consumed/`). Panel nie czeka na usługę: do czasu wdrożenia OFT-5 korzysta z atrapy. Wyświetlenia ogłoszenia daje gotowy endpoint dziennych wyświetleń w usłudze ogłoszeń.
