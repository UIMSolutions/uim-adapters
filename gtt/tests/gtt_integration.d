/** End-to-end test: HTTP client -> REST -> service -> HTTP -> imitation of SAP.
  The imitation follows the documentation of SAP; no real SAP system is involved. */
module gtt_integration;

import std.conv : to;
import std.stdio : writeln;

import core.time : msecs, seconds;

import vibe.core.task : Task;
import vibe.core.core : exitEventLoop, runEventLoop, runTask, sleep;
import vibe.data.json;
import vibe.http.client;
import vibe.http.router;
import vibe.http.server;
import vibe.stream.operations : readAll, readAllUTF8;
import vibe.web.rest : registerRestInterface, RestInterfaceClient;

import uim.adapters.gtt;

private enum key = "test-key";
private enum uuid = "6d49b8f3-5599-5cbf-b9d0-b06bfb4e24a9";
private enum odata = "/api/outbound/odata/v1/com.t1.gtt.app.sof.sofService";
private enum inbound = "/api/inbound/rest/v1/com.t1.gtt.app.sof.sofWriteService";
private immutable ubyte[] zip = [0x50, 0x4B, 3, 4, 0, 0xFF, 0xFE, 0];

/// Records requests and answers like SAP.
private class FakeSap {
  int tokensIssued;
  int calls;
  string validToken;
  string lastUrl;
  string lastMethod;
  string lastBody;
  string[string] lastHeaders;

  void token(HTTPServerRequest req, HTTPServerResponse res) @safe {
    if (req.headers.get("Authorization", "") != "Basic Y2xpZW50OnMkZWNyZXQ=" // client:s$ecret
      || req.form.get("grant_type", "") != "client_credentials")
      return res.writeJsonBody(["error": "unauthorized"], 401);
    sleep(20.msecs); // lets concurrent requests overlap
    validToken = "token-" ~ (++tokensIssued).to!string;
    res.writeJsonBody(Json(["access_token": Json(validToken), "expires_in": Json("1799")]));
  }

  void orderEvents(HTTPServerRequest req, HTTPServerResponse res) @safe {
    if (req.headers.get("Authorization", "") != "Bearer " ~ validToken) return res.writeBody("", 401);
    record(req);
    res.writeBody("", 200);
  }

  void tenant(HTTPServerRequest req, HTTPServerResponse res) @safe {
    record(req);
    if (req.headers.get("Authorization", "") != "Basic dXNlcjpwdw==") return res.writeBody("", 401); // user:pw
    void json(string text, int status = 200) @safe { res.writeBody(text, status, "application/json"); }

    switch (req.method.to!string ~ " " ~ req.requestPath.toString) {
      case "GET " ~ odata ~ "/TrackedProcess":
        return json(`{"d": {"results": [{"trackingId": "1"}], "__count": "300"}}`);
      case "GET " ~ odata ~ "/TrackedProcess/$count": return res.writeBody("300", 200, "text/plain");
      case "GET " ~ odata ~ "/TrackedProcess(guid'" ~ uuid ~ "')": return json(`{"d": {"trackingId": "1"}}`);
      case "GET " ~ odata ~ "/TrackedProcess(guid'" ~ uuid ~ "')/plannedEvents":
        return json(`{"d": {"results": [{"eventType": "x"}]}}`);
      case "GET " ~ odata ~ "/$metadata": return res.writeBody("<edmx:Edmx/>", 200, "application/xml");
      case "POST " ~ inbound ~ "/Picking", "POST " ~ inbound ~ "/ShipmentEvent": return res.writeBody("", 202);
      case "POST /api/idoc/em/v1/Event": return res.writeBody("<ok/>", 200, "text/xml");
      case "POST /api/location/v1/Location": return json(`{"d": {"ExternalId": "011"}}`, 201);
      case "GET /api/outbound/v1/document/f-1_x": return res.writeBody(zip, 200, "application/zip");
      case "GET " ~ odata ~ "/Missing":
        return json(`{"error": {"code": null, "message": {"lang": "en", "value": "no such entity"}}}`, 404);
      case "GET " ~ odata ~ "/Bad": return json(`{"error": {"message": {"value": "bad filter"}}}`, 400);
      case "GET " ~ odata ~ "/Denied": return res.writeBody("", 403);
      case "GET " ~ odata ~ "/Busy":
        res.headers["Retry-After"] = "7";
        return res.writeBody("", 429);
      case "GET " ~ odata ~ "/Broken": return res.writeBody("<html>oops</html>", 500, "text/html");
      case "GET " ~ odata ~ "/Login": return res.writeBody("<html>login</html>", 200, "text/html");
      case "GET " ~ odata ~ "/Large": return json(`"` ~ repeated('x', 200_000) ~ `"`);
      case "GET " ~ odata ~ "/Slow": sleep(2.seconds); return json("{}");
      default: return json(`{"ok": true}`);
    }
  }

