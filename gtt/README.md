# uim-adapter-gtt

Adapter für SAP Business Network Global Track and Trace (GTT) auf Basis von vibe.d 0.10.7. Er übersetzt die APIs von
SAP in typisierte vibe.d-REST-Interfaces und übernimmt Anmeldung, OData-Format und Fehlerbehandlung.

```
Projekt (D) ── IGttApi ──┐
HTTP/JSON ──> vibe.d REST ┴─> GttService ──> HttpGttGateway ──HTTPS──> GTT-Tenant (Kern-Engine)
                                                  └───────────HTTPS──> Provider API for Order Events
SAP ──HTTPS──> IOrderForTrackingApi (implementiert das Projekt)
```

Weitere Dokumente: [UML](uml.md), [NAF v4](naf.md)

## Nutzung in anderen Projekten

```sdl
dependency "uim-adapter-gtt" path="../uim-adapters/gtt"
subConfiguration "uim-adapter-gtt" "library"
```

**Direkt im Prozess**, ohne eigenen Server dazwischen:

```d
import uim.adapters.gtt;
import vibe.data.json;

Settings settings;
settings.tenant.url = "https://<subdomain>.gtt-flp-lbnplatform.cfapps.eu10.hana.ondemand.com";
settings.tenant.name = "gttsampleso01";
settings.tenant.user = user;
settings.tenant.password = password;
IGttApi gtt = new GttController(createService(settings));

auto list = gtt.entities("sof", "TrackedProcess", "trackingId eq '9900031705'");
gtt.postEvent("sof", "Picking", Json([
  "altKey": Json("xri://sap.com/id:LBN#10010001016:QM7CLNT910:OUTBOUND_DELIVERY_IT:0080045552000040"),
  "actualBusinessTimestamp": Json("2026-01-15T05:50:11Z"),
  "actualBusinessTimeZone": Json("CET")
]));
```

Fehler kommen hier als `GttException` mit `kind` und `upstreamStatus`.

**Über HTTP** mit demselben Interface, wenn der Adapter als eigener Dienst läuft:

```d
import vibe.http.client : HTTPClientRequest;
import vibe.web.rest : RestInterfaceClient;

auto gtt = new RestInterfaceClient!IGttApi("http://127.0.0.1:8082/");
gtt.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
```

**Tracking-Anfragen von SAP empfangen** (Consumer API for Order Tracking). Hier ist die Richtung umgekehrt: SAP ruft
das Projekt auf. Es implementiert `IOrderForTrackingApi` und registriert es im eigenen Router:

```d
class Receiver : IOrderForTrackingApi {
@safe:
  TrackingDto putOrderForTracking(Json order) { return TrackingDto(start(order)); }
  TrackingDto deleteOrderForTracking(Json order) { return TrackingDto(stop(order)); }
}

router.registerRestInterface!IOrderForTrackingApi(new Receiver); // PUT, DELETE /OrderForTracking
```

SAP erwartet die `trackId` in der Antwort. Die Anmeldung von SAP muss das Projekt selbst prüfen.

## Start als Dienst

Voraussetzungen: D-Compiler (getestet mit DMD 2.114) und dub, Linux, ein technischer Benutzer aus GTT.

```sh
export GTT_URL=https://<subdomain>.gtt-flp-lbnplatform.cfapps.eu10.hana.ondemand.com
export GTT_TENANT=gttsampleso01
export GTT_USER=<technischer Benutzer>
export GTT_PASSWORD_FILE=config/password
export GTT_API_KEY=$(openssl rand -hex 32)
dub run

curl -H "Authorization: Bearer $GTT_API_KEY" http://127.0.0.1:8082/api/v1/process-types
```

## Endpunkte

Alle Pfade beginnen mit `/api/v1`. Außer `/health` verlangen alle den Header `Authorization: Bearer <Schlüssel>`.

`:model` ist ein Kurzname (`sof`, wird zu `com.<GTT_TENANT>.gtt.app.sof`) oder ein vollständiger Namespace
(`com.sap.gtt.app.tfo`). `<ns>` steht unten für diesen Namespace. Den Servicenamen bildet der Adapter wie SAP
(`sofService`, `sofWriteService`). Weicht er ab, hilft `?service=TFOService`.

