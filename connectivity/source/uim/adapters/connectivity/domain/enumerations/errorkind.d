module uim.adapters.connectivity.domain.enumerations.errorkind;

/// Technology neutral classification of failures.
enum ErrorKind {
  badRequest, /// invalid parameter or body
  forbidden, /// function is disabled in this adapter
  notFound, /// destination, certificate or fragment does not exist
  conflict, /// name in use
  preconditionFailed, /// the ETag of `ifMatch` is outdated
  rateLimited, /// SAP asks to slow down
  upstream, /// SAP failed, rejected the credentials or could not fetch a token for a destination
  unavailable, /// SAP could not be reached
  timeout /// SAP did not answer in time
}
