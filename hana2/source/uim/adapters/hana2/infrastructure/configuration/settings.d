/// Settings: defaults, then the JSON file, then environment variables.
module uim.adapters.hana2.infrastructure.configuration.settings;

import vibe.data.json;

struct HttpSettings {
@optional:
  string[] bindAddresses = ["127.0.0.1", "::1"];
  ushort port = 8080;
  string tlsCertificate;
  string tlsKey;
}

struct DatabaseSettings {
@optional:
  string driver = "HDBODBC";
  string odbcLibrary = "libodbc.so.2";
  string host = "localhost";
  ushort port = 30_015;
  string user;
  string password;
  string databaseName;
  string schema;
  bool encrypt = true;
  bool validateCertificate = true;
  string connectionString; /// replaces all connection fields above
  string[] initStatements; /// run on each new connection
  uint poolSize = 8;
  uint connectTimeoutSeconds = 10;
  uint queryTimeoutSeconds = 60;
}

struct ApiSettings {
@optional:
  string apiKey;
  bool allowAnonymous;
  bool readOnly;
  bool rawSql = true;
  size_t defaultRows = 1000;
  size_t maxRows = 10_000;
}

struct Settings {
@optional:
  HttpSettings http;
  DatabaseSettings database;
  ApiSettings api;
}

@safe:

/// Reads `path` if it exists and applies the process environment.
Settings loadSettings(string path) {
  import std.file : exists, readText;
  import std.process : environment;

  auto json = path.exists ? path.readText : "{}";
  return parseSettings(json, name => environment.get(name));
}

Settings parseSettings(string json, scope string delegate(string) @safe env) {
  import std.array : split;
  import std.conv : to;

  auto s = deserializeJson!Settings(parseJsonString(json));

  void set(T)(string name, ref T target) {
    const value = env("HANA2_" ~ name);
    if (value is null) return;
    try {
      static if (is(T == string[])) target = value.split(",");
      else target = value.to!T;
    } catch (Exception)
      throw new Exception("Invalid value of HANA2_" ~ name); // never prints the value, it may be a secret
  }

  set("HTTP_BIND", s.http.bindAddresses);
  set("HTTP_PORT", s.http.port);
  set("TLS_CERTIFICATE", s.http.tlsCertificate);
  set("TLS_KEY", s.http.tlsKey);

  set("DRIVER", s.database.driver);
  set("ODBC_LIBRARY", s.database.odbcLibrary);
  set("HOST", s.database.host);
  set("PORT", s.database.port);
  set("USER", s.database.user);
  set("PASSWORD", s.database.password);
  set("DATABASE", s.database.databaseName);
  set("SCHEMA", s.database.schema);
  set("ENCRYPT", s.database.encrypt);
  set("VALIDATE_CERTIFICATE", s.database.validateCertificate);
  set("CONNECTION_STRING", s.database.connectionString);
  set("POOL_SIZE", s.database.poolSize);
  set("CONNECT_TIMEOUT", s.database.connectTimeoutSeconds);
  set("QUERY_TIMEOUT", s.database.queryTimeoutSeconds);

  set("API_KEY", s.api.apiKey);
  set("ALLOW_ANONYMOUS", s.api.allowAnonymous);
  set("READ_ONLY", s.api.readOnly);
  set("RAW_SQL", s.api.rawSql);
  set("DEFAULT_ROWS", s.api.defaultRows);
  set("MAX_ROWS", s.api.maxRows);

  validate(s);
  return s;
}

private void validate(in Settings s) {
  import std.exception : enforce;

  enforce(s.api.apiKey.length || s.api.allowAnonymous,
    "HANA2_API_KEY is not set. Set HANA2_ALLOW_ANONYMOUS=true to run without authentication.");
  enforce(s.database.user.length || s.database.connectionString.length,
    "HANA2_USER or HANA2_CONNECTION_STRING is required");
  enforce(s.database.poolSize > 0, "The pool size must be at least 1");
  enforce(s.api.defaultRows > 0 && s.api.maxRows > 0, "Row limits must be at least 1");
  enforce((s.http.tlsCertificate.length > 0) == (s.http.tlsKey.length > 0),
    "TLS needs both a certificate and a key");
}

unittest {
  import std.exception : assertThrown;

  auto env = ["HANA2_API_KEY": "k", "HANA2_USER": "U", "HANA2_PORT": "39015", "HANA2_READ_ONLY": "true"];
  string lookup(string n) @safe { return env.get(n, null); }

  auto s = parseSettings(`{"database": {"host": "db", "port": 1}}`, &lookup);
  assert(s.database.host == "db" && s.database.port == 39_015);
  assert(s.api.readOnly && s.api.rawSql && s.http.port == 8080);

  env["HANA2_PORT"] = "x";
  assertThrown(parseSettings("{}", &lookup));
  env.remove("HANA2_PORT");
  env.remove("HANA2_API_KEY");
  assertThrown(parseSettings("{}", &lookup));
}
