# UML

## Klassen

```mermaid
classDiagram
  class IHana2Api { <<interface>> REST-Schnittstelle }
  class IHana2Service { <<interface>> Driving Port }
  class IDatabaseGateway { <<interface>> Driven Port
    run(statements, mode) StatementResult[] }
  IHana2Api <|.. Hana2Controller
  Hana2Controller --> IHana2Service
  IHana2Service <|.. Hana2Service
  Hana2Service --> IDatabaseGateway
  IDatabaseGateway <|.. OdbcGateway
  OdbcGateway o-- "1..n" OdbcConnection
  OdbcConnection --> OdbcApi
  IDatabaseGateway ..> Statement
  IDatabaseGateway ..> StatementResult
  Statement o-- SqlParam
  StatementResult o-- ResultSet
  SqlParam o-- SqlValue
  ResultSet o-- SqlValue
```

## Ablauf einer Anfrage

```mermaid
sequenceDiagram
  participant C as Client
  participant H as vibe.d (Event-Loop)
  participant S as Hana2Service
  participant G as OdbcGateway
  participant W as Worker-Thread
  participant D as HANA 2
  C->>H: POST /api/v1/query
  H->>H: API-Schlüssel prüfen
  H->>S: query(sql, params, limit)
  S->>G: run(statements, rollback)
  G->>G: Verbindung aus dem Pool holen
  G->>W: performInWorker
  Note over H,G: Fiber wartet, andere Anfragen laufen weiter
  W->>D: Prepare, Bind, Execute, Fetch
  D-->>W: Zeilen
  W->>D: Rollback
  W-->>G: Ergebnis oder Fehler
  G-->>H: ResultSet
  H-->>C: JSON
```
