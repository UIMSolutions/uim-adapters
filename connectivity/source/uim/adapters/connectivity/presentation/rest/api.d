/** REST interfaces of the adapter.

  They have two implementations: `DestinationServiceController` talks to SAP directly,
  `RestInterfaceClient!IDestinationServiceApi` to an adapter that runs as a service. */
module uim.adapters.connectivity.presentation.rest.api;

import vibe.http.common : HTTPMethod;
import vibe.web.rest;

import uim.adapters.connectivity.domain.types.configuration;
import uim.adapters.connectivity.domain.types.options;
import uim.adapters.connectivity.domain.types.results;

struct Health {
  string status;
}

@path("/api/v1/")
interface IDestinationServiceApi {
@safe:
  /// Liveness of the adapter; does not call SAP.
  @method(HTTPMethod.GET) @path("health")
  Health health();

  /// Searches the service instance first, then the subaccount. SAP also fetches the tokens.
  @method(HTTPMethod.GET) @path("destinations/:name")
  Lookup find(string _name);

  @method(HTTPMethod.POST) @path("destinations/:name/find")
  Lookup findWith(string _name, @viaBody() LookupOptions options);

  /** Reads from exactly one level: `instance` (default), `subaccount`, `provider_instance` or
    `provider_subaccount`. */
  @method(HTTPMethod.POST) @path("destinations/:name/consume")
  Lookup consume(string _name, @viaBody() LookupOptions options, @viaQuery("level") string level = "");

  @path("subaccount") ILevelApi subaccount();

  /// Service instance, or subscription with the credentials of a subscriber.
  @path("instance") ILevelApi instance();

  @path("trust") ITrustApi trust();

  /// Makes SAP forget its relation between service instances and Identity service instances.
  @method(HTTPMethod.DELETE) @path("caches/identity")
  void resetIdentityCache();
}

/// Everything that is stored on one level.
interface ILevelApi {
@safe:
  @path("/") IDestinationCollection destinations();
  @path("/") ICertificateCollection certificates();
  @path("/") IFragmentCollection fragments();
}

interface IDestinationCollection {
@safe:
  /// `filter` (see `nameIn`, `hasLabel`, ...), `namesOnly` and `page` exclude each other.
  @method(HTTPMethod.GET) @path("destinations")
  Page!Destination list(@viaQuery("filter") string filter = "", @viaQuery("includeMetadata") string includeMetadata = "",
    @viaQuery("namesOnly") bool namesOnly = false, @viaQuery("page") uint page = 0,
    @viaQuery("pageSize") uint pageSize = 0, @viaQuery("count") bool count = false);

  @method(HTTPMethod.GET) @path("destinations/:name")
  Document!Destination get(string _name, @viaQuery("ifNoneMatch") string ifNoneMatch = "",
    @viaQuery("ifMatch") string ifMatch = "");

  @method(HTTPMethod.POST) @path("destinations")
  ChangeResult create(@viaBody() Destination destination, @viaQuery("includeMetadata") string includeMetadata = "");

  /// Some may fail while others succeed, check each result.
  @method(HTTPMethod.POST) @path("destinations/bulk")
  ChangeResult[] createAll(@viaBody() Destination[] destinations,
    @viaQuery("includeMetadata") string includeMetadata = "");

  /// Replaces all properties.
  @method(HTTPMethod.PUT) @path("destinations")
  ChangeResult update(@viaBody() Destination destination);

  @method(HTTPMethod.PUT) @path("destinations/bulk")
  ChangeResult[] updateAll(@viaBody() Destination[] destinations);

  /// Changes only the given properties; `null` deletes one.
  @method(HTTPMethod.PATCH) @path("destinations")
  void patch(@viaBody() Destination changes);

  @method(HTTPMethod.DELETE) @path("destinations/:name")
  Removed remove(string _name);

  @method(HTTPMethod.POST) @path("destinations/delete")
  RemovedList removeAll(@viaBody() string[] names);

  @method(HTTPMethod.GET) @path("destinations/:name/labels")
  Label[] labels(string _name);

  @method(HTTPMethod.PUT) @path("destinations/:name/labels")
  void setLabels(string _name, @viaBody() Label[] labels);

  @method(HTTPMethod.POST) @path("destinations/:name/labels")
  void addLabels(string _name, @viaBody() Label[] labels);

  @method(HTTPMethod.POST) @path("destinations/:name/labels/delete")
  void removeLabels(string _name, @viaBody() Label[] labels);
}

interface ICertificateCollection {
@safe:
  /// `filter` (only `nameIn` and `hasLabel`), `namesOnly` and `page` exclude each other.
  @method(HTTPMethod.GET) @path("certificates")
  Page!Certificate list(@viaQuery("filter") string filter = "", @viaQuery("includeMetadata") string includeMetadata = "",
    @viaQuery("namesOnly") bool namesOnly = false, @viaQuery("page") uint page = 0,
    @viaQuery("pageSize") uint pageSize = 0, @viaQuery("count") bool count = false);

