module uim.adapters.hanacloud.application.services.hanacloudservice;

import std.conv : to;

import vibe.data.json;

import uim.adapters.hanacloud.domain.enumerations.errorkind;
import uim.adapters.hanacloud.domain.enumerations.telemetry;
import uim.adapters.hanacloud.domain.exceptions.hanacloudexception;
import uim.adapters.hanacloud.domain.services.identifier;
import uim.adapters.hanacloud.domain.types.message;
import uim.adapters.hanacloud.domain.types.query;
import uim.adapters.hanacloud.domain.types.results;
import uim.adapters.hanacloud.ports.gateways.cloudapi;
import uim.adapters.hanacloud.ports.services.hanacloudservice;

/// Maps the use cases to the endpoints of SAP.
class HanaCloudService : IHanaCloudService {
  private {
    ICloudApi _admin;
    ICloudApi _serviceManager;
    bool _readOnly;
  }

@safe:

  /** `admin` serves inventory, alerts, metrics and metering; `serviceManager` the life cycle.
    Either may be null, its functions then fail with `notConfigured`. */
  this(ICloudApi admin, ICloudApi serviceManager, bool readOnly = false) {
    _admin = admin;
    _serviceManager = serviceManager;
    _readOnly = readOnly;
  }

  // --- inventory ---

  Json instances() {
    return get(admin, "/inventory/v2/serviceInstances");
  }

  InstanceMapping[] mappings(string instanceId) {
    auto content = get(admin, mappingsPath(instanceId));
    InstanceMapping[] result;
    if (content.type == Json.Type.object && content["mappings"].type == Json.Type.array)
      foreach (m; content["mappings"].get!(Json[]))
        result ~= InstanceMapping(m["platform"].opt!string, m["primaryID"].opt!string,
          m["secondaryID"].opt!string, m["isDefault"].opt!bool);
    return result;
  }

  bool addMapping(string instanceId, InstanceMapping mapping) {
    enforceRequest(mapping.platform.length && mapping.primaryId.length,
      "'platform' and 'primaryId' are required");
    auto content = Json([
      "platform": Json(mapping.platform),
      "primaryID": Json(mapping.primaryId),
      "secondaryID": Json(mapping.secondaryId)
    ]);
    if (mapping.isDefault) content["isDefault"] = true;
    // SAP answers 201 for a new mapping and 200 for an existing one.
    return change(admin, Verb.post, mappingsPath(instanceId), content).status == 201;
  }

  void removeMapping(string instanceId, string primaryId, string secondaryId) {
    enforceRequest(primaryId.length > 0, "'primaryId' is required");
    change(admin, Verb.delete_, mappingsPath(instanceId), Json.undefined,
      [QueryParam("primaryID", primaryId), QueryParam("secondaryID", secondaryId)]);
  }

  // --- alerts ---

  Json alertEvents(string instanceId, EventQuery query) {
    QueryParam[] params;
    params.add("alertState", query.alertState);
    params.add("severity", query.severity);
    params.add("startTimestamp", query.startTimestamp);
    params.add("endTimestamp", query.endTimestamp);
    return get(admin, scoped("/alerts/v1", instanceId, "/events"), params);
  }

  Json alertRules(string instanceId, string rule) {
    auto path = "/alerts/v1/serviceInstances/" ~ checkIdentifier(instanceId, "instance ID") ~ "/rules";
    if (rule.length) path ~= "/" ~ checkIdentifier(rule, "alert rule");
    return get(admin, path);
  }

  Json updateAlertRules(string instanceId, Json changes) {
    enforceObject(changes);
    enforceRequest(changes["data"].type == Json.Type.array && changes["data"].length > 0,
      "'data' must be a list of alert rules");
    foreach (rule; changes["data"].get!(Json[])) {
      enforceRequest(rule.type == Json.Type.object && rule["alertRule"].type == Json.Type.string,
        "Each rule needs 'alertRule'");
      enforceRequest(instanceId.length || rule["serviceInstanceID"].type == Json.Type.string,
        "Each rule needs 'serviceInstanceID'");
    }
    return orNull(change(admin, Verb.patch, scoped("/alerts/v1", instanceId, "/rules"), changes).content);
  }

