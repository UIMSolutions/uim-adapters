module uim.adapters.gtt.application.services.gttservice;

import std.conv : to;

import vibe.data.json;

import uim.adapters.gtt.domain.enumerations.errorkind;
import uim.adapters.gtt.domain.enumerations.idockind;
import uim.adapters.gtt.domain.exceptions.gttexception;
import uim.adapters.gtt.domain.services.names;
import uim.adapters.gtt.domain.services.odata;
import uim.adapters.gtt.domain.types.message;
import uim.adapters.gtt.domain.types.query;
import uim.adapters.gtt.domain.types.results;
import uim.adapters.gtt.ports.gateways.gttgateway;
import uim.adapters.gtt.ports.services.gttservice;

/// Maps the use cases to the endpoints of SAP.
class GttService : IGttService {
  private {
    IGttGateway _tenant;
    IGttGateway _orderEvents;
    string _tenantName;
    bool _readOnly;
  }

@safe:

  /** `tenant` serves the interfaces of the own GTT tenant, `orderEvents` the public API for order events.
    Either may be null, its functions then fail with `notConfigured`.
    `tenantName` completes short model names. */
  this(IGttGateway tenant, IGttGateway orderEvents, string tenantName = null, bool readOnly = false) {
    _tenant = tenant;
    _orderEvents = orderEvents;
    _tenantName = tenantName;
    _readOnly = readOnly;
  }

  // --- tracked processes and events, reading ---

  EntityList entities(string model, string service, string entity, ListQuery query) {
    return list(entityPath(model, service, entity), query);
  }

  long countEntities(string model, string service, string entity, string filter) {
    ListQuery query = {filter: filter};
    auto reply = tenant.send(GttRequest(Verb.get, entityPath(model, service, entity) ~ "/$count",
        toParams(query), "text/plain, */*"));
    import std.string : strip;

    try return toText(reply).strip("\uFEFF \r\n").to!long;
    catch (Exception) throw new GttException(ErrorKind.upstream, "SAP did not answer with a number");
  }

  Json entity(string model, string service, string entity, string id, string expand, string select) {
    ListQuery query = {expand: expand, select: select};
    return unwrap(get(entityPath(model, service, entity) ~ entityKey(id), toParams(query) ~ jsonFormat));
  }

  EntityList related(string model, string service, string entity, string id, string navigation, ListQuery query) {
    return list(entityPath(model, service, entity) ~ entityKey(id) ~ "/" ~ checkName(navigation, "navigation"), query);
  }

  TextDocument serviceMetadata(string model, string service) {
    return document(readService(model, service) ~ "/$metadata");
  }

  // --- tracked processes and events, writing ---

  void postEvent(string model, string service, string event, Json payload, MessageOrigin origin, bool attachments) {
    enforceObject(payload);
    enforceRequest(payload["altKey"].type == Json.Type.string && payload["altKey"].get!string.length > 0,
      "'altKey' is required");

    NameValue[] headers;
    void add(string name, string value) {
      if (value.length) headers ~= NameValue(name, value);
    }
    add("LBN-GTT-Source-Id", origin.sourceId);
    add("LBN-GTT-Message-Number", origin.messageNumber);
    add("LBN-GTT-Partition-Key-Hint", origin.partitionKey);
    if (attachments) add("LBN-GTT-Input-Data-Attachments-Flag", "true");

    const path = "/api/inbound/rest/v1/" ~ serviceName(namespace(model), service, "WriteService")
      ~ "/" ~ checkName(event, "event");
    post(tenant, path, payload, headers);
  }

  TextDocument postIdoc(IdocKind kind, string xml) {
    enforceRequest(xml.length > 0, "'xml' is required");
    enforceWritable();
    return toDocument(tenant.send(GttRequest(Verb.post, "/api/idoc/em/v1/" ~ cast(string) kind, null,
        "*/*", null, "application/xml", xml)));
  }

  // --- locations ---

  EntityList locations(ListQuery query) {
    return list(locationPath, query);
  }

