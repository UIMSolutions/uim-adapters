/// Connects the parts; also the entry point for projects that use the adapter without its server.
module uim.adapters.gtt.infrastructure.factory;

import core.time : seconds;

import uim.adapters.gtt.application.services.gttservice;
import uim.adapters.gtt.infrastructure.configuration.settings;
import uim.adapters.gtt.infrastructure.gateways.httpgttgateway;
import uim.adapters.gtt.ports.gateways.gttgateway;
import uim.adapters.gtt.ports.services.gttservice;

@safe:

IGttService createService(Settings settings) {
  const client = settings.client;
  const options = HttpOptions(client.caFile.length ? client.caFile : systemCaFile(),
    client.connectTimeoutSeconds.seconds, client.readTimeoutSeconds.seconds,
    size_t(client.maxResponseMegabytes) * 1024 * 1024);

  IGttGateway connect(EndpointSettings e) {
    return e.url.length ? new HttpGttGateway(GttCredentials(e.url, e.user, e.password, e.tokenUrl), options) : null;
  }

  return new GttService(connect(settings.tenant), connect(settings.orderEvents), settings.tenant.name,
    settings.api.readOnly);
}

/// Certificate authorities of Debian/Ubuntu/Alpine, Fedora/RHEL and SUSE.
private string systemCaFile() {
  import std.file : exists;

  foreach (path; ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem"])
    if (path.exists) return path;
  throw new Exception("No certificate authorities found, set GTT_CA_FILE");
}
