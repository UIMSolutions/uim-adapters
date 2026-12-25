module uim.adapters.gtt.domain.types.message;

enum Verb { get, post }

struct NameValue {
  string name;
  string value;
}

/// A request to one of the SAP APIs, without host and credentials.
struct GttRequest {
  Verb verb;
  string path; /// relative to the base address, for example `/api/location/v1/Location`
  NameValue[] query;
  string accept = "application/json";
  NameValue[] headers;
  string contentType; /// empty: no body
  string content;
}

/// A successful (2xx) answer.
struct GttReply {
  int status;
  string contentType;
  immutable(ubyte)[] content;
}
