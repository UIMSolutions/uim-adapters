# uim-adapter-connectivity

Adapter für den SAP BTP Destination Service (Cloud Foundry) auf Basis von vibe.d 0.10.7. Er übersetzt die API von SAP
in typisierte vibe.d-REST-Interfaces und übernimmt Anmeldung, Token-Cache, Mandanten und Fehlerbehandlung.

```
Projekt (D) ── IDestinationServiceApi ──┐
HTTP/JSON ──────> vibe.d REST ──────────┴─> DestinationService ──> HttpDestinationGateway ──HTTPS──> Destination Service
                                                                            └───────────────HTTPS──> XSUAA (Token)
```

Weitere Dokumente: [UML](uml.md), [NAF v4](naf.md)

## Nutzung in anderen Projekten

```sdl
dependency "uim-adapter-connectivity" path="../uim-adapters/connectivity"
subConfiguration "uim-adapter-connectivity" "library"
```

**Direkt im Prozess**, ohne eigenen Server dazwischen:

```d
import std.process : environment;
import uim.adapters.connectivity;
import vibe.http.client;

// Cloud Foundry; mit einem Service Key stattdessen parseBinding(text)
auto credentials = parseVcapServices(environment["VCAP_SERVICES"]);
IDestinationServiceApi api = connectDestinationService(credentials);

auto crm = api.find("crm");
requestHTTP(crm.destination.url ~ "/orders", (scope HTTPClientRequest req) {
  foreach (name, value; crm.headers) req.headers[name] = value; // Token und URL.headers.*
}, (scope HTTPClientResponse res) { /* ... */ });
```

Die Instanz aufheben, sie hält das Zugriffstoken. Sie gehört zu dem Thread, der sie erzeugt hat. Fehler kommen als
`DestinationException` mit `kind` und `upstreamStatus`.

**Über HTTP** mit demselben Interface, wenn der Adapter als eigener Dienst läuft:

```d
import vibe.web.rest : RestInterfaceClient;

auto api = new RestInterfaceClient!IDestinationServiceApi("http://127.0.0.1:8083/");
api.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
```

Fehler kommen hier als `RestException` mit `status`.

### Beispiele

```d
// Benutzer weiterreichen, Fragmente anwenden
LookupOptions options;
options.userToken = jwt;
options.fragments = ["test-system"];
auto crm = api.findWith("crm", options);

// verwalten
auto destinations = api.subaccount.destinations; // oder api.instance
auto d = Destination("shop", "HTTP", "https://shop.example.com");
d["Authentication"] = "NoAuthentication";
d["ProxyType"] = "Internet";
destinations.create(d);
destinations.addLabels("shop", [Label("env", ["test"])]);
auto test = destinations.list(hasLabel("env", "test")).items;

// Zertifikat von SAP erzeugen lassen
CertificateRequest request = {name: "client.pem", commonName: "shop", automaticRenew: true};
api.instance.certificates.generate(request);

// im Namen eines Subscribers (Subdomain seines Subaccounts)
auto tenant = connectDestinationService(credentials.forTenant("kunde-1"));
```

`Destination`, `Certificate` und `Fragment` behalten alle Eigenschaften von SAP, auch unbekannte: `d["Name"]`.
Filter bauen `nameIn`, `nameStartsWith`, `nameEndsWith`, `modifiedWithin` und `hasLabel`.

## Start als Dienst

Voraussetzungen: D-Compiler (getestet mit DMD 2.114) und dub, Linux, ein Service Key des Destination Service.

```sh
export DESTINATION_KEY_FILE=config/service-key.json
export DESTINATION_API_KEY=$(openssl rand -hex 32)
dub run

curl -H "Authorization: Bearer $DESTINATION_API_KEY" http://127.0.0.1:8083/api/v1/destinations/crm
```

## Endpunkte