### Prozesse und Ereignisse

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| GET | `/health` | keiner, Lebenszeichen des Adapters |
| GET | `/models/:model/entities/:entity` | `/api/outbound/odata/v1/<ns>.<Service>/{entity}` |
| GET | `/models/:model/entities/:entity/count` | `.../{entity}/$count` |
| GET | `/models/:model/entities/:entity/:id` | `.../{entity}(guid'{id}')` |
| GET | `/models/:model/entities/:entity/:id/:navigation` | `.../{entity}(guid'{id}')/{navigation}` |
| GET | `/models/:model/metadata` | `.../$metadata` |
| POST | `/models/:model/events/:event` | `/api/inbound/rest/v1/<ns>.<WriteService>/{event}` |
| POST | `/idocs/tracked-processes`, `/idocs/events`, `/idocs/tracked-processes-and-events` | `/api/idoc/em/v1/TrackedProcess`, `Event`, `TrackedProcessAndEvent` |

- Listen nehmen `filter`, `orderBy`, `select`, `expand`, `top`, `skip` und `count=true`. Die Werte sind OData-Ausdrücke.
  SAP liefert höchstens 256 Einträge je Antwort, weitere mit `skip`.
- Ein Prozess wird über sein eigenes Ereignis angelegt und geändert, zum Beispiel `/events/ShipmentEvent`.
  `altKey` ist Pflicht.
- Ereignisse nehmen `sourceId`, `messageNumber` und `partitionKey` (gleicher Wert: Verarbeitung in der Reihenfolge des
  Eingangs). Mit `attachments=true` dürfen Dateien als `fileContentBase64` in der Nachricht stehen.
- **`accepted: true` heißt nur, dass SAP die Nachricht angenommen hat.** Verarbeitet wird sie später. Fachliche Fehler
  zeigt SAP nur in seinen eigenen Protokollen.
- IDocs werden als `{"xml": "<soap-env:Envelope ...>"}` geschickt.

### Standorte, Modelle, Export

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| GET, POST | `/locations` | `/api/location/v1/Location` |
| GET | `/process-types` | `/api/metadata/external/v1/process-types` |
| GET | `/models/:model/annotation` | `/api/metadata/v1/model/<ns>/annotation` |
| GET | `/models/:model/i18n/:file` | `/api/metadata/v1/model/<ns>/i18n/{file}` |
| GET | `/models/:model/process-types/:type/event-types` | `.../combined-model/{type}/admissibleEventTypes` |
| GET | `/models/:model/event-types/:type/elements` | `.../combined-model/{type}/elements` |
| POST | `/models/:model/exports` | `/api/data-load/v1/<ns>/exportBusinessData` |
| GET | `/models/:model/exports`, `/models/:model/exports/:id` | `/api/data-load/v1/<ns>/data-export`, `.../{id}` |
| GET | `/export-files/:file` | `/api/outbound/v1/document/{fileID}`, liefert die ZIP-Datei |

`POST /locations?correctGeocode=true` lässt SAP die Koordinaten aus der Adresse bestimmen, `annotation?complete=true`
liefert die vollständige Fassung, `event-types?language=de` übersetzte Texte.

Export: `{"startTime": "...", "endTime": "...", "queryByField": "LAST_CHANGE_DATETIME", "processTypes": ["..."]}`
senden, den Auftrag abfragen, bis `status` den Wert `COMPLETED` hat, dann jede `fileID` aus `fileInfoList` laden. Der
technische Benutzer braucht dafür die Rolle `MetadataServiceIntegrationTemplate`.

### Order Events (Provider API)

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| POST | `/order-events` | Adresse aus `GTT_EVENTS_URL` |

Für Frachtführer und Datenlieferanten. Adresse, Client-ID und Secret kommen von SAP (Support-Komponente SBN-LBN-INT).
SAPs Beispiele verwenden den Pfad `/http/http/v1/tracking/events`.

### Format der Antworten

Die OData-Hülle (`d`, `results`, `__count`) entfernt der Adapter, die Felder selbst bleiben unverändert. Zeitangaben in
OData-Schreibweise (`/Date(...)/`) werden also nicht umgerechnet.

```json
{"items": [{"trackingId": "..."}], "count": 300}
{"error": {"status": 404, "message": "Not found at SAP: ...", "upstreamStatus": 404}}
```

