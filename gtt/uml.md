# UML

## Klassen

```mermaid
classDiagram
  class IGttApi { <<interface>> REST-Schnittstelle }
  class IOrderForTrackingApi { <<interface>> implementiert das Projekt }
  class IGttService { <<interface>> Driving Port }
  class IGttGateway { <<interface>> Driven Port
    send(request) GttReply }
  IGttApi <|.. GttController
  GttController --> IGttService
  IGttService <|.. GttService
  GttService --> "0..1" IGttGateway : tenant
  GttService --> "0..1" IGttGateway : orderEvents
  IGttGateway <|.. HttpGttGateway
  HttpGttGateway --> GttCredentials
  IGttGateway ..> GttRequest
  IGttGateway ..> GttReply
```

## Ablauf eines Ereignisses

```mermaid
sequenceDiagram
  participant C as Client
  participant H as vibe.d
  participant S as GttService
  participant G as HttpGttGateway
  participant P as GTT-Tenant
  C->>H: POST /api/v1/models/sof/events/Picking
  H->>H: API-Schlüssel prüfen
  H->>S: postEvent
  S->>S: altKey, Namen und Nur-Lese-Modus prüfen
  S->>G: send(POST)
  G->>P: POST /api/inbound/rest/v1/...sofWriteService/Picking
  P-->>G: 202 ohne Inhalt
  G-->>S: GttReply
  H-->>C: accepted=true
  Note over P: Verarbeitung folgt später
```

Mit Token-Adresse holt `HttpGttGateway` vorher ein OAuth-Token und erneuert es bei 401 einmal.

## Ablauf einer Tracking-Anfrage

```mermaid
sequenceDiagram
  participant P as SAP
  participant R as Projekt (IOrderForTrackingApi)
  participant A as Adapter
  P->>R: PUT /OrderForTracking
  R-->>P: trackId
  R->>A: POST /api/v1/order-events
  A->>P: Order Events
```
