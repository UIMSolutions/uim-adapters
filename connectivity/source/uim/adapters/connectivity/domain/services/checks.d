module uim.adapters.connectivity.domain.services.checks;

import std.algorithm.searching : all, any;
import std.ascii : isAlphaNum, isControl;
import std.utf : byCodeUnit;

import uim.adapters.connectivity.domain.exceptions.destinationexception;

@safe:

/// Checks a name that becomes a path segment at SAP and returns it.
string checkName(string value) {
  enforceRequest(value.length > 0 && value.length <= 255 && value != "." && value != ".."
      && !value.byCodeUnit.any!(c => c.isControl || c == '/' || c == '\\'),
    "Invalid or missing name");
  return value;
}

/// Checks a value that becomes an HTTP header, so that it cannot add further headers.
string checkHeader(string value, string what) {
  enforceRequest(!value.byCodeUnit.any!(c => c.isControl), "Invalid characters in '" ~ what ~ "'");
  return value;
}

/// Whether the value can be the first label of a host name.
bool isSubdomain(string value) {
  return value.length > 0 && value.length <= 63 && value[0] != '-' && value[$ - 1] != '-'
    && value.byCodeUnit.all!(c => c.isAlphaNum || c == '-');
}

unittest {
  import std.exception : assertThrown;

  assert(checkName("workflow (new).pem").length);
  foreach (bad; ["", ".", "..", "a/b", "a\\b", "a\nb"])
    assertThrown!DestinationException(checkName(bad));
  assertThrown!DestinationException(checkHeader("a\r\nX-Evil: 1", "x"));
  assert(isSubdomain("my-tenant1"));
  foreach (bad; ["", "-a", "a.b", "a/b", "evil.example#", "a@b"]) assert(!isSubdomain(bad));
}
