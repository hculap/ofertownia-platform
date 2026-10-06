---
key: OFT-9
typ: Błąd
tytul: "Zapis profilu odrzuca numer telefonu ze spacjami"
---

### Zgłoszenie

Wsparcie dostało od kandydatów kilka zgłoszeń: po edycji profilu „Zapisz” kończy się błędem, jeśli numer telefonu ma spacje, np. „+48 600 100 200”. Bez spacji zapis działa. Numery ze spacjami są w bazie od dawna, więc część osób nie zapisze profilu nawet wtedy, gdy telefonu nie zmienia.

### Jak odtworzyć

1. W aplikacji kandydata przełącz użytkownika demo na kandydata z numerem telefonu ze spacjami.
2. Profil → zmień dowolne pole → Zapisz.
3. Komunikat „Nieprawidłowy numer telefonu”.

### Oczekiwane

Numer ze spacjami, myślnikami albo bez nich zapisuje się poprawnie. Postać zapisu w bazie do ustalenia.

### Fragment logu od wsparcia

```
2026-12-04T09:12:41.118Z INFO  ProfileEndpoints  PUT /candidate/profile started
2026-12-04T09:12:41.164Z WARN  ProfileValidator  Validation failed: field=phone rule=PhoneFormat
2026-12-04T09:12:41.165Z INFO  ProfileEndpoints  PUT /candidate/profile finished status=400 elapsed=47ms
```
