module uim.adapters.hana2.domain.enumerations.errorkind;

/// Technology neutral classification of failures.
enum ErrorKind {
  badRequest, /// invalid SQL, value or parameter
  forbidden, /// missing privilege or disabled function
  notFound, /// schema, table or procedure does not exist
  conflict, /// constraint violation, deadlock, lock timeout
  unavailable, /// database unreachable or pool exhausted
  timeout, /// statement exceeded its time limit
  internal /// everything else
}
