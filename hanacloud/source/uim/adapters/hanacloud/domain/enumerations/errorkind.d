module uim.adapters.hanacloud.domain.enumerations.errorkind;

/// Technology neutral classification of failures.
enum ErrorKind {
  badRequest, /// invalid parameter or body
  forbidden, /// function is disabled in this adapter
  notFound, /// instance, rule, mapping or operation does not exist
  conflict, /// name in use, or another operation is running
  rateLimited, /// SAP asks to slow down
  notConfigured, /// the service key for this function is missing
  upstream, /// SAP failed or rejected the credentials of the adapter
  unavailable, /// SAP could not be reached
  timeout /// SAP did not answer in time
}
