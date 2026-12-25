/// Reads the credentials that SAP BTP creates: service key, service binding or `VCAP_SERVICES`.
module uim.adapters.connectivity.infrastructure.configuration.binding;

import std.algorithm.searching : endsWith, findSplit, startsWith;
import std.exception : enforce;
import std.string : stripRight;

import vibe.data.json;

import uim.adapters.connectivity.domain.exceptions.destinationexception;
import uim.adapters.connectivity.domain.services.checks : isSubdomain;

/// Address and credentials of one service instance. Has either a client secret or a certificate.
struct Credentials {
  string baseUrl; /// with `/destination-configuration`
  string authUrl; /// token service (XSUAA), without path
  string clientId;
  string clientSecret;
  string certificate; /// PEM
  string privateKey; /// PEM

@safe:

  bool usesCertificate() const { return certificate.length > 0; }

  /** The same service instance on behalf of a subscriber. The token then comes from
    `https://<subdomain>.authentication.<region>`. */
  Credentials forTenant(string subdomain) const {
    enforceRequest(isSubdomain(subdomain), "Invalid subdomain of the subscriber");
    auto parts = authUrl.findSplit(".authentication.");
    enforce(parts && parts[0].startsWith("https://"),
      "The token service does not support subscribers: " ~ authUrl);
    Credentials result = this;
    result.authUrl = "https://" ~ subdomain ~ parts[1] ~ parts[2];
    return result;
  }
}

@safe:

/// Service key or service binding of the Destination service, with or without the envelope `credentials`.
Credentials parseBinding(string text) {
  auto key = parseSecret(text, "service key");
  if (key["credentials"].type == Json.Type.object) key = key["credentials"];
  return toCredentials(key);
}

/// `VCAP_SERVICES` of Cloud Foundry. `instance` is only needed if several instances are bound.
Credentials parseVcapServices(string text, string instance = null) {
  auto bindings = parseSecret(text, "value of VCAP_SERVICES")["destination"];
  enforce(bindings.type == Json.Type.array && bindings.length > 0,
    "No instance of the Destination service is bound");
  enforce(instance.length || bindings.length == 1,
    "Several instances of the Destination service are bound, choose one by its name");
  foreach (binding; bindings.get!(Json[]))
    if (!instance.length || binding["name"].opt!string == instance) return toCredentials(binding["credentials"]);
  throw new Exception("No instance of the Destination service with the name '" ~ instance ~ "' is bound");
}

private:

Json parseSecret(string text, string what) {
  Json json;
  try json = parseJsonString(text);
  catch (Exception) enforce(false, "The " ~ what ~ " is not valid JSON"); // the text is secret
  enforce(json.type == Json.Type.object, "The " ~ what ~ " is not a JSON object");
  return json;
}

Credentials toCredentials(Json key) {
  enum root = "/destination-configuration";
  enforce(key.type == Json.Type.object, "The service key is not a JSON object");
  string text(string field) @safe { return key[field].opt!string; }

  Credentials c;
  c.clientId = text("clientid");
  c.clientSecret = text("clientsecret");
  if (!c.clientSecret.length) {
    c.certificate = text("certificate");
    c.privateKey = text("key");
  }
  enforce(c.clientId.length && (c.clientSecret.length || (c.certificate.length && c.privateKey.length)),
    "The service key needs 'clientid' and either 'clientsecret' or 'certificate' and 'key'");
  c.baseUrl = checkUrl(text("uri"), "uri");
  if (!c.baseUrl.endsWith(root)) c.baseUrl ~= root;
  c.authUrl = c.usesCertificate ? checkUrl(text("certurl"), "certurl") : checkUrl(text("url"), "url");
  return c;
}

string checkUrl(string address, string field) {
  enforce(address.startsWith("https://"), "'" ~ field ~ "' of the service key is missing or not an https address");
  return address.stripRight("/");
}

unittest {
  import std.exception : assertThrown;

  enum uri = `"uri": "https://destination-configuration.cfapps.eu10.hana.ondemand.com"`;
  enum secret = `{` ~ uri ~ `, "url": "https://prov.authentication.eu10.hana.ondemand.com", "clientid": "c", "clientsecret": "s"}`;
  auto c = parseBinding(secret);
  assert(c.baseUrl == "https://destination-configuration.cfapps.eu10.hana.ondemand.com/destination-configuration");
  assert(!c.usesCertificate && parseBinding(`{"credentials": ` ~ secret ~ `}`) == c);

  // subscribers
  assert(c.forTenant("sub").authUrl == "https://sub.authentication.eu10.hana.ondemand.com");
  foreach (bad; ["", "evil.example/", "evil.example#", "a@evil"])
    assertThrown!DestinationException(c.forTenant(bad));

  // X.509
  c = parseBinding(`{` ~ uri ~ `, "url": "https://prov.authentication.eu10.hana.ondemand.com",
    "certurl": "https://prov.authentication.cert.eu10.hana.ondemand.com", "clientid": "c", "certificate": "C", "key": "K"}`);
  assert(c.usesCertificate && c.authUrl == "https://prov.authentication.cert.eu10.hana.ondemand.com");
  assert(c.forTenant("sub").authUrl == "https://sub.authentication.cert.eu10.hana.ondemand.com");

  // Cloud Foundry
  enum one = `{"destination": [{"name": "a", "credentials": ` ~ secret ~ `}]}`;
  assert(parseVcapServices(one).clientId == "c");
  assertThrown(parseVcapServices(one, "b"));
  assertThrown(parseVcapServices(`{}`));
  enum two = `{"destination": [{"name": "a", "credentials": {}}, {"name": "b", "credentials": ` ~ secret ~ `}]}`;
  assertThrown(parseVcapServices(two));
  assert(parseVcapServices(two, "b").clientSecret == "s");

  assertThrown(parseBinding("{"));
  assertThrown(parseBinding(`{` ~ uri ~ `, "url": "http://insecure", "clientid": "c", "clientsecret": "s"}`));
  assertThrown(parseBinding(`{` ~ uri ~ `, "url": "https://u", "clientid": "c"}`));
}
