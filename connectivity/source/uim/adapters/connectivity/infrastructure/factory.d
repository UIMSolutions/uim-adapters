/// Puts the adapter together. This is the entry point for other D projects.
module uim.adapters.connectivity.infrastructure.factory;

import core.time : seconds;

import uim.adapters.connectivity.application.services.destinationservice;
import uim.adapters.connectivity.infrastructure.configuration.binding;
import uim.adapters.connectivity.infrastructure.configuration.settings;
import uim.adapters.connectivity.infrastructure.gateways.httpdestinationgateway;
import uim.adapters.connectivity.ports.services.destinationservice;
import uim.adapters.connectivity.presentation.rest.api;
import uim.adapters.connectivity.presentation.rest.controller;

@safe:

/** Connects to the Destination service without a server in between.
  Keep the result, it caches the access token. Use it only in the thread that created it.
  An empty `HttpOptions.caFile` means the certificate authorities of the system. */
IDestinationServiceApi connectDestinationService(Credentials credentials, HttpOptions options = HttpOptions.init) {
  if (!options.caFile.length) options.caFile = systemCaFile();
  return new DestinationServiceController(new DestinationService(new HttpDestinationGateway(credentials, options)));
}

/// `subscriber`: subdomain of a subscriber; empty for the own subaccount.
IDestinationService createService(Settings settings, string subscriber = null) {
  const sap = settings.sap;
  auto credentials = sap.key.length ? parseBinding(sap.key) : parseVcapServices(sap.vcapServices, sap.instance);
  if (subscriber.length) credentials = credentials.forTenant(subscriber);
  const options = HttpOptions(sap.caFile.length ? sap.caFile : systemCaFile(),
    sap.connectTimeoutSeconds.seconds, sap.readTimeoutSeconds.seconds);
  return new DestinationService(new HttpDestinationGateway(credentials, options), settings.api.readOnly);
}

/// Certificate authorities of Debian/Ubuntu/Alpine, Fedora/RHEL and SUSE.
private string systemCaFile() {
  import std.file : exists;

  foreach (path; ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem"])
    if (path.exists) return path;
  throw new Exception("No certificate authorities found, set DESTINATION_CA_FILE");
}
