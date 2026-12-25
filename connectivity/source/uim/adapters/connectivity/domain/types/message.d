module uim.adapters.connectivity.domain.types.message;

import vibe.data.json : Json;

enum Verb { get, post, put, patch, delete_ }

struct Field {
  string name;
  string value;
}

/// A request to the Destination service, without host and credentials.
struct SapRequest {
  Verb verb;
  string path; /// for example `/v1/subaccountDestinations`
  Field[] query;
  Field[] headers;
  Json content; /// undefined: no body
}

/// A successful answer (2xx or 304).
struct SapReply {
  int status;
  Json content; /// undefined if the body was empty
  string etag;
  string link; /// `Link` header of a page
  string pageCount;
  string entityCount;
}
