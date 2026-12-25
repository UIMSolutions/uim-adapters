module uim.adapters.gtt.domain.enumerations.errorkind;

/// Technology neutral classification of failures.
enum ErrorKind {
  badRequest, /// invalid parameter or body
  forbidden, /// function is disabled in this adapter
  notFound, /// model, entity or document does not exist
  conflict, /// rejected because of the current state
  rateLimited, /// SAP asks to slow down
  notConfigured, /// address or credentials for this function are missing
  upstream, /// SAP failed or rejected the credentials of the adapter
  unavailable, /// SAP could not be reached
  timeout /// SAP did not answer in time
}
