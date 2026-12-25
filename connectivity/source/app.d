module app;

import std.functional : toDelegate;
import std.process : environment;

import vibe.core.core : runApplication;
import vibe.core.log : logError, logInfo;
import vibe.http.server;
import vibe.stream.tls : createTLSContext, TLSContextKind;

import uim.adapters.connectivity;

int main() {
  try return serve(loadSettings(environment.get("DESTINATION_CONFIG", "config/default.json")));
  catch (Exception e) {
    logError("Cannot start: %s", e.msg);
    return 1;
  }
}

private int serve(Settings settings) {
  auto http = new HTTPServerSettings;
  http.port = settings.http.port;
  http.bindAddresses = settings.http.bindAddresses;
  http.errorPageHandler = toDelegate(&writeErrorPage);
  if (settings.http.tlsCertificate.length) {
    http.tlsContext = createTLSContext(TLSContextKind.server);
    http.tlsContext.useCertificateChainFile(settings.http.tlsCertificate);
    http.tlsContext.usePrivateKeyFile(settings.http.tlsKey);
  }

  ServiceFactory services = subscriber => createService(settings, subscriber);
  auto listener = listenHTTP(http, createRouter(services, settings.api.apiKey));
  scope (exit) listener.stopListening();
  logInfo("Destination adapter is ready, API under /api/v1/%s", settings.api.readOnly ? " (read-only)" : "");
  return runApplication();
}
