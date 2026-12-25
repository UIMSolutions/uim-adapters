module uim.adapters.hana2.domain.exceptions.hana2exception;

import uim.adapters.hana2.domain.enumerations.errorkind;

/// Error raised by the adapter. `sqlState` and `nativeCode` are set if the database reported it.
class Hana2Exception : Exception {
  ErrorKind kind;
  string sqlState;
  int nativeCode;

  this(ErrorKind kind, string message, string sqlState = null, int nativeCode = 0,
    string file = __FILE__, size_t line = __LINE__) @safe pure nothrow {
    super(message, file, line);
    this.kind = kind;
    this.sqlState = sqlState;
    this.nativeCode = nativeCode;
  }
}

/// Throws a `badRequest` error unless the condition holds.
void enforceRequest(bool condition, lazy string message,
  string file = __FILE__, size_t line = __LINE__) @safe {
  if (!condition)
    throw new Hana2Exception(ErrorKind.badRequest, message, null, 0, file, line);
}