  private void record(HTTPServerRequest req) @safe {
    calls++;
    lastUrl = req.requestURI;
    lastMethod = req.method.to!string;
    lastBody = req.json.type == Json.Type.undefined ? req.bodyReader.readAllUTF8 : req.json.toString;
    lastHeaders = null;
    foreach (k, v; req.headers.byKeyValue) lastHeaders[k] = v;
  }
}

private string repeated(char c, size_t n) @safe {
  import std.array : replicate;

  return replicate([c], n).idup;
}

/// Implements the direction from SAP to a project.
private class Receiver : IOrderForTrackingApi {
  string ended;
@safe:
  TrackingDto putOrderForTracking(Json order) {
    return TrackingDto("track-" ~ order["shipment"]["orderId"].get!string);
  }
  TrackingDto deleteOrderForTracking(Json order) {
    ended = order["technicalId"].get!string;
    return TrackingDto("track-1");
  }
}

private struct Reply {
  int status;
  Json content;
  string retryAfter;
}

private Reply call(string base, HTTPMethod verb, string path, string payload = null, string token = key) {
  Reply reply;
  requestHTTP(base ~ path, (scope HTTPClientRequest req) {
    req.method = verb;
    if (token.length) req.headers["Authorization"] = "Bearer " ~ token;
    if (payload.length) req.writeBody(cast(const(ubyte)[]) payload, "application/json");
  }, (scope HTTPClientResponse res) {
    reply.status = res.statusCode;
    reply.retryAfter = res.headers.get("Retry-After", null);
    const text = res.bodyReader.readAllUTF8;
    try reply.content = parseJsonString(text);
    catch (Exception) throw new Exception("No JSON: " ~ text);
  });
  return reply;
}

private Reply expect(Reply r, int status, string file = __FILE__, size_t line = __LINE__) {
  if (r.status != status)
    throw new Exception("Expected " ~ status.to!string ~ ", got " ~ r.status.to!string ~ ": "
        ~ r.content.toString, file, line);
  return r;
}

private void same(string actual, string expected, string file = __FILE__, size_t line = __LINE__) {
  if (actual != expected) throw new Exception("Expected\n" ~ expected ~ "\ngot\n" ~ actual, file, line);
}

private HTTPListener listen(HTTPServerRequestHandler handler, out string address) {
  auto http = new HTTPServerSettings;
  http.port = 0;
  http.bindAddresses = ["127.0.0.1"];
  http.errorPageHandler = (req, res, error) @safe { writeErrorPage(req, res, error); };
  auto listener = listenHTTP(http, handler);
  address = "http://127.0.0.1:" ~ listener.bindAddresses[0].port.to!string;
  return listener;
}

unittest {
  auto sap = new FakeSap;
  auto sapRouter = new URLRouter;
  sapRouter.post("/oauth/token", &sap.token);
  sapRouter.post("/http/v1/tracking/events", &sap.orderEvents);
  sapRouter.any("*", &sap.tenant);
  string sapUrl, base;
  auto sapListener = listen(sapRouter, sapUrl);
  scope (exit) sapListener.stopListening();

  const options = HttpOptions("", 1.seconds, 500.msecs, 100_000);
  auto tenant = new HttpGttGateway(GttCredentials(sapUrl, "user", "pw"), options);
  auto events = new HttpGttGateway(GttCredentials(sapUrl ~ "/http/v1/tracking/events", "client", "s$ecret",
      sapUrl ~ "/oauth/token"), options);
  auto service = new GttService(tenant, events, "t1");
  auto listener = listen(createRouter(service, key), base);
  scope (exit) listener.stopListening();

  Throwable failure;
  runTask(() nothrow {
    try {
      scenario(base, sap);
      orderEvents(base ~ "/api/v1", sap);
      errors(base ~ "/api/v1", sap);
      reuse(base, service, sap);
    } catch (Throwable t) failure = t;
    exitEventLoop();
  });
  runEventLoop();
  if (failure) throw failure;
  writeln("OK: gtt_integration");
}

private alias GET = HTTPMethod.GET, POST = HTTPMethod.POST;

