module uim.adapters.gtt.domain.types.query;

/// OData options for lists. Empty fields are not sent.
struct ListQuery {
  string filter; /// for example `trackingId eq '9900031705'`
  string orderBy; /// for example `trackingId asc`
  string select;
  string expand; /// for example `plannedEvents`; SAP recommends three levels at most
  uint top; /// SAP returns 256 entities at most
  uint skip;
  bool count; /// also ask for the total number
}

/// Optional information about the origin of an event. Empty fields are not sent.
struct MessageOrigin {
  string sourceId; /// source system, for example `QS8CLNT910`
  string messageNumber; /// number of the message in the source system
  string partitionKey; /// messages with the same key are processed in their order
}
