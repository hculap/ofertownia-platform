---
key: OFT-6
typ: Zadanie
tytul: "Liczby na kaflu i panel statystyk ogłoszenia w panelu pracodawcy"
rodzic: OFT-1
---

### Kontekst

Część epiku OFT-1. Pracodawca ma widzieć na liście ogłoszeń, ile osób się zgłosiło i ile zgłoszeń czeka na przejrzenie, a szczegóły po kliknięciu „Statystyki”. Liczby dostarczy usługa aplikacji (OFT-5). Kontrakt jest uzgodniony, a do czasu wdrożenia OFT-5 panel korzysta z atrapy.

### Czego potrzebujemy

W `apps/employer`:
1. Na kaflu ogłoszenia liczba osób („Kandydaci: N”) i odznaka „Do przejrzenia: M”, według reguł statusów z epiku.
2. Przycisk „Statystyki” na kaflu otwiera panel boczny bez wychodzenia z listy. W panelu jedna pod drugą: wyświetlenia ogłoszenia, wyświetlenia formularza, aplikacje, osoby. Pod spodem tabela źródeł: wyświetlenia formularza i aplikacje według źródła.

### Kryteria akceptacji

- Kafel:
  - szkic: bez liczb;
  - opublikowane i wygasłe: liczba osób zawsze, odznaka tylko gdy do przejrzenia jest więcej niż 0;
  - archiwalne: tylko liczba osób.
- Ogłoszenie, którego nie ma w podsumowaniu z usługi aplikacji, pokazuje 0 osób i nie ma odznaki.
- Wyświetlenia ogłoszenia w panelu to suma dziennych wyświetleń z usługi ogłoszeń od dnia publikacji do dziś. Dla ogłoszenia wygasłego i archiwalnego suma kończy się na dacie wygaśnięcia.
- Gdy podsumowanie się nie pobierze, lista działa, a kafle są bez liczb. Gdy nie pobiorą się statystyki w panelu: komunikat „Nie udało się pobrać statystyk” i przycisk „Spróbuj ponownie”.
- Dane pobiera warstwa serwerowa Next.js, jak w innych widokach panelu. Przeglądarka nie woła usług bezpośrednio.
- Testy w Vitest z Testing Library i atrapami: reguły kafla dla czterech statusów, ogłoszenie bez wpisu w podsumowaniu, panel z danymi, stan błędu.

### Uwagi techniczne

- Typy i atrapy: `packages/api-client` (kontrakt statystyk i dziennych wyświetleń).
- Komponenty z `packages/ui`: kafel, licznik, odznaka, panel boczny, tabela. Wykresu nie robimy.
- Zmiana tylko w `ofertownia-web`.

### Poza zakresem

- Wykres dzień po dniu i rozkład etapów.
- Odświeżanie na żywo.
- Zmiany w aplikacji kandydata.
