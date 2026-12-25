# uim-adapter-hanacloud

REST-Adapter für die Verwaltungs-APIs der SAP HANA Cloud auf Basis von vibe.d 0.10.7: Inventar, Alerts, Metriken,
Metering und Lebenszyklus der Instanzen. Er übernimmt die Anmeldung (OAuth 2.0) und bietet alles unter einer Adresse an.

```
HTTP/JSON ──> vibe.d REST ──> HanaCloudService ──> HttpCloudApi ──HTTPS──> SAP HANA Cloud API-Gateway
                                                        └────────HTTPS──> SAP Service Manager
```

SQL und Tabellendaten gehören nicht dazu, dafür gibt es [uim-adapter-hana2](../hana2/README.md).

Weitere Dokumente: [UML](uml.md), [NAF v4](naf.md)

## Voraussetzungen

- D-Compiler (getestet mit DMD 2.114) und dub, Linux
- mindestens einer der beiden Service Keys aus dem SAP BTP Cockpit, als JSON-Datei gespeichert:

| Service Key | Funktionen |
|---|---|
| SAP HANA Cloud, Plan `admin-api-access`, angelegt mit `{"technicalUser": true}` | Inventar, Mappings, Alerts, Metriken, Metering |
| SAP Service Manager | Instanzen anlegen, ändern, starten, stoppen, löschen |

Der Plan `admin-api-access` ist für Trial-Instanzen nicht verfügbar. Dort geht ersatzweise der Service Key der
Datenbank selbst. Er gilt nur für diese eine Instanz und nur für Alerts, Metriken und Metering.
Keys mit X.509-Zertifikat statt `clientsecret` werden nicht unterstützt.

## Start

```sh
export HANACLOUD_ADMIN_KEY_FILE=config/admin-key.json
export HANACLOUD_SM_KEY_FILE=config/sm-key.json
export HANACLOUD_API_KEY=$(openssl rand -hex 32)
dub run

curl -H "Authorization: Bearer $HANACLOUD_API_KEY" http://127.0.0.1:8081/api/v1/instances
```

## Endpunkte

Alle Pfade beginnen mit `/api/v1`. Außer `/health` verlangen alle den Header `Authorization: Bearer <Schlüssel>`.

### Inventar, Alerts, Metriken, Metering

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| GET | `/health` | keiner, Lebenszeichen des Adapters |
| GET | `/instances` | `/inventory/v2/serviceInstances` |
| GET, POST, DELETE | `/instances/:id/mappings` | `/inventory/v2/serviceInstances/{id}/instanceMappings` |
| GET | `/alerts/events` | `/alerts/v1/events` |
| PATCH | `/alerts/rules` | `/alerts/v1/rules` |
| GET | `/instances/:id/alerts/events` | `/alerts/v1/serviceInstances/{id}/events` |
| GET, PATCH | `/instances/:id/alerts/rules` | `/alerts/v1/serviceInstances/{id}/rules` |
| GET | `/instances/:id/alerts/rules/:rule` | `/alerts/v1/serviceInstances/{id}/rules/{rule}` |
| GET | `/metrics/values` | `/metrics/v1/values` |
| GET | `/instances/:id/metrics/definitions` | `/metrics/v1/serviceInstances/{id}/definitions` |
| GET | `/instances/:id/metrics/values` | `/metrics/v1/serviceInstances/{id}/values` |
| GET | `/metering/values` | `/metering/v1/values` |
| GET | `/instances/:id/metering/definitions` | `/metering/v1/serviceInstances/{id}/definitions` |
| GET | `/instances/:id/metering/values` | `/metering/v1/serviceInstances/{id}/values` |

- `events`: `alertState` (`All`, `Active`), `severity` (`INFO,NOTICE,WARNING,ERROR`), `startTimestamp`, `endTimestamp`
- `values`: `names` (Pflicht), `startTimestamp`, `endTimestamp`, `filter`, `orderBy`; bei Metriken auch `aggregates`
  und `interval` (Sekunden). `filter` und `orderBy` werden zu `$filter` und `$orderby`.
- Mapping anlegen: `{"platform": "kubernetes", "primaryId": "...", "secondaryId": "...", "isDefault": false}`,
  löschen mit `?primaryId=...&secondaryId=...`

### Lebenszyklus (Service Manager)

| Methode | Pfad | Endpunkt bei SAP |
|---|---|---|
| GET | `/service-plans` | `/v1/service_plans` |
| GET, POST | `/service-instances` | `/v1/service_instances` |
| GET, PATCH, DELETE | `/service-instances/:id` | `/v1/service_instances/{id}` |
| GET | `/service-instances/:id/parameters` | `/v1/service_instances/{id}/parameters` |
| POST | `/service-instances/:id/start`, `/stop` | PATCH mit `serviceStopped` |
| GET | `/service-instances/:id/operations/:operation` | `/v1/service_instances/{id}/operations/{operation}` |

Listen nehmen `fieldQuery`, `labelQuery`, `maxItems` und `token` (nächste Seite, aus der vorigen Antwort).
Instanzen in Cloud-Foundry-Spaces kann der Service Manager nicht ändern.