Alle Pfade beginnen mit `/api/v1`. Außer `/health` verlangen alle den Header `Authorization: Bearer <Schlüssel>`.
Mit `X-Subscriber: <Subdomain>` gilt eine Anfrage für einen Subscriber.

### Destinations nutzen

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| GET | `/health` | keiner, Lebenszeichen des Adapters |
| GET | `/destinations/:name` | `/v1/destinations/{name}` |
| POST | `/destinations/:name/find` | `/v1/destinations/{name}` mit Optionen |
| POST | `/destinations/:name/consume?level=` | `/v2/destinations/{name}@{level}` |

- `find` sucht erst in der Service-Instanz, dann im Subaccount. `consume` liest genau eine Ebene: `instance` (Vorgabe),
  `subaccount`, `provider_instance` oder `provider_subaccount`.
- Die Optionen stehen als JSON im Body (`{}` ohne Optionen), siehe
  [LookupOptions](source/uim/adapters/connectivity/domain/types/options.d). So landen Tokens nicht in URLs und Logs.
- **Kann SAP ein Token nicht holen, ist die Antwort trotzdem 200.** Der Grund steht in `tokens[].error`. In D wirft
  `headers()` dann eine Ausnahme.

### Konfigurationen verwalten

Vor jedem Pfad steht die Ebene: `/subaccount` oder `/instance`.

| Methode | Pfad | destinations | certificates | fragments |
|---|---|:-:|:-:|:-:|
| GET | `/<art>` | x | x | x |
| POST, PUT | `/<art>` | x | x | x |
| PATCH | `/<art>` | x | | x |
| POST, PUT | `/<art>/bulk` | x | x | |
| POST | `/<art>/delete` (Liste von Namen) | x | x | |
| GET, DELETE | `/<art>/:name` | x | x | x |
| GET, PUT, POST | `/<art>/:name/labels` (lesen, ersetzen, ergänzen) | x | x | x |
| POST | `/<art>/:name/labels/delete` | x | x | x |
| POST, PUT | `/certificates/generate` (neu, ersetzen) | | x | |
| GET | `/certificates/:name/public-keys` | | x | |

- Listen nehmen `filter`, `includeMetadata`, `namesOnly`, `page`, `pageSize` und `count`, bei Fragmenten nur die ersten
  beiden. `filter`, `namesOnly` und `page` schließen sich bei SAP gegenseitig aus.
- `PUT` ersetzt alle Eigenschaften, `PATCH` nur die genannten; `null` löscht eine.
- **Bei `bulk` können einzelne Einträge scheitern, die Antwort ist trotzdem 200.** Jeder Eintrag hat `status` und `cause`.
- `GET /<art>/:name` nimmt bei Destinations und Zertifikaten `ifNoneMatch` und `ifMatch` mit dem `etag` einer
  früheren Antwort.

### Vertrauensstellung des Subaccounts

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| GET | `/trust/metadata` | `/v1/saml2Metadata` |
| GET, POST | `/trust/certificate` | `/v1/saml2Metadata/certificate` |
| GET, POST, DELETE | `/trust/certificate/passive` | `/v1/saml2Metadata/certificate/passive` |
| POST | `/trust/rotate` | `/v1/saml2Metadata/rotateCertificate` |
| DELETE | `/caches/identity` | `/maintenance/v1/caches/ias` |

`POST` erzeugt oder erneuert das Zertifikat. Zielsysteme, die dem alten vertrauen, lehnen danach Anmeldungen ab.

### Fehler

```json
{"error": {"status": 409, "message": "Conflict at SAP: Duplicate key", "upstreamStatus": 409}}
```

| Status | Ursache |
|---|---|
| 400 | ungültige Anfrage, vom Adapter oder von SAP abgelehnt |
| 401 | API-Schlüssel des Adapters fehlt oder ist falsch |
| 403 | Adapter läuft im Nur-Lese-Modus |
| 404 / 409 | bei SAP nicht gefunden / Name schon vergeben |
| 412 | seit `ifMatch` geändert |
| 429 | SAP begrenzt die Anfragen, `Retry-After` wird weitergegeben |
| 502 | SAP meldet einen Fehler oder lehnt die Zugangsdaten ab |
| 503 / 504 | SAP nicht erreichbar / Zeitlimit überschritten |

