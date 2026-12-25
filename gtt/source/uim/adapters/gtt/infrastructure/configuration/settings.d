/// Settings: defaults, then the JSON file, then environment variables.
module uim.adapters.gtt.infrastructure.configuration.settings;

import std.exception : enforce;

import vibe.data.json;

struct HttpSettings {
@optional:
  string[] bindAddresses = ["127.0.0.1", "::1"];
  ushort port = 8082;
  string tlsCertificate;
  string tlsKey;
}

/// Address and credentials of one SAP API.
struct EndpointSettings {
@optional:
  string url;
  string name; /// only for the tenant: `<name>` in `com.<name>.gtt.app.<model>`
  string user; /// technical user, or client ID if there is a `tokenUrl`
  string passwordFile;
  @ignore string password; /// only from the environment or `passwordFile`
  string tokenUrl; /// empty: Basic authentication, otherwise OAuth 2.0 client credentials
}

struct ClientSettings {
@optional:
  string caFile; /// empty: use the certificates of the system
  uint connectTimeoutSeconds = 10;
  uint readTimeoutSeconds = 120;
  uint maxResponseMegabytes = 64;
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
  EndpointSettings tenant;
  EndpointSettings orderEvents;
  ClientSettings client;
  ApiSettings api;
}

@safe:

/// Reads `path` if it exists, applies the process environment and loads the password files.
Settings loadSettings(string path) {
  import std.file : exists, readText;
  import std.process : environment;
  import std.string : stripRight;

  auto json = path.exists ? path.readText : "{}";
  auto s = parseSettings(json, name => environment.get(name));
  void load(ref EndpointSettings e) {
    if (!e.password.length && e.passwordFile.length) e.password = e.passwordFile.readText.stripRight("\r\n");
  }
  load(s.tenant);
  load(s.orderEvents);
  return s;
}

Settings parseSettings(string json, scope string delegate(string) @safe env) {
  import std.array : split;
  import std.conv : to;

  auto s = deserializeJson!Settings(parseJsonString(json));

  void set(T)(string name, ref T target) {
    const value = env("GTT_" ~ name);
    if (value is null) return;
    try {
      static if (is(T == string[])) target = value.split(",");
      else target = value.to!T;
    } catch (Exception)
      throw new Exception("Invalid value of GTT_" ~ name); // never prints the value, it may be a secret
  }

  set("HTTP_BIND", s.http.bindAddresses);
  set("HTTP_PORT", s.http.port);
  set("TLS_CERTIFICATE", s.http.tlsCertificate);
  set("TLS_KEY", s.http.tlsKey);

  set("URL", s.tenant.url);
  set("TENANT", s.tenant.name);
  set("USER", s.tenant.user);
  set("PASSWORD", s.tenant.password);
  set("PASSWORD_FILE", s.tenant.passwordFile);
  set("TOKEN_URL", s.tenant.tokenUrl);

  set("EVENTS_URL", s.orderEvents.url);
  set("EVENTS_USER", s.orderEvents.user);
  set("EVENTS_PASSWORD", s.orderEvents.password);
  set("EVENTS_PASSWORD_FILE", s.orderEvents.passwordFile);
  set("EVENTS_TOKEN_URL", s.orderEvents.tokenUrl);

  set("CA_FILE", s.client.caFile);
  set("CONNECT_TIMEOUT", s.client.connectTimeoutSeconds);
  set("READ_TIMEOUT", s.client.readTimeoutSeconds);
  set("MAX_RESPONSE_MB", s.client.maxResponseMegabytes);

  set("API_KEY", s.api.apiKey);
  set("ALLOW_ANONYMOUS", s.api.allowAnonymous);
  set("READ_ONLY", s.api.readOnly);

  // SAP's own guides use both forms, with and without `/api`
  s.tenant.url = normalize(s.tenant.url, "GTT_URL");
  if (s.tenant.url.length > 4 && s.tenant.url[$ - 4 .. $] == "/api") s.tenant.url = s.tenant.url[0 .. $ - 4];
  s.tenant.tokenUrl = normalize(s.tenant.tokenUrl, "GTT_TOKEN_URL");
  s.orderEvents.url = normalize(s.orderEvents.url, "GTT_EVENTS_URL");
  s.orderEvents.tokenUrl = normalize(s.orderEvents.tokenUrl, "GTT_EVENTS_TOKEN_URL");
  check(s);
  return s;
}

private:

/// Adds `https://` if there is no scheme and refuses anything unencrypted.
string normalize(string address, string what) {
  import std.algorithm.searching : canFind, startsWith;
  import std.string : stripRight;

  if (!address.length) return address;
  if (!address.canFind("://")) address = "https://" ~ address;
  enforce(address.startsWith("https://"), what ~ " must be an https address");
  return address.stripRight("/");
}

void check(in Settings s) {
  enforce(s.api.apiKey.length || s.api.allowAnonymous,
    "GTT_API_KEY is not set. Set GTT_ALLOW_ANONYMOUS=true to run without authentication.");
  enforce(s.tenant.url.length || s.orderEvents.url.length, "No SAP address: set GTT_URL, GTT_EVENTS_URL or both");
  void checkEndpoint(in EndpointSettings e, string prefix) {
    enforce(!e.url.length || (e.user.length && (e.password.length || e.passwordFile.length)),
      prefix ~ "USER and " ~ prefix ~ "PASSWORD_FILE are required");
  }
  checkEndpoint(s.tenant, "GTT_");
  checkEndpoint(s.orderEvents, "GTT_EVENTS_");
  enforce(s.client.connectTimeoutSeconds > 0 && s.client.readTimeoutSeconds > 0, "Timeouts must be at least 1 second");
  enforce(s.client.maxResponseMegabytes > 0, "GTT_MAX_RESPONSE_MB must be at least 1");
  enforce((s.http.tlsCertificate.length > 0) == (s.http.tlsKey.length > 0), "TLS needs both a certificate and a key");
}

unittest {
  import std.exception : assertThrown;

  auto env = ["GTT_API_KEY": "k", "GTT_URL": "t.gtt-flp.example/api/", "GTT_USER": "u", "GTT_PASSWORD": "p"];
  string lookup(string n) @safe { return env.get(n, null); }

  auto s = parseSettings(`{"http": {"port": 1}, "tenant": {"name": "t1", "user": "x"}}`, &lookup);
  assert(s.tenant.url == "https://t.gtt-flp.example" && s.tenant.user == "u" && s.tenant.name == "t1");
  assert(s.http.port == 1 && !s.api.readOnly && s.client.maxResponseMegabytes == 64);

  void fails(string name, string value) {
    const old = env.get(name, null);
    env[name] = value;
    assertThrown(parseSettings("{}", &lookup), name);
    if (old is null) env.remove(name);
    else env[name] = old;
  }
  fails("GTT_URL", "http://t.example");
  fails("GTT_URL", "");
  fails("GTT_PASSWORD", "");
  fails("GTT_HTTP_PORT", "x");
  fails("GTT_API_KEY", "");
  fails("GTT_EVENTS_URL", "https://e.example"); // without credentials
}
