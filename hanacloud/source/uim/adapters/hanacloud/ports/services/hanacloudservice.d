module uim.adapters.hanacloud.ports.services.hanacloudservice;

import vibe.data.json : Json;

import uim.adapters.hanacloud.domain.enumerations.telemetry;
import uim.adapters.hanacloud.domain.types.query;
import uim.adapters.hanacloud.domain.types.results;

/** Driving port: everything the presentation layer can ask for.
  Where `instanceId` may be empty, the call covers all instances. */
interface IHanaCloudService {
@safe:
  // inventory
  Json instances();
  InstanceMapping[] mappings(string instanceId);
  /// Returns false if the mapping already existed.
  bool addMapping(string instanceId, InstanceMapping mapping);
  void removeMapping(string instanceId, string primaryId, string secondaryId);

  // alerts
  Json alertEvents(string instanceId, EventQuery query);
  /// An empty `rule` returns all rules.
  Json alertRules(string instanceId, string rule);
  Json updateAlertRules(string instanceId, Json changes);

  // metrics and metering
  Json definitions(Telemetry source, string instanceId);
  Json values(Telemetry source, string instanceId, ValuesQuery query);

  // life cycle (Service Manager)
  Json servicePlans(ListQuery query);
  Json serviceInstances(ListQuery query);
  Json serviceInstance(string instanceId);
  Json serviceInstanceParameters(string instanceId);
  ChangeResult createServiceInstance(Json definition);
  ChangeResult updateServiceInstance(string instanceId, Json changes);
  ChangeResult setStopped(string instanceId, bool stopped);
  ChangeResult deleteServiceInstance(string instanceId);
  Json operation(string instanceId, string operationId);
}
