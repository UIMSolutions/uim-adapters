# NAF v4

| Sicht | Inhalt |
|---|---|
| C1 Capability Taxonomy | Verwaltung der SAP HANA Cloud über HTTP/JSON: Inventar, Überwachung, Verbrauch, Lebenszyklus |
| S1 Service Taxonomy | Inventar-, Alert-, Metrik-, Metering-, Lebenszyklusdienst, Lebenszeichen |
| S3 Service Interfaces | REST unter `/api/v1`, siehe [README](README.md#endpunkte); D-Schnittstelle `IHanaCloudApi` |
| S4 Service Functions | Schlüssel prüfen, Anfrage prüfen, Token beschaffen, SAP aufrufen, Fehler abbilden |
| L2 Logical Scenario | Client, Adapter, SAP-API-Gateway, SAP Service Manager, XSUAA; der Adapter hält nur Tokens |
| L4 Logical Activities | siehe Ablauf in [uml.md](uml.md#ablauf-einer-anfrage) |
| P1 Resource Types | Linux-Prozess `uim-hanacloud-rest`, OpenSSL |
| P3 Resource Connectivity | HTTP(S), Vorgabe Port 8081, zum Adapter; HTTPS, Port 443, zu SAP |
| A1 Meta-Data | Apache-2.0, vibe.d 0.10.7, D |
