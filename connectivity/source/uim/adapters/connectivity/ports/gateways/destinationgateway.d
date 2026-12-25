module uim.adapters.connectivity.ports.gateways.destinationgateway;

import uim.adapters.connectivity.domain.types.message;

/// Driven port: the Destination service with the credentials of one tenant.
interface IDestinationGateway {
@safe:
  /// Throws a `DestinationException` unless the answer is a 2xx or 304.
  SapReply send(SapRequest request);
}
