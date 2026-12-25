module uim.adapters.hana2.persistence.mappers.errormapper;

import uim.adapters.hana2.domain.enumerations.errorkind;

/// Classifies a database error by its HANA error code and its SQLSTATE.
ErrorKind classifyError(string sqlState, int nativeCode) @safe pure nothrow {
  switch (nativeCode) {
    case 10, 414, 416: // authentication failed, password change required, user locked
    case -10_709, -10_807, -10_108: // connect failed, connection down, reconnect failed
      return ErrorKind.unavailable;
    case 258: return ErrorKind.forbidden;
    case 259, 362: return ErrorKind.notFound; // table, schema
    case 130, 131, 133, 138, 144, 146: // rollback by integrity, lock timeout, deadlock, ...
    case 301, 461, 462: // unique and foreign key violations
      return ErrorKind.conflict;
    default:
  }
  if (sqlState.length == 5) {
    switch (sqlState[0 .. 2]) {
      case "08", "28", "IM": return ErrorKind.unavailable;
      case "23", "40": return ErrorKind.conflict;
      case "07", "21", "22", "42": return ErrorKind.badRequest;
      default:
    }
    if (sqlState == "HYT00" || sqlState == "HYT01") return ErrorKind.timeout;
  }
  // HANA reports SQL processing errors in this range, often with the state HY000.
  if (nativeCode >= 256 && nativeCode < 512) return ErrorKind.badRequest;
  return ErrorKind.internal;
}

unittest {
  assert(classifyError("23000", 301) == ErrorKind.conflict);
  assert(classifyError("HY000", 257) == ErrorKind.badRequest);
  assert(classifyError("08S01", 0) == ErrorKind.unavailable);
  assert(classifyError("HY000", 0) == ErrorKind.internal);
}
