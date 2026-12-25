module uim.adapters.gtt.domain.exceptions.gttexception;

import uim.adapters.gtt.domain.enumerations.errorkind;

/// Error raised by the adapter. `upstreamStatus` is set if SAP answered with an error.
class GttException : Exception {
  ErrorKind kind;
  int upstreamStatus;
  string retryAfter; /// value of the `Retry-After` header, if any

  this(ErrorKind kind, string message, int upstreamStatus = 0, string retryAfter = null,
    string file = __FILE__, size_t line = __LINE__) @safe pure nothrow {
    super(message, file, line);
    this.kind = kind;
    this.upstreamStatus = upstreamStatus;
    this.retryAfter = retryAfter;
  }
}

/// Throws a `badRequest` error unless the condition holds.
void enforceRequest(bool condition, lazy string message,
  string file = __FILE__, size_t line = __LINE__) @safe {
  if (!condition)
    throw new GttException(ErrorKind.badRequest, message, 0, null, file, line);
}