```sh
H="Authorization: Bearer $HANACLOUD_API_KEY"; U=http://127.0.0.1:8081/api/v1

curl -H "$H" "$U/instances/$ID/metrics/values?names=HDBCPU&aggregates=max&interval=3600"
curl -H "$H" -G $U/service-instances --data-urlencode "fieldQuery=name eq 'HC_HDB'"
curl -H "$H" -X POST $U/service-instances/$ID/stop
```

Änderungen laufen bei SAP meist asynchron:

```json
{"completed": false, "instanceId": "...", "operationId": "...", "instance": null}
```

Dann den Endpunkt `operations` abfragen, bis `state` nicht mehr `in progress` ist. Nach dem Löschen kann er 404
liefern, dann ist die Instanz entfernt.

### Format der Antworten

Antworten von SAP reicht der Adapter unverändert weiter, damit keine Felder verloren gehen. Eigene Formate haben
nur `health`, die Mappings, Änderungen im Service Manager und Fehler:

```json
{"error": {"status": 404, "message": "Not found at SAP: ...", "upstreamStatus": 404}}
```

| Status | Ursache |
|---|---|
| 400 | ungültige Anfrage, vom Adapter oder von SAP abgelehnt |
| 401 | API-Schlüssel des Adapters fehlt oder ist falsch |
| 403 | Adapter läuft im Nur-Lese-Modus |
| 404 / 409 | bei SAP nicht gefunden / Konflikt |
| 429 | SAP begrenzt die Anfragen, `Retry-After` wird weitergegeben |
| 501 | Service Key für diese Funktion ist nicht eingerichtet |
| 502 | SAP meldet einen Fehler oder lehnt die Zugangsdaten des Adapters ab |
| 503 / 504 | SAP nicht erreichbar / Zeitlimit überschritten |

## Konfiguration

Reihenfolge: Vorgaben, dann `config/default.json` (oder die Datei in `HANACLOUD_CONFIG`), dann Umgebungsvariablen.

| Variable | Vorgabe | Bedeutung |
|---|---|---|
| `HANACLOUD_ADMIN_KEY_FILE`, `HANACLOUD_SM_KEY_FILE` | | Dateien mit den Service Keys |
| `HANACLOUD_ADMIN_KEY`, `HANACLOUD_SM_KEY` | | Service Keys direkt als JSON, haben Vorrang vor den Dateien |
| `HANACLOUD_API_KEY` | | Pflicht, außer bei `HANACLOUD_ALLOW_ANONYMOUS=true` |
| `HANACLOUD_READ_ONLY` | `false` | sperrt alle Änderungen |
| `HANACLOUD_CA_FILE` | die des Systems | vertrauenswürdige Zertifizierungsstellen (PEM) |
| `HANACLOUD_CONNECT_TIMEOUT`, `HANACLOUD_READ_TIMEOUT` | `10`, `60` | Sekunden |
| `HANACLOUD_HTTP_BIND`, `HANACLOUD_HTTP_PORT` | `127.0.0.1,::1`, `8081` | Adressen des Servers |
| `HANACLOUD_TLS_CERTIFICATE`, `HANACLOUD_TLS_KEY` | | PEM-Dateien für HTTPS |

## Sicherheit

- Wer den API-Schlüssel hat, kann mit einem Service-Manager-Key Datenbanken **löschen**. Für reine Überwachung
  `HANACLOUD_READ_ONLY=true` setzen oder den Service-Manager-Key weglassen.
- Beim Anlegen einer Instanz steht das Systempasswort in der Anfrage. Außerhalb von localhost HTTPS einschalten.
- Zu SAP geht es nur über HTTPS mit geprüftem Zertifikat. Tokens bleiben im Speicher.
- `config/*key*.json` ist in `.gitignore` eingetragen.

## Tests

```sh
dub test
```

Der End-to-End-Test läuft gegen eine Nachbildung von SAP. **Gegen eine echte HANA Cloud wurde der Adapter noch nicht
getestet.**

## Nutzung als Bibliothek

```d
import uim.adapters.hanacloud;
import vibe.http.client : HTTPClientRequest;
import vibe.web.rest : RestInterfaceClient;

auto api = new RestInterfaceClient!IHanaCloudApi("http://127.0.0.1:8081/");
api.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
auto cpu = api.metricValues(id, "HDBCPU");
```

## Quellen

- [Alerts, Metrics und Metering (SAP-Tutorial)](https://developers.sap.com/tutorials/hana-cloud-alerts-rest-api.html)
- [Service Manager für HANA Cloud (SAP-Tutorial)](https://developers.sap.com/tutorials/hana-cloud-automation-rest.html)
- Mappings: [hana-cloud-instance-mapping-operator-for-kyma](https://github.com/SAP-samples/hana-cloud-instance-mapping-operator-for-kyma)
- Asynchrone Operationen: [sap-btp-service-operator](https://github.com/SAP/sap-btp-service-operator)
