module app;

import std.functional : toDelegate;
import std.process : environment;

import vibe.core.core : runApplication;
import vibe.core.log : logError, logInfo;
import vibe.http.server;
import vibe.stream.tls : createTLSContext, TLSContextKind;

import uim.adapters.hana2;

int main() {
  try return serve(loadSettings(environment.get("HANA2_CONFIG", "config/default.json")));
  catch (Exception e) {
    logError("Cannot start: %s", e.msg);
    return 1;
  }
}

private int serve(Settings settings) {
  const db = settings.database;
  HanaEndpoint endpoint = {
    driver: db.driver, host: db.host, port: db.port, user: db.user, password: db.password,
    databaseName: db.databaseName, schema: db.schema, encrypt: db.encrypt,
    validateCertificate: db.validateCertificate
  };
  OdbcOptions options = {
    connectionString: db.connectionString.length
      ? db.connectionString : buildConnectionString(endpoint),
    initStatements: db.initStatements.idup,
    connectTimeoutSeconds: db.connectTimeoutSeconds,
    queryTimeoutSeconds: db.queryTimeoutSeconds
  };
  auto gateway = new OdbcGateway(db.odbcLibrary, options, db.poolSize);
  scope (exit) gateway.close();

  const api = settings.api;
  auto service = new Hana2Service(gateway,
    ServiceLimits(api.defaultRows, api.maxRows, api.readOnly, api.rawSql));

  auto http = new HTTPServerSettings;
  http.port = settings.http.port;
  http.bindAddresses = settings.http.bindAddresses;
  http.errorPageHandler = toDelegate(&writeErrorPage);
  if (settings.http.tlsCertificate.length) {
    http.tlsContext = createTLSContext(TLSContextKind.server);
    http.tlsContext.useCertificateChainFile(settings.http.tlsCertificate);
    http.tlsContext.usePrivateKeyFile(settings.http.tlsKey);
  }

  auto listener = listenHTTP(http, createRouter(service, api.apiKey));
  scope (exit) listener.stopListening();
  logInfo("HANA 2 REST adapter is ready, API under /api/v1/");
  return runApplication();
}