  @method(HTTPMethod.GET) @path("certificates/:name")
  Document!Certificate get(string _name, @viaQuery("ifNoneMatch") string ifNoneMatch = "",
    @viaQuery("ifMatch") string ifMatch = "");

  @method(HTTPMethod.GET) @path("certificates/:name/public-keys")
  PublicKey[] publicKeys(string _name);

  @method(HTTPMethod.POST) @path("certificates")
  ChangeResult create(@viaBody() Certificate certificate, @viaQuery("includeMetadata") string includeMetadata = "");

  /// Some may fail while others succeed, check each result.
  @method(HTTPMethod.POST) @path("certificates/bulk")
  ChangeResult[] createAll(@viaBody() Certificate[] certificates,
    @viaQuery("includeMetadata") string includeMetadata = "");

  /// SAP generates the key pair and the certificate.
  @method(HTTPMethod.POST) @path("certificates/generate")
  ChangeResult generate(@viaBody() CertificateRequest request);

  @method(HTTPMethod.PUT) @path("certificates")
  ChangeResult update(@viaBody() Certificate certificate);

  @method(HTTPMethod.PUT) @path("certificates/bulk")
  ChangeResult[] updateAll(@viaBody() Certificate[] certificates);

  /// Like `generate`, but replaces an existing certificate.
  @method(HTTPMethod.PUT) @path("certificates/generate")
  ChangeResult regenerate(@viaBody() CertificateRequest request);

  @method(HTTPMethod.DELETE) @path("certificates/:name")
  Removed remove(string _name);

  @method(HTTPMethod.POST) @path("certificates/delete")
  RemovedList removeAll(@viaBody() string[] names);

  @method(HTTPMethod.GET) @path("certificates/:name/labels")
  Label[] labels(string _name);

  @method(HTTPMethod.PUT) @path("certificates/:name/labels")
  void setLabels(string _name, @viaBody() Label[] labels);

  @method(HTTPMethod.POST) @path("certificates/:name/labels")
  void addLabels(string _name, @viaBody() Label[] labels);

  @method(HTTPMethod.POST) @path("certificates/:name/labels/delete")
  void removeLabels(string _name, @viaBody() Label[] labels);
}

/// SAP offers neither paging nor bulk requests for fragments.
interface IFragmentCollection {
@safe:
  /// `filter`: only `hasLabel`.
  @method(HTTPMethod.GET) @path("fragments")
  Page!Fragment list(@viaQuery("filter") string filter = "", @viaQuery("includeMetadata") string includeMetadata = "");

  @method(HTTPMethod.GET) @path("fragments/:name")
  Document!Fragment get(string _name);

  @method(HTTPMethod.POST) @path("fragments")
  ChangeResult create(@viaBody() Fragment fragment, @viaQuery("includeMetadata") string includeMetadata = "");

  /// Replaces all properties.
  @method(HTTPMethod.PUT) @path("fragments")
  ChangeResult update(@viaBody() Fragment fragment);

  /// Changes only the given properties; `null` deletes one.
  @method(HTTPMethod.PATCH) @path("fragments")
  void patch(@viaBody() Fragment changes);

  @method(HTTPMethod.DELETE) @path("fragments/:name")
  Removed remove(string _name);

  @method(HTTPMethod.GET) @path("fragments/:name/labels")
  Label[] labels(string _name);

  @method(HTTPMethod.PUT) @path("fragments/:name/labels")
  void setLabels(string _name, @viaBody() Label[] labels);

  @method(HTTPMethod.POST) @path("fragments/:name/labels")
  void addLabels(string _name, @viaBody() Label[] labels);

  @method(HTTPMethod.POST) @path("fragments/:name/labels/delete")
  void removeLabels(string _name, @viaBody() Label[] labels);
}

/// Certificates with which SAP signs the SAML assertions of the subaccount.
interface ITrustApi {
@safe:
  @method(HTTPMethod.GET) @path("metadata")
  SamlMetadata metadata();

  @method(HTTPMethod.GET) @path("certificate")
  TrustCertificate certificate();

  /// Creates or replaces the active certificate. Target systems must trust the new one.
  @method(HTTPMethod.POST) @path("certificate")
  TrustCertificate renew();

  @method(HTTPMethod.GET) @path("certificate/passive")
  TrustCertificate passiveCertificate();

  @method(HTTPMethod.POST) @path("certificate/passive")
  TrustCertificate renewPassive();

  @method(HTTPMethod.DELETE) @path("certificate/passive")
  Removed removePassive();

  /// Swaps the active and the passive certificate.
  @method(HTTPMethod.POST) @path("rotate")
  TrustCertificatePair rotate();
}