## Konfiguration

Reihenfolge: Vorgaben, dann `config/default.json` (oder die Datei in `DESTINATION_CONFIG`), dann Umgebungsvariablen.

| Variable | Vorgabe | Bedeutung |
|---|---|---|
| `DESTINATION_KEY_FILE` | | Datei mit dem Service Key |
| `DESTINATION_KEY` | | Service Key direkt als JSON, hat Vorrang vor der Datei |
| `VCAP_SERVICES` | | wird ohne Service Key verwendet (Cloud Foundry) |
| `DESTINATION_INSTANCE` | | Name der Service-Instanz, falls mehrere gebunden sind |
| `DESTINATION_API_KEY` | | Pflicht, außer bei `DESTINATION_ALLOW_ANONYMOUS=true` |
| `DESTINATION_READ_ONLY` | `false` | sperrt alle Änderungen |
| `DESTINATION_CA_FILE` | die des Systems | vertrauenswürdige Zertifizierungsstellen (PEM) |
| `DESTINATION_CONNECT_TIMEOUT`, `DESTINATION_READ_TIMEOUT` | `10`, `60` | Sekunden |
| `DESTINATION_HTTP_BIND` | `127.0.0.1,::1` | Adressen des Servers, in Containern `0.0.0.0` |
| `DESTINATION_HTTP_PORT`, `PORT` | `8083` | Port, `PORT` setzt Cloud Foundry |
| `DESTINATION_TLS_CERTIFICATE`, `DESTINATION_TLS_KEY` | | PEM-Dateien für HTTPS |

Service Keys mit `clientsecret` und mit X.509-Zertifikat (mTLS) werden unterstützt. Tokens des Identity Authentication
Service (IAS) für die Anmeldung am Destination Service werden nicht unterstützt.

## Sicherheit

- **Der Adapter liefert Passwörter, Tokens und private Schlüssel aus.** Wer seinen API-Schlüssel hat, kann alle
  Destinations lesen, auch die der Subscriber. Außerhalb von localhost HTTPS einschalten. Wo es geht, den Adapter
  direkt im Prozess nutzen.
- `DESTINATION_READ_ONLY=true` sperrt Änderungen, nicht das Lesen von Zugangsdaten.
- Zu SAP geht es nur über HTTPS mit geprüftem Zertifikat. Tokens bleiben im Speicher.
- Bei X.509 schreibt der Adapter den privaten Schlüssel für jeden Verbindungsaufbau zum Token-Dienst kurz in eine
  nur für den eigenen Benutzer lesbare Datei im Temp-Verzeichnis, weil vibe.d ihn nur aus Dateien liest.
- `config/*key*.json` ist in `.gitignore` eingetragen.

## Tests

```sh
dub test   # braucht das Programm openssl
```

Der End-to-End-Test läuft gegen eine Nachbildung von SAP, einschließlich mTLS. **Gegen einen echten Destination Service
wurde der Adapter noch nicht getestet.** Beim ersten Einsatz besonders prüfen: das Entfernen von Labels. Die
API-Beschreibung nennt die Aktion im Schema `REMOVE`, in Text und Beispielen `DELETE`; der Adapter sendet `DELETE`.

## Quellen

- [Consuming the Destination Service](https://help.sap.com/docs/connectivity/sap-btp-connectivity-cf/consuming-destination-service?locale=en-US)
- [API-Beschreibung (OpenAPI)](https://api.sap.com/api/SAP_CP_CF_Connectivity_Destination)
- ["Find a Destination" Response Structure, Consume API, Multitenancy](https://github.com/SAP-docs/btp-connectivity)
