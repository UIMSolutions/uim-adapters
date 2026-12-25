module uim.adapters.hanacloud.domain.exceptions.hanacloudexception;

import uim.adapters.hanacloud.domain.enumerations.errorkind;

/// Error raised by the adapter. `upstreamStatus` is set if SAP answered with an error.
class HanaCloudException : Exception {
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
    throw new HanaCloudException(ErrorKind.badRequest, message, 0, null, file, line);
}
