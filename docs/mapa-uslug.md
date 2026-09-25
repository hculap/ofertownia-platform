# Mapa usług

Ofertownia składa się z czterech usług .NET, dwóch aplikacji Next.js i trzech kontenerów
infrastruktury. Całość uruchamia `compose.yaml` z tego repozytorium.

## Usługi i porty

| Usługa | Skąd | Za co odpowiada | Port na komputerze | Port w kontenerze |
|---|---|---|---|---|
| `offers` | `ofertownia-offers` | ogłoszenia, pracodawcy i osoby z firm, wyświetlenia ogłoszeń, wygasanie ogłoszeń | 5101 | 8080 |
| `applications` | `ofertownia-applications` | aplikacje kandydatów, etapy rekrutacji, oceny, wyświetlenia formularza | 5102 | 8080 |
| `candidates` | `ofertownia-candidates` | profile kandydatów, zgody, anonimizacja nieaktywnych profili | 5103 | 8080 |
| `notifications` | `ofertownia-notifications` | e-maile do kandydatów i pracodawców, dziennik wysyłek | 5104 | 8080 |
| `candidate-web` | `ofertownia-web`, `apps/candidate` | aplikacja kandydata | 3000 | 3000 |
| `employer-web` | `ofertownia-web`, `apps/employer` | panel pracodawcy | 3001 | 3001 |
| `postgres` | obraz `postgres:17-alpine` | jedna instancja, osobna baza dla każdej usługi | 5432 | 5432 |
| `rabbitmq` | obraz `rabbitmq:4-management-alpine` | zdarzenia między usługami | 15672 (konsola) | 5672, 15672 |
| `mailpit` | obraz `axllent/mailpit` | przechwytuje wszystkie wysłane e-maile | 8025 (podgląd poczty) | 1025 (SMTP), 8025 |

Porty na komputerze ustawia się w `.env` (zmienne `*_HOST_PORT`). Są dostępne tylko pod `127.0.0.1`.
Porty, których nie ma w kolumnie „na komputerze” (AMQP 5672, SMTP 1025), działają tylko w sieci
kontenerów.

## Diagram

```mermaid
flowchart LR
  K([Kandydat]) -->|":3000"| CW[candidate-web]
  P([Pracodawca]) -->|":3001"| EW[employer-web]

  CW --> O[offers]
  CW --> A[applications]
  CW --> C[candidates]
  EW --> O
  EW --> A

  A -->|"/internal"| O
  A -->|"/internal"| C
  N[notifications] -->|"/internal"| O
  N -->|"/internal"| C

  O -.->|"OfferPublished, OfferExpired"| MQ[(RabbitMQ)]
  A -.->|"ApplicationSubmitted, ApplicationStageChanged"| MQ
  MQ -.->|"ApplicationSubmitted, OfferExpired"| N
  N -->|"SMTP :1025"| M[Mailpit]

  O --> PG[(Postgres)]
  A --> PG
  C --> PG
  N --> PG
```

Linie ciągłe to wywołania HTTP, przerywane to zdarzenia.

## Jak usługi się znajdują

- W compose nazwa usługi jest nazwą hosta w sieci kontenerów: `http://offers:8080`, `postgres:5432`,
  `rabbitmq:5672`, `mailpit:1025`.
- Usługi .NET czytają adresy z ustawień (zmienne środowiska w `compose.yaml`):
  - `ConnectionStrings__Database`: własna baza,
  - `RabbitMq__Host`, `RabbitMq__Username`, `RabbitMq__Password`: broker zdarzeń,
  - `Services__Offers`, `Services__Candidates`: adresy innych usług (applications, notifications),
  - `Smtp__Host`, `Smtp__Port`: serwer poczty (notifications).
- Aplikacje web czytają `OFFERS_API_URL`, `APPLICATIONS_API_URL`, `CANDIDATES_API_URL`. Poza Dockerem
  domyślnie `http://localhost:5101`, `5102`, `5103`.
- Przeglądarka nie woła usług bezpośrednio. Robi to warstwa serwerowa Next.js, która dodaje nagłówki
  użytkownika demo na podstawie ciasteczka `ofertownia-demo-user`.
