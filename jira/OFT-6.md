---
key: OFT-6
typ: Zadanie
tytul: "Liczby kandydatów na kaflu ogłoszenia w panelu pracodawcy"
rodzic: OFT-1
---

### Kontekst

Część epiku OFT-1. Pracodawca ma widzieć na liście ogłoszeń, ile osób się zgłosiło i ile zgłoszeń czeka na przejrzenie. Liczby dostarczy usługa aplikacji (OFT-5). Kontrakt jest uzgodniony, a do czasu wdrożenia OFT-5 panel korzysta z atrapy.

### Czego potrzebujemy

W `apps/employer`: na kaflu ogłoszenia liczba osób („Kandydaci: N”) i odznaka „Do przejrzenia: M”, według reguł statusów z epiku.

### Kryteria akceptacji

- Kafel:
  - szkic: bez liczb;
  - opublikowane i wygasłe: liczba osób zawsze, odznaka tylko gdy do przejrzenia jest więcej niż 0;
  - archiwalne: tylko liczba osób.
- Ogłoszenie, którego nie ma w podsumowaniu z usługi aplikacji, pokazuje 0 osób i nie ma odznaki.
- Gdy podsumowanie się nie pobierze, lista działa, a kafle są bez liczb.
- Dane pobiera warstwa serwerowa Next.js, jak w innych widokach panelu. Przeglądarka nie woła usług bezpośrednio.
- Testy w Vitest z Testing Library i atrapami: reguły kafla dla czterech statusów, ogłoszenie bez wpisu w podsumowaniu, podsumowanie, które się nie pobrało.

### Uwagi techniczne

- Typy i atrapy: `packages/api-client` (kontrakt statystyk).
- Komponenty z `packages/ui`: kafel, licznik, odznaka.
- Zmiana tylko w `ofertownia-web`.

### Poza zakresem

- Panel statystyk po kliknięciu „Statystyki” (osobne zadanie).
- Wykres dzień po dniu i rozkład etapów.
- Odświeżanie na żywo.
- Zmiany w aplikacji kandydata.
