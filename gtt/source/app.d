module app;

import std.functional : toDelegate;
import std.process : environment;

import core.time : seconds;

import vibe.core.core : runApplication;
import vibe.core.log : logError, logInfo;
import vibe.http.server;
import vibe.stream.tls : createTLSContext, TLSContextKind;

import uim.adapters.gtt;

int main() {
  try return serve(loadSettings(environment.get("GTT_CONFIG", "config/default.json")));
  catch (Exception e) {
    logError("Cannot start: %s", e.msg);
    return 1;
  }
}

private int serve(Settings settings) {
  auto service = createService(settings);

  auto http = new HTTPServerSettings;
  http.port = settings.http.port;
  http.bindAddresses = settings.http.bindAddresses;
  http.errorPageHandler = toDelegate(&writeErrorPage);
  if (settings.http.tlsCertificate.length) {
    http.tlsContext = createTLSContext(TLSContextKind.server);
    http.tlsContext.useCertificateChainFile(settings.http.tlsCertificate);
    http.tlsContext.usePrivateKeyFile(settings.http.tlsKey);
  }

  auto listener = listenHTTP(http, createRouter(service, settings.api.apiKey));
  scope (exit) listener.stopListening();
  logInfo("Global Track and Trace adapter is ready, API under /api/v1/ (tenant: %s, order events: %s)",
    settings.tenant.url.length ? "on" : "off", settings.orderEvents.url.length ? "on" : "off");
  return runApplication();
}
