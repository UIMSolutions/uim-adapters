# uim-adapter-hana2

REST-Adapter für SAP HANA 2.0 auf Basis von vibe.d 0.10.7. Er übersetzt JSON über HTTP in
SQL-Aufrufe der HANA-Client-Schnittstelle (ODBC, Treiber `HDBODBC`).

```
HTTP/JSON ──> vibe.d REST ──> Hana2Service ──> OdbcGateway (Pool, Worker-Threads) ──> HDBODBC ──> HANA 2
```

Weitere Dokumente: [UML](uml.md), [NAF v4](naf.md)

## Voraussetzungen

- D-Compiler (getestet mit DMD 2.114) und dub, Linux
- unixODBC zur Laufzeit (`libodbc.so.2`); Entwicklungspakete sind nicht nötig
- SAP HANA Client mit `libodbcHDB.so`, eingetragen in `/etc/odbcinst.ini`:

```ini
[HDBODBC]
Driver = /usr/sap/hdbclient/libodbcHDB.so
```

`HANA2_DRIVER` nimmt statt des Namens auch den Pfad der Bibliothek.

## Start

```sh
export HANA2_HOST=hana.example.com HANA2_PORT=30015
export HANA2_USER=REST_USER HANA2_PASSWORD=...
export HANA2_API_KEY=$(openssl rand -hex 32)
dub run

curl -H "Authorization: Bearer $HANA2_API_KEY" http://127.0.0.1:8080/api/v1/info
```

## Endpunkte

Alle Pfade beginnen mit `/api/v1`. Außer `/health` verlangen alle den Header `Authorization: Bearer <Schlüssel>`.

| Methode | Pfad | Zweck |
|---|---|---|
| GET | `/health` | Lebenszeichen des Adapters, ohne Datenbankzugriff |
| GET | `/info` | Version und Name der Datenbank (`SYS.M_DATABASE`) |
| POST | `/query` | `SELECT`/`WITH`: `{"sql", "params", "limit"}` |
| POST | `/execute` | eine beliebige Anweisung: `{"sql", "params"}` |
| POST | `/transaction` | mehrere Anweisungen, alle oder keine: `{"statements": [{"sql", "params"}]}` |
| GET | `/schemas` | Schemas |
| GET | `/schemas/:schema/tables` | Tabellen |
| GET | `/schemas/:schema/views` | Views |
| GET | `/schemas/:schema/procedures` | Prozeduren |
| GET | `/schemas/:schema/tables/:table` | Spalten und Primärschlüssel einer Tabelle oder View |
| GET | `/schemas/:schema/tables/:table/rows` | Zeilen lesen: `select`, `filter`, `orderBy`, `limit`, `offset` |
| POST | `/schemas/:schema/tables/:table/rows` | Zeilen einfügen: `{"rows": [{...}]}` |
| PATCH | `/schemas/:schema/tables/:table/rows` | Zeilen ändern: `{"filter", "values"}` |
| DELETE | `/schemas/:schema/tables/:table/rows?filter=` | Zeilen löschen |
| POST | `/schemas/:schema/procedures/:procedure/call` | Prozedur aufrufen: `{"parameters": {...}}` |

Namen mit Schrägstrich werden kodiert, zum Beispiel `/BIC/T` als `%2FBIC%2FT`.

```sh
H="Authorization: Bearer $HANA2_API_KEY"; J="Content-Type: application/json"; U=http://127.0.0.1:8080/api/v1

curl -H "$H" -H "$J" $U/query -d '{"sql": "SELECT * FROM SALES.ORDERS WHERE ID = ?", "params": [42]}'

curl -H "$H" -G $U/schemas/SALES/tables/ORDERS/rows \
  --data-urlencode 'filter={"STATUS": "OPEN", "AMOUNT": {"ge": 100}}' -d orderBy=-ID -d limit=20

curl -H "$H" -H "$J" -X PATCH $U/schemas/SALES/tables/ORDERS/rows \
  -d '{"filter": {"ID": 42}, "values": {"STATUS": "DONE"}}'
```

### Filter

Ein Filter ist ein JSON-Objekt, alle Bedingungen gelten gemeinsam (AND). Operatoren: `eq`, `ne`, `lt`, `le`,
`gt`, `ge`, `like`, `in`, `isNull`. Ein Wert ohne Operator bedeutet `eq`, `null` bedeutet `IS NULL`.
PATCH und DELETE lehnen einen leeren Filter ab.

`orderBy=NAME,-ID` sortiert nach NAME aufsteigend und ID absteigend. Beim Blättern mit `offset` immer eine
eindeutige Sortierung angeben, sonst ist die Reihenfolge der Seiten nicht festgelegt.

### Antwort

```json
{"columns": [{"name": "ID", "type": "BIGINT", "nullable": false}],
 "rows": [{"ID": 42}], "rowCount": 1, "truncated": false}
```

`truncated: true` heißt, dass es weitere Zeilen gibt. Doppelte Spaltennamen erhalten einen Zusatz (`ID`, `ID_2`).

