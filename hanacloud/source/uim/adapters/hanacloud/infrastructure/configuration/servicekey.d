/// Reads the service keys (service bindings) that SAP BTP creates.
module uim.adapters.hanacloud.infrastructure.configuration.servicekey;

import std.exception : enforce;

import vibe.data.json;

/// Address and credentials of one SAP API.
struct CloudCredentials {
  string baseUrl;
  string tokenUrl; /// complete address of the token endpoint
  string clientId;
  string clientSecret;
}

@safe:

/** Key of the plan `admin-api-access` (`baseurl`, `uaa`).
  A key of a single database (`host`, `uaa`) works too, but only for that instance. */
CloudCredentials parseAdminKey(string text) {
  auto key = parseKey(text, "admin");
  auto uaa = key["uaa"];
  enforce(uaa.type == Json.Type.object, "The admin key has no 'uaa' section");

  string base = key["baseurl"].opt!string;
  if (!base.length) base = gatewayOfHost(key["host"].opt!string);
  return credentials("admin", base, uaa);
}

/// Key of the service `service-manager` (`sm_url`, `url`, `clientid`, `clientsecret`).
CloudCredentials parseServiceManagerKey(string text) {
  auto key = parseKey(text, "Service Manager");
  return credentials("Service Manager", key["sm_url"].opt!string, key);
}

private:

Json parseKey(string text, string what) {
  Json key;
  try key = parseJsonString(text);
  catch (Exception) enforce(false, "The " ~ what ~ " key is not valid JSON"); // the text is secret
  enforce(key.type == Json.Type.object, "The " ~ what ~ " key is not a JSON object");
  // btp CLI and cf CLI put the key into an envelope
  if (key["credentials"].type == Json.Type.object) return key["credentials"];
  return key;
}

CloudCredentials credentials(string what, string base, Json uaa) {
  const id = uaa["clientid"].opt!string, secret = uaa["clientsecret"].opt!string;
  enforce(base.length, "The " ~ what ~ " key has no address");
  enforce(id.length && secret.length,
    "The " ~ what ~ " key has no 'clientid' or 'clientsecret' (X.509 keys are not supported)");
  return CloudCredentials(toBaseUrl(base, what), toBaseUrl(uaa["url"].opt!string, what) ~ "/oauth/token",
    id, secret);
}

/// `<instance>.hana.<landscape>` becomes `api.gateway.orchestration.<landscape>`.
string gatewayOfHost(string host) {
  import std.algorithm.searching : findSplitAfter;

  auto split = host.findSplitAfter(".hana.");
  return split ? "api.gateway.orchestration." ~ split[1] : null;
}

/// Adds `https://` if there is no scheme and refuses anything unencrypted.
string toBaseUrl(string address, string what) {
  import std.algorithm.searching : canFind, startsWith;
  import std.string : stripRight;

  enforce(address.length, "The " ~ what ~ " key has no address");
  if (!address.canFind("://")) address = "https://" ~ address;
  enforce(address.startsWith("https://"), "The " ~ what ~ " key has an address without https");
  return address.stripRight("/");
}

unittest {
  import std.exception : assertThrown;

  enum uaa = `"uaa": {"url": "https://s.authentication.eu10.hana.ondemand.com", "clientid": "c", "clientsecret": "s"}`;
  auto c = parseAdminKey(`{"baseurl": "api.gateway.orchestration.prod-eu10.hanacloud.ondemand.com", ` ~ uaa ~ `}`);
  assert(c.baseUrl == "https://api.gateway.orchestration.prod-eu10.hanacloud.ondemand.com");
  assert(c.tokenUrl == "https://s.authentication.eu10.hana.ondemand.com/oauth/token");

  c = parseAdminKey(`{"host": "f2a4.hana.prod-us30.hanacloud.ondemand.com", ` ~ uaa ~ `}`);
  assert(c.baseUrl == "https://api.gateway.orchestration.prod-us30.hanacloud.ondemand.com");

  c = parseServiceManagerKey(
    `{"credentials": {"sm_url": "https://sm/", "url": "https://u", "clientid": "c", "clientsecret": "s"}}`);
  assert(c.baseUrl == "https://sm" && c.tokenUrl == "https://u/oauth/token" && c.clientSecret == "s");

  assertThrown(parseAdminKey("{"));
  assertThrown(parseAdminKey(`{"host": "x", ` ~ uaa ~ `}`));
  assertThrown(parseServiceManagerKey(`{"sm_url": "http://sm", "url": "https://u", "clientid": "c", "clientsecret": "s"}`));
  assertThrown(parseServiceManagerKey(`{"sm_url": "https://sm", "url": "https://u", "clientid": "c"}`));
}
