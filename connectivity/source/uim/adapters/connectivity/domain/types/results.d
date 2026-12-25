module uim.adapters.connectivity.domain.types.results;

import vibe.data.json;

import uim.adapters.connectivity.domain.enumerations.errorkind;
import uim.adapters.connectivity.domain.exceptions.destinationexception;
import uim.adapters.connectivity.domain.types.configuration;

struct Owner {
  string subaccountId;
  string instanceId; /// empty: found on subaccount level
}

/// A token that SAP fetched for the destination.
struct AuthToken {
  string type; /// `Basic`, `Bearer`, ...
  string value;
  string headerName; /// ready to use header for the target system
  string headerValue;
  long expiresIn; /// seconds; 0: unknown
  string scopes;
  string refreshToken;
  string issuedTokenType;
  string error; /// not empty: SAP could not fetch the token
}

/// A destination with everything needed to call the target system.
struct Lookup {
  string etag;
  bool notModified; /// answer to `ifNoneMatch`; the other fields are empty then
  Owner owner; /// only from `find`; for `consume` see `destination.metadata`
  Destination destination;
  Certificate[] certificates;
  AuthToken[] tokens;

  /** Headers for requests to the target system: those of the tokens and the properties `URL.headers.*`.
    Throws if SAP could not fetch a token. */
  string[string] headers() const @safe {
    enum prefix = "URL.headers.";
    string[string] result;
    foreach (property; destination.propertyNames)
      if (property.length > prefix.length && property[0 .. prefix.length] == prefix)
        result[property[prefix.length .. $]] = destination[property];
    foreach (ref token; tokens) {
      if (token.error.length)
        throw new DestinationException(ErrorKind.upstream,
          "SAP could not fetch the token for '" ~ destination.name ~ "': " ~ token.error);
      if (token.headerName.length) result[token.headerName] = token.headerValue;
    }
    return result;
  }
}

/// A single configuration with its version.
struct Document(T) {
  string etag;
  bool notModified; /// answer to `ifNoneMatch`; `item` is empty then
  T item;
}

struct Page(T) {
  T[] items;
  int pageCount; /// 0 unless `count` was set
  int entityCount; /// 0 unless `count` was set
  bool hasNext; /// only with `page`
}

/// Result for one configuration. In bulk requests some may fail while others succeed.
struct ChangeResult {
  string name;
  int status; /// HTTP status of SAP for this configuration
  string etag; /// only from bulk requests
  string cause; /// reason of a failure
  Json metadata; /// what `includeMetadata` asked for

  bool succeeded() const @safe { return status >= 200 && status < 300; }
}

struct Removed {
  int count;
}

struct RemovedItem {
  string name;
  string status; /// `DELETED` or `NOT_FOUND`
  string reason;
}

struct RemovedList {
  int count;
  RemovedItem[] items;
}

/// Up to 10 per configuration, with up to 10 values each. Not for secrets.
struct Label {
  string key;
  string[] values;
}

struct PublicKey {
  string aliasName; /// only for key stores
  string content; /// certificate chain in PEM format
  string subject;
}

/// Certificate in PEM format that signs the SAML assertions of the subaccount.
struct TrustCertificate {
  string certificate;
}

struct TrustCertificatePair {
  string active;
  string passive;
}

struct SamlMetadata {
  string idpMetadata; /// XML, encoded in Base64
}
