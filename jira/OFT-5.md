---
key: OFT-5
typ: Zadanie
tytul: "Endpointy statystyk ogłoszenia w usłudze aplikacji"
rodzic: OFT-1
---

### Kontekst

Część epiku OFT-1. Panel pracodawcy (OFT-6) pokaże przy ogłoszeniu liczbę osób i zgłoszeń do przejrzenia, a po kliknięciu panel statystyk. Dane o aplikacjach i wyświetleniach formularza są w usłudze aplikacji. Zapisujemy je od początku, ale nikt ich nie zlicza. Kontrakt jest uzgodniony z zespołem panelu.

### Czego potrzebujemy

Dwa endpointy tylko do odczytu, zgodne z kontraktem statystyk w `contracts/provided/`:
1. Podsumowanie dla kafli: dla każdego ogłoszenia firmy zalogowanej osoby liczba osób i liczba aplikacji do przejrzenia.
2. Statystyki jednego ogłoszenia dla panelu: aplikacje, osoby, do przejrzenia, wyświetlenia formularza łącznie i według źródła, aplikacje według źródła.

### Zasady liczenia (z epiku OFT-1)

- Aplikacje to zgłoszenia, osoby to unikalni kandydaci. Druga aplikacja tej samej osoby zwiększa liczbę aplikacji, a liczba osób zostaje.
- Do przejrzenia: aplikacja, której nikt z firmy nie otworzył i która nie jest odrzucona.
- Liczymy za cały czas od publikacji, bez względu na status ogłoszenia.
- Źródła: lista ogłoszeń, wyszukiwarka, link bezpośredni. Źródło bez wpisów zwraca 0 i nie znika z odpowiedzi.

### Kryteria akceptacji

- Odpowiedzi mają dokładnie kształt z kontraktu: nazwy pól, typy, kody błędów.
- Statystyki ogłoszenia innej firmy albo nieistniejącego: 404, tak samo jak lista aplikacji.
- Ogłoszenie firmy bez aplikacji: 200 i zera, nie 404.
- Podsumowanie nie zawiera ogłoszeń innych firm. Ogłoszenie bez aplikacji może w nim nie występować (panel traktuje brak jako zero).
- Testy API obejmują: dwie aplikacje tej samej osoby, aplikację odrzuconą bez otwarcia, źródło bez wpisów, ogłoszenie innej firmy, ogłoszenie bez aplikacji.

### Uwagi techniczne

- Nowe tabele nie są potrzebne. Indeks tylko wtedy, gdy plan pokaże, że jest potrzebny.
- Wyświetlenia samego ogłoszenia są w usłudze ogłoszeń. Panel pobiera je sam (OFT-6), ta usługa ich nie dotyka.
- Właściciela ogłoszenia sprawdzamy tak samo jak w liście aplikacji.

### Poza zakresem

- Statystyki dzień po dniu i rozkład etapów.
- Pamięć podręczna.
