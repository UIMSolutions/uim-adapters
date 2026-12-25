/// Settings: defaults, then the JSON file, then environment variables.
module uim.adapters.connectivity.infrastructure.configuration.settings;

import vibe.data.json;

struct HttpSettings {
@optional:
  string[] bindAddresses = ["127.0.0.1", "::1"];
  ushort port = 8083;
  string tlsCertificate;
  string tlsKey;
}

struct SapSettings {
@optional:
  string keyFile; /// service key; empty: `VCAP_SERVICES`
  string instance; /// name of the service instance if `VCAP_SERVICES` contains several
  @ignore string key; /// the key itself, only from the environment
  @ignore string vcapServices;
  string caFile; /// empty: use the certificates of the system
  uint connectTimeoutSeconds = 10;
  uint readTimeoutSeconds = 60;
}

struct ApiSettings {
@optional:
  string apiKey;
  bool allowAnonymous;
  bool readOnly;
}

struct Settings {
@optional:
  HttpSettings http;
  SapSettings sap;
  ApiSettings api;
}

@safe:

/// Reads `path` if it exists, applies the process environment and loads the key file.
Settings loadSettings(string path) {
  import std.file : exists, readText;
  import std.process : environment;

  auto json = path.exists ? path.readText : "{}";
  auto s = parseSettings(json, name => environment.get(name));
  if (!s.sap.key.length && s.sap.keyFile.length) s.sap.key = s.sap.keyFile.readText;
  return s;
}

Settings parseSettings(string json, scope string delegate(string) @safe env) {
  import std.array : split;
  import std.conv : to;

  auto s = deserializeJson!Settings(parseJsonString(json));

  void set(T)(string name, ref T target) {
    const value = env(name);
    if (value is null) return;
    try {
      static if (is(T == string[])) target = value.split(",");
      else target = value.to!T;
    } catch (Exception)
      throw new Exception("Invalid value of " ~ name); // never prints the value, it may be a secret
  }

  set("DESTINATION_HTTP_BIND", s.http.bindAddresses);
  set("PORT", s.http.port); // Cloud Foundry
  set("DESTINATION_HTTP_PORT", s.http.port);
  set("DESTINATION_TLS_CERTIFICATE", s.http.tlsCertificate);
  set("DESTINATION_TLS_KEY", s.http.tlsKey);

  set("DESTINATION_KEY", s.sap.key);
  set("DESTINATION_KEY_FILE", s.sap.keyFile);
  set("DESTINATION_INSTANCE", s.sap.instance);
  set("VCAP_SERVICES", s.sap.vcapServices);
  set("DESTINATION_CA_FILE", s.sap.caFile);
  set("DESTINATION_CONNECT_TIMEOUT", s.sap.connectTimeoutSeconds);
  set("DESTINATION_READ_TIMEOUT", s.sap.readTimeoutSeconds);

  set("DESTINATION_API_KEY", s.api.apiKey);
  set("DESTINATION_ALLOW_ANONYMOUS", s.api.allowAnonymous);
  set("DESTINATION_READ_ONLY", s.api.readOnly);

  validate(s);
  return s;
}

private void validate(in Settings s) {
  import std.exception : enforce;

  enforce(s.api.apiKey.length || s.api.allowAnonymous,
    "DESTINATION_API_KEY is not set. Set DESTINATION_ALLOW_ANONYMOUS=true to run without authentication.");
  enforce(s.sap.key.length || s.sap.keyFile.length || s.sap.vcapServices.length,
    "No credentials: set DESTINATION_KEY_FILE or bind the Destination service");
  enforce(s.sap.connectTimeoutSeconds > 0 && s.sap.readTimeoutSeconds > 0, "Timeouts must be at least 1 second");
  enforce((s.http.tlsCertificate.length > 0) == (s.http.tlsKey.length > 0),
    "TLS needs both a certificate and a key");
}

unittest {
  import std.exception : assertThrown;

  auto env = ["DESTINATION_API_KEY": "k", "VCAP_SERVICES": "{}", "PORT": "9000"];
  string lookup(string n) @safe { return env.get(n, null); }

  auto s = parseSettings(`{"http": {"port": 1}, "sap": {"instance": "i"}}`, &lookup);
  assert(s.http.port == 9000 && s.sap.instance == "i" && s.sap.vcapServices == "{}" && !s.api.readOnly);

  env["DESTINATION_HTTP_PORT"] = "x";
  assertThrown(parseSettings("{}", &lookup));
  env.remove("DESTINATION_HTTP_PORT");
  env.remove("VCAP_SERVICES");
  assertThrown(parseSettings("{}", &lookup));
  env["DESTINATION_KEY_FILE"] = "f";
  parseSettings("{}", &lookup);
  env.remove("DESTINATION_API_KEY");
  assertThrown(parseSettings("{}", &lookup));
}
