# UML

## Klassen

```mermaid
classDiagram
  class IHanaCloudApi { <<interface>> REST-Schnittstelle }
  class IHanaCloudService { <<interface>> Driving Port }
  class ICloudApi { <<interface>> Driven Port
    send(request) CloudReply }
  IHanaCloudApi <|.. HanaCloudController
  HanaCloudController --> IHanaCloudService
  IHanaCloudService <|.. HanaCloudService
  HanaCloudService --> "0..1" ICloudApi : admin
  HanaCloudService --> "0..1" ICloudApi : serviceManager
  ICloudApi <|.. HttpCloudApi
  HttpCloudApi --> CloudCredentials
  ICloudApi ..> CloudRequest
  ICloudApi ..> CloudReply
```

## Ablauf einer Anfrage

```mermaid
sequenceDiagram
  participant C as Client
  participant H as vibe.d
  participant S as HanaCloudService
  participant A as HttpCloudApi
  participant U as XSUAA
  participant P as SAP-API
  C->>H: POST /api/v1/service-instances/:id/stop
  H->>H: API-Schlüssel prüfen
  H->>S: setStopped(id, true)
  S->>S: ID und Nur-Lese-Modus prüfen
  S->>A: send(PATCH)
  opt kein gültiges Token
    A->>U: POST /oauth/token
    U-->>A: Token
  end
  A->>P: PATCH /v1/service_instances/{id}
  opt 401
    A->>U: neues Token
    A->>P: einmal wiederholen
  end
  P-->>A: 202, Location der Operation
  A-->>S: CloudReply
  S-->>H: ChangeResult
  H-->>C: completed=false, operationId
```