private void scenario(string root, FakeSap sap) {
  const base = root ~ "/api/v1";

  // authentication
  call(base, GET, "/health", null, null).expect(200);
  call(base, GET, "/process-types", null, null).expect(401);
  call(base, GET, "/process-types", null, "wrong").expect(401);
  call(base, GET, "/nothing").expect(404);
  assert(sap.calls == 0);

  // reading
  auto r = call(base, GET, "/models/sof/entities/TrackedProcess?filter=trackingId%20eq%20'a%26b'&top=2&skip=4&count=true"
    ~ "&orderBy=trackingId%20asc&expand=plannedEvents").expect(200);
  assert(r.content["items"][0]["trackingId"] == "1" && r.content["count"] == 300);
  same(sap.lastUrl, odata ~ "/TrackedProcess?$filter=trackingId%20eq%20%27a%26b%27&$orderby=trackingId%20asc"
    ~ "&$expand=plannedEvents&$top=2&$skip=4&$inlinecount=allpages&$format=json");
  assert(call(base, GET, "/models/sof/entities/TrackedProcess/count").expect(200).content["count"] == 300);
  r = call(base, GET, "/models/sof/entities/TrackedProcess/" ~ uuid ~ "?expand=plannedEvents").expect(200);
  assert(r.content["trackingId"] == "1");
  r = call(base, GET, "/models/sof/entities/TrackedProcess/" ~ uuid ~ "/plannedEvents").expect(200);
  assert(r.content["items"].length == 1 && r.content["count"].type == Json.Type.null_);
  call(base, GET, "/models/com.sap.gtt.app.tfo/entities/Shipment?service=TFOService").expect(200);
  same(sap.lastUrl, "/api/outbound/odata/v1/com.sap.gtt.app.tfo.TFOService/Shipment?$format=json");
  r = call(base, GET, "/models/sof/metadata").expect(200);
  assert(r.content["content"] == "<edmx:Edmx/>" && r.content["contentType"] == "application/xml");

  // writing
  r = call(base, POST, "/models/sof/events/Picking?sourceId=QS8CLNT910&messageNumber=99&partitionKey=p",
    `{"altKey": "xri://sap.com/id:LBN#1:S:D:1"}`).expect(200);
  assert(r.content["accepted"] == true);
  same(sap.lastBody, `{"altKey":"xri://sap.com/id:LBN#1:S:D:1"}`);
  assert(sap.lastHeaders["LBN-GTT-Source-Id"] == "QS8CLNT910" && sap.lastHeaders["LBN-GTT-Message-Number"] == "99"
      && sap.lastHeaders["LBN-GTT-Partition-Key-Hint"] == "p"
      && "LBN-GTT-Input-Data-Attachments-Flag" !in sap.lastHeaders);
  call(base, POST, "/models/sof/events/ShipmentEvent?attachments=true", `{"altKey": "k"}`).expect(200);
  assert(sap.lastHeaders["LBN-GTT-Input-Data-Attachments-Flag"] == "true");
  r = call(base, POST, "/idocs/events", `{"xml": "<EVMSTA02/>"}`).expect(200);
  assert(r.content["content"] == "<ok/>" && sap.lastHeaders["Content-Type"] == "application/xml");
  same(sap.lastBody, "<EVMSTA02/>");

  // locations
  r = call(base, POST, "/locations?correctGeocode=true", `{"ExternalId": "011"}`).expect(200);
  assert(r.content["ExternalId"] == "011" && sap.lastHeaders["isCorrectGeocode"] == "true");
  call(base, GET, "/locations?filter=externalId%20eq%20'011'").expect(200);
  same(sap.lastUrl, "/api/location/v1/Location?$filter=externalId%20eq%20%27011%27&$format=json");

  // models
  enum model = "/api/metadata/v1/model/com.t1.gtt.app.sof";
  call(base, GET, "/process-types").expect(200);
  same(sap.lastUrl, "/api/metadata/external/v1/process-types");
  call(base, GET, "/models/sof/annotation?complete=true").expect(200);
  same(sap.lastUrl, model ~ "/annotation?completeVersion=true");
  call(base, GET, "/models/sof/i18n/i18n.properties").expect(200);
  same(sap.lastUrl, model ~ "/i18n/i18n.properties");
  call(base, GET, "/models/sof/process-types/Shipment.Shipment/event-types?language=de").expect(200);
  same(sap.lastUrl, model ~ "/combined-model/Shipment.Shipment/admissibleEventTypes");
  assert(sap.lastHeaders["Accept-Language"] == "de");
  call(base, GET, "/models/sof/event-types/Shipment.Arrival/elements").expect(200);
  same(sap.lastUrl, model ~ "/combined-model/Shipment.Arrival/elements");

  // export
  enum load = "/api/data-load/v1/com.t1.gtt.app.sof";
  call(base, POST, "/models/sof/exports",
    `{"startTime": "2026-01-01T00:00:00.000Z", "endTime": "2026-02-01T00:00:00.000Z", "processTypes": ["x"]}`).expect(200);
  same(sap.lastMethod ~ " " ~ sap.lastUrl, "POST " ~ load ~ "/exportBusinessData");
  call(base, GET, "/models/sof/exports").expect(200);
  same(sap.lastUrl, load ~ "/data-export");
  call(base, GET, "/models/sof/exports/" ~ uuid).expect(200);
  same(sap.lastUrl, load ~ "/data-export/" ~ uuid);
}

