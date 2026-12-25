module app;

import std.exception : enforce;
import std.functional : toDelegate;
import std.process : environment;

import core.time : seconds;

import vibe.core.core : runApplication;
import vibe.core.log : logError, logInfo;
import vibe.http.server;
import vibe.stream.tls : createTLSContext, TLSContextKind;

import uim.adapters.hanacloud;

int main() {
  try return serve(loadSettings(environment.get("HANACLOUD_CONFIG", "config/default.json")));
  catch (Exception e) {
    logError("Cannot start: %s", e.msg);
    return 1;
  }
}

private int serve(Settings settings) {
  const cloud = settings.cloud;
  const caFile = cloud.caFile.length ? cloud.caFile : systemCaFile();
  ICloudApi connect(CloudCredentials credentials) {
    return new HttpCloudApi(credentials, caFile,
      cloud.connectTimeoutSeconds.seconds, cloud.readTimeoutSeconds.seconds);
  }

  auto admin = cloud.adminKey.length ? connect(parseAdminKey(cloud.adminKey)) : null;
  auto manager = cloud.serviceManagerKey.length
    ? connect(parseServiceManagerKey(cloud.serviceManagerKey)) : null;
  auto service = new HanaCloudService(admin, manager, settings.api.readOnly);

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
  logInfo("HANA Cloud REST adapter is ready, API under /api/v1/ (admin API: %s, Service Manager: %s)",
    admin ? "on" : "off", manager ? "on" : "off");
  return runApplication();
}

/// Certificate authorities of Debian/Ubuntu/Alpine, Fedora/RHEL and SUSE.
private string systemCaFile() {
  import std.file : exists;

  foreach (path; ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem"])
    if (path.exists) return path;
  enforce(false, "No certificate authorities found, set HANACLOUD_CA_FILE");
  assert(false);
}
