/// Builds the `$filter` expressions of the Destination service.
module uim.adapters.connectivity.domain.services.filter;

import std.algorithm.iteration : map;
import std.algorithm.searching : canFind;
import std.array : join, replace;
import std.conv : to;

import vibe.textfilter.urlencode : urlEncode;

import uim.adapters.connectivity.domain.exceptions.destinationexception;

@safe:

/// Matches any of the names. For destinations and certificates.
string nameIn(const string[] names) {
  enforceRequest(names.length > 0, "At least one name is required");
  return "Name in (" ~ names.map!(n => "'" ~ urlEncode(n) ~ "'").join(", ") ~ ")";
}

/// Only for destinations.
string nameStartsWith(string prefix) {
  return "startswith(Name, '" ~ prefix.replace("'", "''") ~ "')";
}

/// Only for destinations.
string nameEndsWith(string suffix) {
  return "endswith(Name, '" ~ suffix.replace("'", "''") ~ "')";
}

/// Created or changed within the last 1 to 1440 minutes. Only for destinations.
string modifiedWithin(uint minutes) {
  enforceRequest(minutes >= 1 && minutes <= 1440, "The time must be between 1 and 1440 minutes");
  return "modifiedwithin('" ~ minutes.to!string ~ "', 'minutes')";
}

/// Has a label with all of the values. For all kinds.
string hasLabel(string key, const string[] values...) {
  enforceRequest(key.length && values.length, "A label needs a key and at least one value");
  // SAP does not document how to escape quotes here
  enforceRequest(!key.canFind('\'') && !values.canFind!(v => v.canFind('\'')), "Labels in filters cannot contain '");
  return "Label['" ~ key ~ "'] HAS (" ~ values.map!(v => "'" ~ v ~ "'").join(", ") ~ ")";
}

/// The expected texts are the examples of SAP.
unittest {
  import std.exception : assertThrown;

  assert(nameIn(["our team's app.pem", "workflow (new).pem"])
      == "Name in ('our%20team%27s%20app.pem', 'workflow%20%28new%29.pem')");
  assert(nameStartsWith("SAP_John's") == "startswith(Name, 'SAP_John''s')");
  assert(nameEndsWith("John's_destination") == "endswith(Name, 'John''s_destination')");
  assert(modifiedWithin(30) == "modifiedwithin('30', 'minutes')");
  assert(hasLabel("token-type", "xsuaa", "ias") == "Label['token-type'] HAS ('xsuaa', 'ias')");
  assertThrown!DestinationException(modifiedWithin(1441));
  assertThrown!DestinationException(nameIn(null));
  assertThrown!DestinationException(hasLabel("a", "b'c"));
}