private void orderEvents(string base, FakeSap sap) {
  enum payload = `{"technicalId":"t","events":[{"eventType":"DEPARTURE"}]}`;

  // concurrent requests share one token
  int[] states;
  Task[] tasks;
  foreach (i; 0 .. 3) tasks ~= runTask(() nothrow {
    try states ~= call(base, POST, "/order-events", payload).status;
    catch (Exception) states ~= 0;
  });
  foreach (t; tasks) t.join();
  assert(states == [200, 200, 200] && sap.tokensIssued == 1);
  assert(parseJsonString(sap.lastBody) == parseJsonString(payload));

  // a revoked token is renewed once
  sap.validToken = "revoked";
  auto r = call(base, POST, "/order-events", payload).expect(200);
  assert(r.content["accepted"] == true && r.content["response"].type == Json.Type.null_ && sap.tokensIssued == 2);
}

private void errors(string base, FakeSap sap) {
  enum list = "/models/sof/entities/";
  auto r = call(base, GET, list ~ "Missing").expect(404);
  assert(r.content["error"]["message"] == "Not found at SAP: no such entity" && r.content["error"]["upstreamStatus"] == 404);
  r = call(base, GET, list ~ "Bad").expect(400);
  assert(r.content["error"]["message"] == "SAP rejected the request: bad filter");
  call(base, GET, list ~ "Denied").expect(502);
  assert(call(base, GET, list ~ "Busy").expect(429).retryAfter == "7");
  call(base, GET, list ~ "Broken").expect(502);
  call(base, GET, list ~ "Login").expect(502);
  r = call(base, GET, list ~ "Large").expect(502);
  assert(r.content["error"]["message"] == "The answer of SAP is too large");
  call(base, GET, list ~ "Slow").expect(504);

  // refused before anything is sent
  const before = sap.calls;
  call(base, GET, list ~ "..%2FLocation").expect(400);
  call(base, GET, list ~ "TrackedProcess/x')%20or%20('").expect(400);
  call(base, POST, "/models/sof/events/Picking", `{"quantity": 1}`).expect(400);
  call(base, POST, "/models/sof/events/Picking", `{"altKey": `).expect(400);
  call(base, POST, "/idocs/events", `{}`).expect(400);
  call(base, POST, "/order-events", `{"events": []}`).expect(400);
  assert(sap.calls == before);

  // unreachable or not configured
  auto dead = new HttpGttGateway(GttCredentials("http://127.0.0.1:1", "u", "p"), HttpOptions("", 1.seconds, 1.seconds));
  string url;
  auto listener = listen(createRouter(new GttService(dead, null), key), url);
  scope (exit) listener.stopListening();
  call(url, GET, "/api/v1/process-types").expect(503);
  call(url, POST, "/api/v1/order-events", `{"events": [{}]}`).expect(501);
  call(url, GET, "/api/v1/models/sof/entities/Shipment").expect(400); // short name without a tenant name
}

/// The three ways in which other projects use the adapter.
private void reuse(string root, IGttService service, FakeSap sap) {
  // typed client over HTTP, and the same interface in process
  auto client = new RestInterfaceClient!IGttApi(root ~ "/");
  client.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
  foreach (IGttApi api; [cast(IGttApi) client, new GttController(service)]) {
    auto list = api.entities("sof", "TrackedProcess", "trackingId eq '1'");
    assert(list.items.length == 1 && list.count.get == 300);
    assert(api.related("sof", "TrackedProcess", uuid, "plannedEvents").count.isNull);
    assert(api.postEvent("sof", "Picking", Json(["altKey": Json("k")])).accepted);
    same(sap.lastBody, `{"altKey":"k"}`);
    assert(api.postEventIdoc("<x/>").content == "<ok/>");
    assert(api.exportedFile("f-1_x").readAll == zip);
  }

  // requests from SAP
  auto receiver = new Receiver;
  auto router = new URLRouter("/sap");
  router.registerRestInterface!IOrderForTrackingApi(receiver);
  string url;
  auto listener = listen(router, url);
  scope (exit) listener.stopListening();
  auto r = call(url, HTTPMethod.PUT, "/sap/OrderForTracking", `{"shipment": {"orderId": "42"}}`).expect(200);
  assert(r.content["trackId"] == "track-42");
  call(url, HTTPMethod.DELETE, "/sap/OrderForTracking", `{"technicalId": "t"}`).expect(200);
  assert(receiver.ended == "t");
}

void main() {}
