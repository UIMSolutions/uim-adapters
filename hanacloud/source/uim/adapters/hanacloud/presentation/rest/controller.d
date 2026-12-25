module uim.adapters.hanacloud.presentation.rest.controller;

import std.algorithm.iteration : map;
import std.array : array;

import vibe.data.json : Json;

import uim.adapters.hanacloud.domain.enumerations.telemetry;
import uim.adapters.hanacloud.domain.types.query;
import uim.adapters.hanacloud.domain.types.results;
import uim.adapters.hanacloud.ports.services.hanacloudservice;
import uim.adapters.hanacloud.presentation.rest.api;
import uim.adapters.hanacloud.presentation.rest.dtos;

/// Translates REST calls to the service port.
class HanaCloudController : IHanaCloudApi {
  private IHanaCloudService _service;

@safe:

  this(IHanaCloudService service) { _service = service; }

  HealthDto health() { return HealthDto("ok"); }

  Json instances() { return _service.instances(); }

  MappingListDto mappings(string _id) {
    return MappingListDto(_service.mappings(_id)
        .map!(m => MappingDto(m.platform, m.primaryId, m.secondaryId, m.isDefault)).array);
  }

  MappingCreatedDto addMapping(string _id, MappingDto mapping) {
    return MappingCreatedDto(_service.addMapping(_id,
        InstanceMapping(mapping.platform, mapping.primaryId, mapping.secondaryId, mapping.isDefault)));
  }

  MappingRemovedDto removeMapping(string _id, string primaryId, string secondaryId = "") {
    _service.removeMapping(_id, primaryId, secondaryId);
    return MappingRemovedDto(true);
  }

  Json allAlertEvents(string alertState = "", string severity = "", string startTimestamp = "",
    string endTimestamp = "") {
    return _service.alertEvents(null, EventQuery(alertState, severity, startTimestamp, endTimestamp));
  }

  Json alertEvents(string _id, string alertState = "", string severity = "", string startTimestamp = "",
    string endTimestamp = "") {
    return _service.alertEvents(_id, EventQuery(alertState, severity, startTimestamp, endTimestamp));
  }

  Json alertRules(string _id) { return _service.alertRules(_id, null); }
  Json alertRule(string _id, string _rule) { return _service.alertRules(_id, _rule); }
  Json updateAlertRules(string _id, Json changes) { return _service.updateAlertRules(_id, changes); }
  Json updateAllAlertRules(Json changes) { return _service.updateAlertRules(null, changes); }

  Json allMetricValues(string names, string startTimestamp = "", string endTimestamp = "",
    string aggregates = "", uint interval = 0, string filter = "", string orderBy = "") {
    return _service.values(Telemetry.metrics, null,
      ValuesQuery(names, startTimestamp, endTimestamp, aggregates, interval, filter, orderBy));
  }

  Json metricDefinitions(string _id) { return _service.definitions(Telemetry.metrics, _id); }

  Json metricValues(string _id, string names, string startTimestamp = "", string endTimestamp = "",
    string aggregates = "", uint interval = 0, string filter = "", string orderBy = "") {
    return _service.values(Telemetry.metrics, _id,
      ValuesQuery(names, startTimestamp, endTimestamp, aggregates, interval, filter, orderBy));
  }

  Json allMeteringValues(string names, string startTimestamp = "", string endTimestamp = "",
    string filter = "", string orderBy = "") {
    return _service.values(Telemetry.metering, null,
      ValuesQuery(names, startTimestamp, endTimestamp, null, 0, filter, orderBy));
  }

  Json meteringDefinitions(string _id) { return _service.definitions(Telemetry.metering, _id); }

  Json meteringValues(string _id, string names, string startTimestamp = "", string endTimestamp = "",
    string filter = "", string orderBy = "") {
    return _service.values(Telemetry.metering, _id,
      ValuesQuery(names, startTimestamp, endTimestamp, null, 0, filter, orderBy));
  }

  Json servicePlans(string fieldQuery = "", string labelQuery = "", uint maxItems = 0, string token = "") {
    return _service.servicePlans(ListQuery(fieldQuery, labelQuery, maxItems, token));
  }

  Json serviceInstances(string fieldQuery = "", string labelQuery = "", uint maxItems = 0, string token = "") {
    return _service.serviceInstances(ListQuery(fieldQuery, labelQuery, maxItems, token));
  }

  ChangeDto createServiceInstance(Json definition) { return toDto(_service.createServiceInstance(definition)); }
  Json serviceInstance(string _id) { return _service.serviceInstance(_id); }

  ChangeDto updateServiceInstance(string _id, Json changes) {
    return toDto(_service.updateServiceInstance(_id, changes));
  }

  ChangeDto deleteServiceInstance(string _id) { return toDto(_service.deleteServiceInstance(_id)); }
  Json serviceInstanceParameters(string _id) { return _service.serviceInstanceParameters(_id); }
  ChangeDto startServiceInstance(string _id) { return toDto(_service.setStopped(_id, false)); }
  ChangeDto stopServiceInstance(string _id) { return toDto(_service.setStopped(_id, true)); }
  Json operation(string _id, string _operation) { return _service.operation(_id, _operation); }
}

private ChangeDto toDto(ChangeResult r) @safe {
  return ChangeDto(r.completed, r.instanceId, r.operationId, r.instance);
}
