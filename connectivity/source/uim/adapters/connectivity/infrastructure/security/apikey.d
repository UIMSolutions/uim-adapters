module uim.adapters.connectivity.infrastructure.security.apikey;

@safe pure nothrow @nogc:

/// Checks an `Authorization: Bearer <key>` header.
bool isAuthorized(string header, string apiKey) {
  enum prefix = "Bearer ";
  if (!apiKey.length || header.length <= prefix.length || header[0 .. prefix.length] != prefix)
    return false;
  return equalsConstantTime(header[prefix.length .. $], apiKey);
}

/// The run time does not depend on the position of the first difference.
private bool equalsConstantTime(string a, string b) {
  if (a.length != b.length) return false;
  uint difference;
  foreach (i; 0 .. a.length) difference |= a[i] ^ b[i];
  return difference == 0;
}

unittest {
  assert(isAuthorized("Bearer abc", "abc"));
  assert(!isAuthorized("Bearer abd", "abc"));
  assert(!isAuthorized("abc", "abc"));
  assert(!isAuthorized("Bearer ", ""));
  assert(!isAuthorized(null, "abc"));
}
