module uim.adapters.connectivity.domain.types.options;

import vibe.data.json : optional;

/** Options to find or consume a destination. Most of them belong to one authentication type, see the
  API reference of SAP. They are sent in the body because URLs with tokens would end up in log files. */
struct LookupOptions {
@optional:
  string[] fragments; /// applied in this order; `consume` allows `name@level`
  bool fragmentOptional; /// only with a single fragment
  bool skipCredentials;
  bool skipTokenRetrieval;
  string includeMetadata; /// `labels`; `consume` also knows `owner`, separated by `;`

  string userToken; /// JWT of the user, for user propagation
  string tenant; /// subdomain of the tenant for which SAP fetches the token
  string subjectToken; /// OAuth2TokenExchange
  string subjectTokenType;
  string actorToken;
  string actorTokenType;
  string samlAssertion; /// OAuth2SAMLBearerAssertion with `SAMLAssertionProvider=ClientProvided`
  string refreshToken; /// OAuth2RefreshToken
  string code; /// OAuth2AuthorizationCode
  string redirectUri; /// must already be URL-encoded
  string codeVerifier;
  string clientAssertion;
  string clientAssertionType;
  string clientAssertionDestination; /// only for `find`

  string chain; /// name of a predefined destination chain
  string[string] chainVariables;

  string ifNoneMatch; /// ETag; if unchanged, only `notModified` is returned
  string ifMatch; /// ETag; fails if changed
}

/// Filter, names only and paging exclude each other at SAP.
struct ListOptions {
  string filter; /// see `domain.services.filter`
  string includeMetadata; /// `modification_time;etag;shared_with_subscriber;labels`
  bool namesOnly;
  uint page; /// from 1; 0: everything at once
  uint pageSize; /// up to 1000
  bool count; /// return the number of pages and entities; only with `page`
}

/// Lets SAP generate a certificate.
struct CertificateRequest {
  string name; /// for example `client.pem`
  string commonName;
  @optional string type; /// `PEM`, or empty
  @optional string validityUnit = "YEARS"; /// `DAYS`, `MONTHS` or `YEARS`
  @optional uint validity = 1;
  @optional bool automaticRenew;
  @optional string password; /// protects the private key
  @optional string csr; /// PEM, encoded in Base64
}
