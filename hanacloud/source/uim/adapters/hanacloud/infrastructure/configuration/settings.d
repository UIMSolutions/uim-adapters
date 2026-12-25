/// Settings: defaults, then the JSON file, then environment variables.
module uim.adapters.hanacloud.infrastructure.configuration.settings;

import vibe.data.json;

struct HttpSettings {
@optional:
  string[] bindAddresses = ["127.0.0.1", "::1"];
  ushort port = 8081;
  string tlsCertificate;
  string tlsKey;
}

struct CloudSettings {
@optional:
  string adminKeyFile;
  string serviceManagerKeyFile;
  @ignore string adminKey; /// the key itself, only from the environment
  @ignore string serviceManagerKey;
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
  CloudSettings cloud;
  ApiSettings api;
}

@safe:

/// Reads `path` if it exists, applies the process environment and loads the key files.
Settings loadSettings(string path) {
  import std.file : exists, readText;
  import std.process : environment;

  auto json = path.exists ? path.readText : "{}";
  auto s = parseSettings(json, name => environment.get(name));
  if (!s.cloud.adminKey.length && s.cloud.adminKeyFile.length)
    s.cloud.adminKey = s.cloud.adminKeyFile.readText;
  if (!s.cloud.serviceManagerKey.length && s.cloud.serviceManagerKeyFile.length)
    s.cloud.serviceManagerKey = s.cloud.serviceManagerKeyFile.readText;
  return s;
}

Settings parseSettings(string json, scope string delegate(string) @safe env) {
  import std.array : split;
  import std.conv : to;

  auto s = deserializeJson!Settings(parseJsonString(json));

  void set(T)(string name, ref T target) {
    const value = env("HANACLOUD_" ~ name);
    if (value is null) return;
    try {
      static if (is(T == string[])) target = value.split(",");
      else target = value.to!T;
    } catch (Exception)
      throw new Exception("Invalid value of HANACLOUD_" ~ name); // never prints the value, it may be a secret
  }

  set("HTTP_BIND", s.http.bindAddresses);
  set("HTTP_PORT", s.http.port);
  set("TLS_CERTIFICATE", s.http.tlsCertificate);
  set("TLS_KEY", s.http.tlsKey);

  set("ADMIN_KEY", s.cloud.adminKey);
  set("ADMIN_KEY_FILE", s.cloud.adminKeyFile);
  set("SM_KEY", s.cloud.serviceManagerKey);
  set("SM_KEY_FILE", s.cloud.serviceManagerKeyFile);
  set("CA_FILE", s.cloud.caFile);
  set("CONNECT_TIMEOUT", s.cloud.connectTimeoutSeconds);
  set("READ_TIMEOUT", s.cloud.readTimeoutSeconds);

  set("API_KEY", s.api.apiKey);
  set("ALLOW_ANONYMOUS", s.api.allowAnonymous);
  set("READ_ONLY", s.api.readOnly);

  validate(s);
  return s;
}

private void validate(in Settings s) {
  import std.exception : enforce;

  enforce(s.api.apiKey.length || s.api.allowAnonymous,
    "HANACLOUD_API_KEY is not set. Set HANACLOUD_ALLOW_ANONYMOUS=true to run without authentication.");
  enforce(s.cloud.adminKey.length || s.cloud.adminKeyFile.length
      || s.cloud.serviceManagerKey.length || s.cloud.serviceManagerKeyFile.length,
    "No service key: set HANACLOUD_ADMIN_KEY_FILE, HANACLOUD_SM_KEY_FILE or both");
  enforce(s.cloud.connectTimeoutSeconds > 0 && s.cloud.readTimeoutSeconds > 0,
    "Timeouts must be at least 1 second");
  enforce((s.http.tlsCertificate.length > 0) == (s.http.tlsKey.length > 0),
    "TLS needs both a certificate and a key");
}

unittest {
  import std.exception : assertThrown;

  auto env = ["HANACLOUD_API_KEY": "k", "HANACLOUD_SM_KEY": "{}", "HANACLOUD_HTTP_PORT": "9000"];
  string lookup(string n) @safe { return env.get(n, null); }

  auto s = parseSettings(`{"http": {"port": 1}, "cloud": {"adminKeyFile": "a.json"}}`, &lookup);
  assert(s.http.port == 9000 && s.cloud.adminKeyFile == "a.json" && s.cloud.serviceManagerKey == "{}");
  assert(!s.api.readOnly && s.cloud.readTimeoutSeconds == 60);

  env.remove("HANACLOUD_SM_KEY");
  assertThrown(parseSettings("{}", &lookup));
  env["HANACLOUD_SM_KEY"] = "{}";
  env["HANACLOUD_HTTP_PORT"] = "x";
  assertThrown(parseSettings("{}", &lookup));
  env.remove("HANACLOUD_HTTP_PORT");
  env.remove("HANACLOUD_API_KEY");
  assertThrown(parseSettings("{}", &lookup));
}
