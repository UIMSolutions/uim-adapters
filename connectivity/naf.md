# NAF v4

| Sicht | Inhalt |
|---|---|
| C1 Capability Taxonomy | Destinations des SAP BTP nutzen und verwalten: Suche mit Token, Destinations, Zertifikate, Fragmente, Labels, Vertrauensstellung |
| S1 Service Taxonomy | Such-, Verwaltungs-, Zertifikats-, Vertrauensdienst, Lebenszeichen |
| S3 Service Interfaces | REST unter `/api/v1`, siehe [README](README.md#endpunkte); D-Schnittstelle `IDestinationServiceApi` |
| S4 Service Functions | Schlüssel prüfen, Subscriber zuordnen, Anfrage prüfen, Token beschaffen, SAP aufrufen, Fehler abbilden |
| L2 Logical Scenario | Projekt oder Client, Adapter, Destination Service, XSUAA; der Adapter hält nur Tokens |
| L4 Logical Activities | siehe Ablauf in [uml.md](uml.md#ablauf-einer-suche) |
| P1 Resource Types | D-Bibliothek oder Linux-Prozess `uim-connectivity-rest`, OpenSSL |
| P3 Resource Connectivity | HTTP(S), Vorgabe Port 8083, zum Adapter; HTTPS, Port 443, zu SAP, wahlweise mit mTLS zum Token-Dienst |
| A1 Meta-Data | Apache-2.0, vibe.d 0.10.7, D |