| Status | Ursache |
|---|---|
| 400 | ungültige Anfrage, vom Adapter oder von SAP abgelehnt |
| 401 | API-Schlüssel des Adapters fehlt oder ist falsch |
| 403 | Adapter läuft im Nur-Lese-Modus |
| 404 / 409 | bei SAP nicht gefunden / Konflikt |
| 429 | SAP begrenzt die Anfragen, `Retry-After` wird weitergegeben |
| 501 | Tenant oder Order-Events-API ist nicht eingerichtet |
| 502 | SAP meldet einen Fehler, lehnt den Benutzer ab oder die Antwort ist zu groß |
| 503 / 504 | SAP nicht erreichbar / Zeitlimit überschritten |

Nach 504 oder 503 ist offen, ob SAP ein Ereignis noch angenommen hat. Der Adapter wiederholt es nicht von selbst.

## Konfiguration

Reihenfolge: Vorgaben, dann `config/default.json` (oder die Datei in `GTT_CONFIG`), dann Umgebungsvariablen.

| Variable | Vorgabe | Bedeutung |
|---|---|---|
| `GTT_URL` | | Adresse des GTT-Launchpads, mit oder ohne `/api` |
| `GTT_TENANT` | | Tenant-Name für kurze Modellnamen |
| `GTT_USER`, `GTT_PASSWORD_FILE` oder `GTT_PASSWORD` | | technischer Benutzer |
| `GTT_TOKEN_URL` | | leer: Basic Authentication, sonst OAuth 2.0 (Client Credentials) |
| `GTT_EVENTS_URL` | | vollständige Adresse der Order-Events-API |
| `GTT_EVENTS_USER`, `GTT_EVENTS_PASSWORD_FILE` oder `GTT_EVENTS_PASSWORD` | | Client-ID und Secret |
| `GTT_EVENTS_TOKEN_URL` | | Token-Adresse |
| `GTT_API_KEY` | | Pflicht, außer bei `GTT_ALLOW_ANONYMOUS=true` |
| `GTT_READ_ONLY` | `false` | sperrt alles, was Daten sendet |
| `GTT_CA_FILE` | die des Systems | vertrauenswürdige Zertifizierungsstellen (PEM) |
| `GTT_CONNECT_TIMEOUT`, `GTT_READ_TIMEOUT` | `10`, `120` | Sekunden |
| `GTT_MAX_RESPONSE_MB` | `64` | größte Antwort von SAP; für große Exporte erhöhen, sie liegt im Speicher |
| `GTT_HTTP_BIND`, `GTT_HTTP_PORT` | `127.0.0.1,::1`, `8082` | Adressen des Servers |
| `GTT_TLS_CERTIFICATE`, `GTT_TLS_KEY` | | PEM-Dateien für HTTPS |

Mindestens `GTT_URL` oder `GTT_EVENTS_URL` muss gesetzt sein. Zu SAP geht es nur über HTTPS mit geprüftem Zertifikat.

## Tests und Grenzen

```sh
dub test
```

- Der End-to-End-Test läuft gegen eine Nachbildung von SAP. **Gegen einen echten GTT-Tenant wurde der Adapter noch
  nicht getestet.**
- Die OpenAPI-Dateien der beiden Hub-APIs liegen hinter dem SAP-Login. Grundlage waren SAPs Postman-Sammlungen und
  Beispielnachrichten. Vor dem Einsatz mit dem Hub vergleichen: die Adresse der Order-Events-API sowie Pfad und
  Rückgabe von `OrderForTracking`.
- Nicht enthalten: Dateien per `multipart/form-data` (stattdessen `attachments=true`), OData-Batch, zusammengesetzte
  Schlüssel, Client-Zertifikate.

## Quellen

- [Interface Reference Guide, April 2025](https://help.sap.com/doc/83adce4bf4514737884c9d420cafe7ee/LBN/en-US/SAP_LBN_GTT_Interface_Ref_Guide.pdf)
- [Hub-Paket Global Track and Trace](https://api.sap.com/package/LbnGlobalTrackAndTrace/rest)
- [Beispiel-Apps mit Client für die Kern-Engine](https://github.com/SAP-samples/logistics-business-network-gtt-samples)
- [Postman-Sammlungen und Beispielnachrichten](https://github.com/SAP-archive/logistics-business-network-integration)
