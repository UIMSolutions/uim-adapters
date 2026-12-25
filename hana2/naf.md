# NAF v4

| Sicht | Inhalt |
|---|---|
| C1 Capability Taxonomy | Datenzugriff auf SAP HANA 2.0 über HTTP/JSON: Abfragen, Ändern, Katalog, Prozeduren |
| S1 Service Taxonomy | SQL-Dienst, Zeilendienst, Katalogdienst, Prozedurdienst, Lebenszeichen |
| S3 Service Interfaces | REST unter `/api/v1`, siehe [README](README.md#endpunkte); D-Schnittstelle `IHana2Api` |
| S4 Service Functions | Schlüssel prüfen, JSON in SQL-Werte wandeln, SQL bilden, Transaktion ausführen, Fehler abbilden |
| L2 Logical Scenario | Client, Adapter und Datenbank; der Adapter hält keinen fachlichen Zustand |
| L4 Logical Activities | siehe Ablauf in [uml.md](uml.md#ablauf-einer-anfrage) |
| P1 Resource Types | Linux-Prozess `uim-hana2-rest`, unixODBC, SAP HANA Client |
| P3 Resource Connectivity | HTTP(S), Vorgabe Port 8080, zum Adapter; SQL-Protokoll mit TLS, Vorgabe Port 30015, zur HANA |
| A1 Meta-Data | Apache-2.0, vibe.d 0.10.7, D |
