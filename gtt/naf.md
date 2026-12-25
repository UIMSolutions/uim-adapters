# NAF v4

| Sicht | Inhalt |
|---|---|
| C1 Capability Taxonomy | Sendungsverfolgung mit SAP GTT über HTTP/JSON: Prozesse, Ereignisse, Standorte, Modelle, Export |
| S1 Service Taxonomy | Lese-, Ereignis-, IDoc-, Standort-, Modell-, Export-, Order-Events-Dienst, Lebenszeichen |
| S3 Service Interfaces | REST unter `/api/v1`, siehe [README](README.md#endpunkte); D-Schnittstellen `IGttApi`, `IOrderForTrackingApi` |
| S4 Service Functions | Schlüssel prüfen, Anfrage prüfen, anmelden, SAP aufrufen, OData und Fehler übersetzen |
| L2 Logical Scenario | Client oder Projekt, Adapter, GTT-Tenant, Order-Events-API; der Adapter hält nur Tokens |
| L4 Logical Activities | siehe Abläufe in [uml.md](uml.md#ablauf-eines-ereignisses) |
| P1 Resource Types | Linux-Prozess `uim-gtt-rest` oder Bibliothek, OpenSSL |
| P3 Resource Connectivity | HTTP(S), Vorgabe Port 8082, zum Adapter; HTTPS, Port 443, zu SAP |
| A1 Meta-Data | Apache-2.0, vibe.d 0.10.7, D |