  // --- metrics and metering ---

  Json definitions(Telemetry source, string instanceId) {
    return get(admin, "/" ~ cast(string) source ~ "/v1/serviceInstances/"
        ~ checkIdentifier(instanceId, "instance ID") ~ "/definitions");
  }

  Json values(Telemetry source, string instanceId, ValuesQuery query) {
    enforceRequest(query.names.length > 0, "'names' is required");
    QueryParam[] params;
    params.add("names", query.names);
    params.add("startTimestamp", query.startTimestamp);
    params.add("endTimestamp", query.endTimestamp);
    params.add("aggregates", query.aggregates);
    params.add("interval", query.interval);
    params.add("$filter", query.filter);
    params.add("$orderby", query.orderBy);
    return get(admin, scoped("/" ~ cast(string) source ~ "/v1", instanceId, "/values"), params);
  }

  // --- life cycle ---

  Json servicePlans(ListQuery query) {
    return get(serviceManager, "/v1/service_plans", toParams(query));
  }

  Json serviceInstances(ListQuery query) {
    return get(serviceManager, instancesPath, toParams(query));
  }

  Json serviceInstance(string instanceId) {
    return get(serviceManager, instancePath(instanceId));
  }

  Json serviceInstanceParameters(string instanceId) {
    return get(serviceManager, instancePath(instanceId) ~ "/parameters");
  }

  ChangeResult createServiceInstance(Json definition) {
    enforceObject(definition);
    foreach (field; ["name", "service_plan_id"])
      enforceRequest(definition[field].type == Json.Type.string, "'" ~ field ~ "' is required");
    return toResult(change(serviceManager, Verb.post, instancesPath, definition), null);
  }

  ChangeResult updateServiceInstance(string instanceId, Json changes) {
    enforceObject(changes);
    return toResult(change(serviceManager, Verb.patch, instancePath(instanceId), changes), instanceId);
  }

  ChangeResult setStopped(string instanceId, bool stopped) {
    auto data = Json(["serviceStopped": Json(stopped)]);
    return updateServiceInstance(instanceId, Json(["parameters": Json(["data": data])]));
  }

  ChangeResult deleteServiceInstance(string instanceId) {
    return toResult(change(serviceManager, Verb.delete_, instancePath(instanceId)), instanceId);
  }

  Json operation(string instanceId, string operationId) {
    return get(serviceManager,
      instancePath(instanceId) ~ "/operations/" ~ checkIdentifier(operationId, "operation ID"));
  }

private:

  ICloudApi admin() { return configured(_admin, "admin API"); }
  ICloudApi serviceManager() { return configured(_serviceManager, "Service Manager"); }

  Json get(ICloudApi api, string path, QueryParam[] query = null) {
    return orNull(api.send(CloudRequest(Verb.get, path, query)).content);
  }

  /// All requests that modify something go through here.
  CloudReply change(ICloudApi api, Verb verb, string path, Json content = Json.undefined,
    QueryParam[] query = null) {
    if (_readOnly) throw new HanaCloudException(ErrorKind.forbidden, "The adapter is read-only");
    return api.send(CloudRequest(verb, path, query, content));
  }
}

private @safe:

enum instancesPath = "/v1/service_instances";

ICloudApi configured(ICloudApi api, string what) {
  if (api is null)
    throw new HanaCloudException(ErrorKind.notConfigured, "No service key for the " ~ what ~ " is configured");
  return api;
}

string instancePath(string id) {
  return instancesPath ~ "/" ~ checkIdentifier(id, "instance ID");
}

string mappingsPath(string id) {
  return "/inventory/v2/serviceInstances/" ~ checkIdentifier(id, "instance ID") ~ "/instanceMappings";
}

