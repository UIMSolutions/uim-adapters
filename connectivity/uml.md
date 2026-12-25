# UML

## Klassen

```mermaid
classDiagram
  class IDestinationServiceApi { <<interface>> REST-Schnittstelle
    find(name) Lookup
    consume(name, options, level) Lookup }
  class ILevelApi { <<interface>> subaccount, instance }
  class IDestinationCollection { <<interface>> }
  class ICertificateCollection { <<interface>> }
  class IFragmentCollection { <<interface>> }
  class ITrustApi { <<interface>> }
  class IDestinationService { <<interface>> Driving Port }
  class IDestinationGateway { <<interface>> Driven Port
    send(request) SapReply }
  IDestinationServiceApi --> "2" ILevelApi
  IDestinationServiceApi --> ITrustApi
  ILevelApi --> IDestinationCollection
  ILevelApi --> ICertificateCollection
  ILevelApi --> IFragmentCollection
  IDestinationServiceApi <|.. DestinationServiceController
  IDestinationServiceApi <|.. RestInterfaceClient
  DestinationServiceController --> IDestinationService
  IDestinationService <|.. DestinationService
  DestinationService --> IDestinationGateway
  IDestinationGateway <|.. HttpDestinationGateway
  HttpDestinationGateway --> Credentials
```

## Ablauf einer Suche

```mermaid
sequenceDiagram
  participant C as Client
  participant H as vibe.d
  participant S as DestinationService
  participant G as HttpDestinationGateway
  participant U as XSUAA
  participant P as Destination Service
  C->>H: POST /api/v1/destinations/crm/find
  H->>H: API-Schlüssel prüfen, Subscriber zuordnen
  H->>S: find("crm", options)
  S->>S: Name und Optionen prüfen
  S->>G: send(GET, Header)
  opt kein gültiges Token
    G->>U: POST /oauth/token (Secret oder mTLS)
    U-->>G: Token
  end
  G->>P: GET /v1/destinations/crm
  opt 401
    G->>U: neues Token
    G->>P: einmal wiederholen
  end
  P-->>G: Destination, Zertifikate, Tokens
  G-->>S: SapReply
  S-->>H: Lookup
  H-->>C: JSON
```