| HANA | JSON |
|---|---|
| TINYINT bis BIGINT | Zahl (JavaScript rundet oberhalb von 2^53) |
| REAL, DOUBLE | Zahl |
| DECIMAL | Zeichenkette, damit keine Stellen verloren gehen |
| DATE, TIME, TIMESTAMP, Text, NCLOB | Zeichenkette |
| VARBINARY, BLOB | Base64-Zeichenkette; in Anfragen `{"$binary": "<base64>"}` |

### Fehler

```json
{"error": {"status": 409, "message": "...", "sqlState": "23000", "nativeCode": 301}}
```

| Status | Ursache |
|---|---|
| 400 | ungültige Anfrage oder ungültiges SQL |
| 401 / 403 | Schlüssel fehlt oder ist falsch / Recht fehlt oder Funktion abgeschaltet |
| 404 | Tabelle, View oder Schema unbekannt |
| 409 | Constraint verletzt, Deadlock, Lock-Timeout |
| 503 / 504 | Datenbank nicht erreichbar oder Pool erschöpft / Zeitlimit überschritten |

## Konfiguration

Reihenfolge: Vorgaben, dann `config/default.json` (oder die Datei in `HANA2_CONFIG`), dann Umgebungsvariablen.

| Variable | Vorgabe | Bedeutung |
|---|---|---|
| `HANA2_HOST`, `HANA2_PORT` | `localhost`, `30015` | SQL-Port der Datenbank |
| `HANA2_USER`, `HANA2_PASSWORD` | | Datenbankbenutzer |
| `HANA2_DATABASE` | | Tenant, nur beim Verbinden über den Port der SYSTEMDB |
| `HANA2_SCHEMA` | | aktuelles Schema |
| `HANA2_ENCRYPT`, `HANA2_VALIDATE_CERTIFICATE` | `true` | TLS zur Datenbank |
| `HANA2_CONNECTION_STRING` | | ersetzt alle Verbindungsangaben oben |
| `HANA2_DRIVER`, `HANA2_ODBC_LIBRARY` | `HDBODBC`, `libodbc.so.2` | Treiber und Treibermanager |
| `HANA2_POOL_SIZE` | `8` | Verbindungen und Worker-Threads |
| `HANA2_CONNECT_TIMEOUT`, `HANA2_QUERY_TIMEOUT` | `10`, `60` | Sekunden |
| `HANA2_API_KEY` | | Pflicht, außer bei `HANA2_ALLOW_ANONYMOUS=true` |
| `HANA2_READ_ONLY` | `false` | sperrt alles, was Daten ändern kann, auch Prozeduren |
| `HANA2_RAW_SQL` | `true` | `false` sperrt `/query`, `/execute` und `/transaction` |
| `HANA2_DEFAULT_ROWS`, `HANA2_MAX_ROWS` | `1000`, `10000` | Zeilen je Ergebnis |
| `HANA2_HTTP_BIND`, `HANA2_HTTP_PORT` | `127.0.0.1,::1`, `8080` | Adressen des Servers |
| `HANA2_TLS_CERTIFICATE`, `HANA2_TLS_KEY` | | PEM-Dateien für HTTPS |

In der JSON-Datei gibt es zusätzlich `database.initStatements`, das sind Anweisungen für jede neue Verbindung.

## Sicherheit

- Wer den API-Schlüssel hat, handelt mit allen Rechten des Datenbankbenutzers. Deshalb einen eigenen Benutzer
  mit möglichst wenigen Rechten verwenden und Raw SQL abschalten, wenn es nicht gebraucht wird.
- Der Schlüssel gehört nicht unverschlüsselt ins Netz: außerhalb von localhost HTTPS einschalten.
- Werte werden immer gebunden, Bezeichner immer maskiert.

## Verhalten und Grenzen

- Jede Anfrage ist eine eigene Transaktion. DDL beendet in HANA eine Transaktion selbst und lässt sich nicht zurückrollen.
- Nach DDL, `SET` und `CALL` wird die Verbindung geschlossen, damit Sitzungszustand nicht in fremde Anfragen gelangt.
- Prozeduren: skalare IN-, OUT- und INOUT-Parameter sowie Tabellen als Ausgabe. Tabellen als Eingabe gehen nicht.
  Alle Eingaben sind anzugeben, auch solche mit Vorgabewert. Textausgaben sind auf 5000 Zeichen begrenzt.
- Ergebnisse werden vollständig im Speicher aufgebaut, auch LOBs. Bei großen LOBs `limit` klein halten.

## Tests

```sh
dub test

# zusätzlich End-to-End über einen echten ODBC-Treiber (Paket libsqliteodbc)
HANA2_TEST_SQLITE_ODBC=/usr/lib/x86_64-linux-gnu/odbc/libsqlite3odbc.so dub test
```

SQLite steht dabei stellvertretend für HANA. **Gegen eine echte HANA wurde der Adapter noch nicht getestet.**
Zuerst zu prüfen sind Anmeldung mit TLS, die Katalogabfragen und Prozeduren mit OUT- und Tabellenparametern.

## Nutzung als Bibliothek

```d
import uim.adapters.hana2;
import vibe.http.client : HTTPClientRequest;
import vibe.web.rest : RestInterfaceClient;

auto api = new RestInterfaceClient!IHana2Api("http://127.0.0.1:8080/");
api.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
auto rows = api.rows("SALES", "ORDERS");
```