/// Path for one instance, or for all if `id` is empty.
string scoped(string api, string id, string resource) {
  return id.length
    ? api ~ "/serviceInstances/" ~ checkIdentifier(id, "instance ID") ~ resource
    : api ~ resource;
}

void add(ref QueryParam[] params, string name, string value) {
  if (value.length) params ~= QueryParam(name, value);
}

void add(ref QueryParam[] params, string name, uint value) {
  if (value > 0) params ~= QueryParam(name, value.to!string);
}

QueryParam[] toParams(ListQuery query) {
  QueryParam[] params;
  params.add("fieldQuery", query.fieldQuery);
  params.add("labelQuery", query.labelQuery);
  params.add("max_items", query.maxItems);
  params.add("token", query.token);
  return params;
}

void enforceObject(Json content) {
  enforceRequest(content.type == Json.Type.object, "The body must be a JSON object");
}

Json orNull(Json content) {
  return content.type == Json.Type.undefined ? Json(null) : content;
}

/// A 202 names its operation in `Location`: `/v1/service_instances/<id>/operations/<id>`.
ChangeResult toResult(CloudReply reply, string instanceId) {
  import std.algorithm.searching : findSplit;

  auto result = ChangeResult(reply.status != 202, instanceId, null, Json(null));
  if (auto split = reply.location.findSplit(instancesPath ~ "/"))
    if (auto ids = split[2].findSplit("/operations/")) {
      result.instanceId = ids[0];
      result.operationId = ids[2];
    }
  if (reply.content.type == Json.Type.object && reply.content["id"].type == Json.Type.string
    && result.completed) {
    result.instanceId = reply.content["id"].get!string;
    result.instance = reply.content;
  }
  return result;
}

unittest {
  import std.exception : assertThrown, collectException;

  static class FakeApi : ICloudApi {
    CloudRequest last;
    CloudReply reply;
    @safe CloudReply send(CloudRequest request) { last = request; return reply; }
  }

  auto api = new FakeApi;
  auto service = new HanaCloudService(api, api);

  // one instance or all
  service.alertEvents("", EventQuery("Active"));
  assert(api.last.path == "/alerts/v1/events" && api.last.query == [QueryParam("alertState", "Active")]);
  service.values(Telemetry.metering, "i1", ValuesQuery("NetworkEgress"));
  assert(api.last.path == "/metering/v1/serviceInstances/i1/values");

  // asynchronous change
  api.reply = CloudReply(202, Json.undefined, "/v1/service_instances/i1/operations/o1");
  auto r = service.setStopped("i1", true);
  assert(!r.completed && r.instanceId == "i1" && r.operationId == "o1");
  assert(api.last.verb == Verb.patch
      && api.last.content.toString == `{"parameters":{"data":{"serviceStopped":true}}}`);

  // synchronous change
  api.reply = CloudReply(201, parseJsonString(`{"id": "i2"}`));
  r = service.createServiceInstance(parseJsonString(`{"name": "N", "service_plan_id": "p"}`));
  assert(r.completed && r.instanceId == "i2" && r.instance["id"] == "i2");

  // validation
  assertThrown!HanaCloudException(service.serviceInstance("../service_plans"));
  assertThrown!HanaCloudException(service.updateAlertRules("", parseJsonString(`{"data": [{"alertRule": "X"}]}`)));
  assertThrown!HanaCloudException(service.createServiceInstance(Json.emptyObject));

  // nothing is sent in read-only mode or without a key
  api.last = CloudRequest.init;
  auto e = collectException!HanaCloudException(new HanaCloudService(api, api, true).deleteServiceInstance("i1"));
  assert(e.kind == ErrorKind.forbidden && api.last.path is null);
  e = collectException!HanaCloudException(new HanaCloudService(null, api).instances());
  assert(e.kind == ErrorKind.notConfigured);
}