- Usługa .NET uruchomiona poza Dockerem (`dotnet run`) łączy się z Postgresem z compose przez port
  `POSTGRES_HOST_PORT`. Adres bazy jest w pliku `.env` w repozytorium usługi (tworzy go `./ofertownia.sh setup`).

## Wywołania HTTP między usługami

| Kto | Do kogo | Endpoint | Po co |
|---|---|---|---|
| applications | offers | `GET /internal/offers/{id}` | czy ogłoszenie przyjmuje aplikacje, do kogo należy |
| applications | candidates | `POST /internal/candidates/summaries` | podsumowania kandydatów do listy aplikacji, jedno wywołanie na całą listę |
| notifications | candidates | `GET /internal/candidates/{id}/contact` | adres e-mail kandydata w chwili wysyłki, tylko przy aktywnej zgodzie |
| notifications | offers | `GET /internal/offers/{id}` | tytuł ogłoszenia, nazwa i adres e-mail pracodawcy |
| employer-web | offers | `GET /internal/employers` | firmy i osoby w przełączniku użytkownika demo |

Endpointy `/internal/...` i `/admin/...` nie wymagają nagłówków użytkownika demo. Są przeznaczone dla
innych usług i obsługi, nie dla przeglądarki.

## Zdarzenia

| Zdarzenie | Publikuje | Kiedy | Odbiera |
|---|---|---|---|
| `OfferPublished` | offers | po publikacji ogłoszenia | — |
| `OfferExpired` | offers | gdy zadanie w tle oznaczy ogłoszenie jako wygasłe | notifications: e-mail do pracodawcy |
| `ApplicationSubmitted` | applications | po złożeniu aplikacji | notifications: potwierdzenie dla kandydata |
| `ApplicationStageChanged` | applications | gdy etap aplikacji się zmienił (ten sam etap nie wysyła zdarzenia) | — |

Zdarzenia przechodzą przez RabbitMQ z użyciem MassTransit 8:

- Klasy zdarzeń są w przestrzeni nazw `Ofertownia.Events`. Typ wiadomości to
  `urn:message:Ofertownia.Events:<Nazwa>`, a exchange w RabbitMQ nazywa się `Ofertownia.Events:<Nazwa>`.
  Dlatego nadawca i odbiorca muszą mieć klasę o tej samej nazwie i w tej samej przestrzeni nazw.
- Odbiorca ma własną kolejkę, której nazwa zaczyna się od nazwy usługi (`notifications-…`).
- Pola zdarzeń opisuje `contracts/provided/events.yaml` w repozytorium usługi, która je publikuje.
- Konsola RabbitMQ: http://localhost:15672.

## Kontrakty

- Każda usługa trzyma swoje kontrakty w `contracts/provided/` (OpenAPI i zdarzenia).
- Usługa, która korzysta z cudzego kontraktu, trzyma jego kopię w `contracts/consumed/<usługa>/`.
- `scripts/check-contracts.sh` porównuje kopie z oryginałami we wszystkich repozytoriach leżących obok
  tego repozytorium.

## Bazy danych

- Jeden Postgres, a w nim baza i użytkownik o tej samej nazwie dla każdej usługi: `offers`,
  `applications`, `candidates`, `notifications`. Każdy użytkownik jest właścicielem tylko swojej bazy
  i nie może łączyć się z pozostałymi.
- Bazy i użytkowników zakłada `postgres/init/01-databases.sh` przy pierwszym starcie, gdy wolumen
  `postgres-data` jest pusty.
- Tabele tworzy każda usługa przy starcie (migracje), a potem ładuje dane startowe do pustej bazy
  (szczegóły w `seed/README.md`).

## Stan usług

- Usługi .NET: `GET /health` zwraca 200 `{ "status": "ok" }`, gdy baza odpowiada, w przeciwnym razie 503.
- Aplikacje web: `GET /api/health`.
- Compose uruchamia usługę dopiero wtedy, gdy usługi, od których zależy, są zdrowe.
  `./ofertownia.sh check` sprawdza wszystkie adresy z komputera.