  Json createLocation(Json location, bool correctGeocode) {
    enforceObject(location);
    return unwrap(post(tenant, locationPath, location,
        correctGeocode ? [NameValue("isCorrectGeocode", "true")] : null));
  }

  // --- models ---

  Json processTypes() {
    return get("/api/metadata/external/v1/process-types");
  }

  TextDocument annotation(string model, bool complete) {
    return document(modelPath(model) ~ "/annotation", complete ? [NameValue("completeVersion", "true")] : null);
  }

  TextDocument translations(string model, string file) {
    return document(modelPath(model) ~ "/i18n/" ~ checkName(file, "file name"));
  }

  Json admissibleEventTypes(string model, string processType, string language) {
    if (language.length) checkName(language, "language");
    return get(modelPath(model) ~ "/combined-model/" ~ checkName(processType, "process type") ~ "/admissibleEventTypes",
      null, language.length ? [NameValue("Accept-Language", language)] : null);
  }

  Json eventElements(string model, string eventType) {
    return get(modelPath(model) ~ "/combined-model/" ~ checkName(eventType, "event type") ~ "/elements");
  }

  // --- export of business data ---

  Json createExport(string model, Json request) {
    enforceObject(request);
    foreach (field; ["startTime", "endTime"])
      enforceRequest(request[field].type == Json.Type.string, "'" ~ field ~ "' is required");
    enforceRequest(request["processTypes"].type == Json.Type.array && request["processTypes"].length > 0,
      "'processTypes' must be a list of process types");
    return post(tenant, exportPath(model) ~ "/exportBusinessData", request);
  }

  Json exports(string model) {
    return get(exportPath(model) ~ "/data-export");
  }

  Json exportRequest(string model, string id) {
    return get(exportPath(model) ~ "/data-export/" ~ checkName(id, "export ID"));
  }

  immutable(ubyte)[] exportedFile(string fileId) {
    return tenant.send(GttRequest(Verb.get, "/api/outbound/v1/document/" ~ checkName(fileId, "file ID"),
        null, "*/*")).content;
  }

  // --- public API ---

  Json postOrderEvents(Json payload) {
    enforceObject(payload);
    enforceRequest(payload["events"].type == Json.Type.array && payload["events"].length > 0,
      "'events' must be a list of events");
    return post(configured(_orderEvents, "order events API"), "", payload);
  }

private:

  IGttGateway tenant() { return configured(_tenant, "GTT tenant"); }

  string namespace(string model) { return modelNamespace(_tenantName, model); }

  string readService(string model, string service) {
    return "/api/outbound/odata/v1/" ~ serviceName(namespace(model), service, "Service");
  }

  string entityPath(string model, string service, string entity) {
    return readService(model, service) ~ "/" ~ checkName(entity, "entity");
  }

  string modelPath(string model) { return "/api/metadata/v1/model/" ~ namespace(model); }
  string exportPath(string model) { return "/api/data-load/v1/" ~ namespace(model); }

  Json get(string path, NameValue[] query = null, NameValue[] headers = null) {
    return toJson(tenant.send(GttRequest(Verb.get, path, query, "application/json", headers)));
  }

  EntityList list(string path, ListQuery query) {
    return toList(get(path, toParams(query) ~ jsonFormat));
  }

  TextDocument document(string path, NameValue[] query = null) {
    return toDocument(tenant.send(GttRequest(Verb.get, path, query, "*/*")));
  }

  Json post(IGttGateway gateway, string path, Json content, NameValue[] headers = null) {
    enforceWritable();
    return toJson(gateway.send(GttRequest(Verb.post, path, null, "application/json", headers,
        "application/json", content.toString)));
  }

  /// Everything that modifies something calls this first.
  void enforceWritable() {
    if (_readOnly) throw new GttException(ErrorKind.forbidden, "The adapter is read-only");
  }
}

private @safe:

enum locationPath = "/api/location/v1/Location";
enum jsonFormat = NameValue("$format", "json");

