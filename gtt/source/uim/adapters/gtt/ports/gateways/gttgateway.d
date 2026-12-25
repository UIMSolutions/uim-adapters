module uim.adapters.gtt.ports.gateways.gttgateway;

import uim.adapters.gtt.domain.types.message;

/// Driven port: one SAP API with its address and credentials.
interface IGttGateway {
@safe:
  /// Throws a `GttException` unless the answer is a 2xx.
  GttReply send(GttRequest request);
}
