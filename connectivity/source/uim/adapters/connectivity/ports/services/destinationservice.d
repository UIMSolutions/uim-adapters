module uim.adapters.connectivity.ports.services.destinationservice;

import vibe.data.json : Json;

import uim.adapters.connectivity.domain.enumerations.scopes;
import uim.adapters.connectivity.domain.types.options;
import uim.adapters.connectivity.domain.types.results;

/// Driving port: everything the presentation layer can ask for.
interface IDestinationService {
@safe:
  /// Searches the service instance first, then the subaccount.
  Lookup find(string name, LookupOptions options);
  /// Reads from exactly one level: `instance`, `subaccount`, `provider_instance` or `provider_subaccount`.
  Lookup consume(string name, string level, LookupOptions options);

  // configurations as JSON objects of SAP
  Page!Json list(Level level, Kind kind, ListOptions options);
  Document!Json get(Level level, Kind kind, string name, string ifNoneMatch, string ifMatch);
  ChangeResult create(Level level, Kind kind, Json item, string includeMetadata);
  ChangeResult[] createAll(Level level, Kind kind, Json[] items, string includeMetadata);
  ChangeResult update(Level level, Kind kind, Json item);
  ChangeResult[] updateAll(Level level, Kind kind, Json[] items);
  void patch(Level level, Kind kind, Json changes);
  Removed remove(Level level, Kind kind, string name);
  RemovedList removeAll(Level level, Kind kind, string[] names);

  // labels
  Label[] labels(Level level, Kind kind, string name);
  void setLabels(Level level, Kind kind, string name, Label[] labels);
  void addLabels(Level level, Kind kind, string name, Label[] labels);
  void removeLabels(Level level, Kind kind, string name, Label[] labels);

  // certificates
  /// `renew` replaces an existing certificate.
  ChangeResult generateCertificate(Level level, CertificateRequest request, bool renew);
  PublicKey[] publicKeys(Level level, string name);

  // trust of the subaccount
  SamlMetadata samlMetadata();
  TrustCertificate trustCertificate(bool passive);
  TrustCertificate renewTrustCertificate(bool passive);
  Removed removePassiveTrustCertificate();
  TrustCertificatePair rotateTrustCertificates();

  void resetIdentityCache();
}
