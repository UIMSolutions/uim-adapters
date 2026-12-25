module uim.adapters.hanacloud.domain.types.message;

import vibe.data.json : Json;

enum Verb { get, post, patch, delete_ }

struct QueryParam {
  string name;
  string value;
}

/// A request to one of the SAP APIs, without host and credentials.
struct CloudRequest {
  Verb verb;
  string path; /// absolute, for example `/inventory/v2/serviceInstances`
  QueryParam[] query;
  Json content; /// undefined: no body
}

/// A successful (2xx) answer.
struct CloudReply {
  int status;
  Json content; /// undefined if the body was empty
  string location; /// `Location` header; names the operation of an asynchronous request
}
