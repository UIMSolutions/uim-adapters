module uim.adapters.hanacloud.ports.gateways.cloudapi;

import uim.adapters.hanacloud.domain.types.message;

/// Driven port: one SAP API with its credentials.
interface ICloudApi {
@safe:
  /// Throws a `HanaCloudException` unless the answer is a 2xx.
  CloudReply send(CloudRequest request);
}
