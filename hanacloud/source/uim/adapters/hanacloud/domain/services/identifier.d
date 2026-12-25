module uim.adapters.hanacloud.domain.services.identifier;

import uim.adapters.hanacloud.domain.exceptions.hanacloudexception;

/** Checks a value that becomes a path segment at SAP and returns it.
  Only letters, digits, `-` and `_` are allowed, so it cannot lead to another endpoint. */
string checkIdentifier(string value, string what) @safe {
  import std.algorithm.searching : all;
  import std.ascii : isAlphaNum;
  import std.utf : byCodeUnit;

  enforceRequest(value.length > 0 && value.length <= 128
      && value.byCodeUnit.all!(c => c.isAlphaNum || c == '-' || c == '_'),
    "Invalid " ~ what);
  return value;
}

unittest {
  import std.exception : assertThrown;

  assert(checkIdentifier("f2a41f04-3eb7-441b-875f-df9e3fe6d8c2", "id").length == 36);
  foreach (bad; ["", "..", "a/b", "a?b", "a%2Fb", "ä"])
    assertThrown!HanaCloudException(checkIdentifier(bad, "id"));
}