IGttGateway configured(IGttGateway gateway, string what) {
  if (gateway is null) throw new GttException(ErrorKind.notConfigured, "The " ~ what ~ " is not configured");
  return gateway;
}

void enforceObject(Json content) {
  enforceRequest(content.type == Json.Type.object, "The body must be a JSON object");
}

string toText(GttReply reply) {
  import std.utf : validate;

  auto text = () @trusted { return cast(string) reply.content; } ();
  try validate(text);
  catch (Exception) throw new GttException(ErrorKind.upstream, "SAP did not answer with UTF-8", reply.status);
  return text;
}

TextDocument toDocument(GttReply reply) {
  return TextDocument(reply.contentType, toText(reply));
}

/// An empty answer becomes null.
Json toJson(GttReply reply) {
  import std.string : strip;

  const text = toText(reply);
  if (!text.strip.length) return Json(null);
  try return parseJsonString(text);
  catch (Exception) throw new GttException(ErrorKind.upstream, "SAP did not answer with JSON", reply.status);
}

unittest {
  import std.exception : assertThrown, collectException;
  import std.string : representation;

  static class FakeGateway : IGttGateway {
    GttRequest last;
    string answer;
    @safe GttReply send(GttRequest request) {
      last = request;
      return GttReply(200, "application/json", answer.representation);
    }
  }

  enum id = "6d49b8f3-5599-5cbf-b9d0-b06bfb4e24a9", odata = "/api/outbound/odata/v1/com.t1.gtt.app.sof.sofService";
  auto sap = new FakeGateway;
  auto service = new GttService(sap, sap, "t1");

  // reading
  sap.answer = `{"d": {"results": [{"trackingId": "1"}]}}`;
  assert(service.entities("sof", "", "TrackedProcess", ListQuery.init).items[0]["trackingId"] == "1");
  assert(sap.last.path == odata ~ "/TrackedProcess" && sap.last.query == [jsonFormat]);
  service.related("sof", "", "TrackedProcess", id, "plannedEvents", ListQuery.init);
  assert(sap.last.path == odata ~ "/TrackedProcess(guid'" ~ id ~ "')/plannedEvents");
  sap.answer = "42";
  assert(service.countEntities("sof", "", "Shipment", "") == 42 && sap.last.path == odata ~ "/Shipment/$count");

  // writing; an empty answer is a success
  sap.answer = "";
  service.postEvent("sof", "", "Picking", parseJsonString(`{"altKey": "k"}`), MessageOrigin("SRC"), true);
  assert(sap.last.path == "/api/inbound/rest/v1/com.t1.gtt.app.sof.sofWriteService/Picking");
  assert(sap.last.headers == [NameValue("LBN-GTT-Source-Id", "SRC"),
      NameValue("LBN-GTT-Input-Data-Attachments-Flag", "true")]);
  assert(service.postOrderEvents(parseJsonString(`{"events": [{}]}`)).type == Json.Type.null_);

  // validation
  assertThrown!GttException(service.postEvent("sof", "", "Picking", Json.emptyObject, MessageOrigin.init, false));
  assertThrown!GttException(service.entities("sof", "", "../Location", ListQuery.init));
  assertThrown!GttException(service.createExport("sof", Json.emptyObject));
  assertThrown!GttException(service.postOrderEvents(Json.emptyObject));

  // nothing is sent in read-only mode or without an address
  sap.last = GttRequest.init;
  auto locked = new GttService(sap, sap, "t1", true);
  auto e = collectException!GttException(locked.createLocation(Json.emptyObject, false));
  assert(e.kind == ErrorKind.forbidden);
  assertThrown!GttException(locked.postIdoc(IdocKind.event, "<x/>"));
  assertThrown!GttException(locked.postOrderEvents(parseJsonString(`{"events": [{}]}`)));
  assert(sap.last.path is null);
  e = collectException!GttException(new GttService(null, sap).processTypes());
  assert(e.kind == ErrorKind.notConfigured);
}
