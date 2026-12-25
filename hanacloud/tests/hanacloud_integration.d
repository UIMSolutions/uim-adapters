/** End-to-end test: HTTP client -> REST -> service -> HTTP -> imitation of SAP.
  The imitation follows the documentation of SAP; no real SAP system is involved. */
module hanacloud_integration;

import std.conv : to;
import std.stdio : writeln;

import core.time : msecs, seconds;

import vibe.core.core : exitEventLoop, runEventLoop, runTask, sleep;
import vibe.data.json;
import vibe.http.client;
import vibe.http.router;
import vibe.http.server;
import vibe.stream.operations : readAllUTF8;
import vibe.web.rest : RestInterfaceClient;

import uim.adapters.hanacloud;

private enum key = "test-key";

/// Records requests and answers like SAP.
private class FakeSap {
  int tokensIssued;
  int calls;
  string validToken;
  string lastUrl;
  string lastMethod;
  Json lastBody;

  void token(HTTPServerRequest req, HTTPServerResponse res) @safe {
    if (req.headers.get("Authorization", "") != "Basic Y2xpZW50OnMkZWNyZXQ=" // client:s$ecret
      || req.form.get("grant_type", "") != "client_credentials")
      return res.writeJsonBody(["error": "unauthorized"], 401);
    sleep(20.msecs); // lets concurrent requests overlap
    validToken = "token-" ~ (++tokensIssued).to!string;
    res.writeJsonBody(Json(["access_token": Json(validToken), "expires_in": Json(1799)]));
  }

  void api(HTTPServerRequest req, HTTPServerResponse res) @safe {
    calls++;
    if (req.headers.get("Authorization", "") != "Bearer " ~ validToken)
      return res.writeJsonBody(["error": "invalid_token"], 401);
    lastUrl = req.requestURI;
    lastMethod = req.method.to!string;
    lastBody = req.json;

    void operation(string id) @safe {
      res.headers["Location"] = "/v1/service_instances/" ~ id ~ "/operations/op-1";
      res.writeJsonBody(Json.emptyObject, 202);
    }

    switch (req.method.to!string ~ " " ~ req.requestPath.toString) {
      case "GET /inventory/v2/serviceInstances": return res.writeJsonBody(parseJsonString(`{"data": [{"id": "i1"}]}`));
      case "GET /inventory/v2/serviceInstances/i1/instanceMappings":
        return res.writeJsonBody(parseJsonString(
            `{"mappings": [{"platform": "kubernetes", "primaryID": "c", "secondaryID": "ns"}]}`));
      case "POST /inventory/v2/serviceInstances/i1/instanceMappings": return res.writeJsonBody(Json.emptyObject, 201);
      case "DELETE /inventory/v2/serviceInstances/i1/instanceMappings": return res.writeBody("", 200);
      case "PATCH /v1/service_instances/i1", "DELETE /v1/service_instances/i1": return operation("i1");
      case "POST /v1/service_instances": return operation("i2");
      case "GET /v1/service_instances/missing":
        return res.writeJsonBody(["error": "NotFound", "description": "no such instance"], 404);
      case "GET /v1/service_instances/denied": return res.writeJsonBody(["error": "Forbidden"], 403);
      case "GET /v1/service_instances/busy":
        res.headers["Retry-After"] = "7";
        return res.writeJsonBody(["error": "TooManyRequests"], 429);
      case "GET /v1/service_instances/broken": return res.writeBody("<html>oops</html>", 500, "text/html");
      case "GET /v1/service_instances/html": return res.writeBody("<html>login</html>", 200, "text/html");
      case "GET /v1/service_instances/slow": sleep(2.seconds); return res.writeJsonBody(Json.emptyObject);
      default: return res.writeJsonBody(Json(["ok": Json(true)]));
    }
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
  sapRouter.any("*", &sap.api);
  string sapUrl, base;
  auto sapListener = listen(sapRouter, sapUrl);
  scope (exit) sapListener.stopListening();

  auto cloud = new HttpCloudApi(CloudCredentials(sapUrl, sapUrl ~ "/oauth/token", "client", "s$ecret"),
    "", 1.seconds, 500.msecs);
  auto listener = listen(createRouter(new HanaCloudService(cloud, cloud), key), base);
  scope (exit) listener.stopListening();

  Throwable failure;
  runTask(() nothrow {
    try scenario(base, sap);
    catch (Throwable t) failure = t;
    exitEventLoop();
  });
  runEventLoop();
  if (failure) throw failure;
  writeln("OK: hanacloud_integration");
}

private void scenario(string root, FakeSap sap) {
  alias GET = HTTPMethod.GET, POST = HTTPMethod.POST, PATCH = HTTPMethod.PATCH, DELETE = HTTPMethod.DELETE;
  const base = root ~ "/api/v1";

  // authentication
  call(base, GET, "/health", null, null).expect(200);
  call(base, GET, "/instances", null, null).expect(401);
  call(base, GET, "/instances", null, "wrong").expect(401);
  call(base, GET, "/nothing").expect(404);
  assert(sap.calls == 0 && sap.tokensIssued == 0);

  // concurrent requests share one token
  int[] states;
  auto tasks = [0, 1, 2].map_!(i => runTask(() nothrow {
      try states ~= call(base, GET, "/instances").status;
      catch (Exception) states ~= 0;
    }));
  foreach (t; tasks) t.join();
  assert(states == [200, 200, 200] && sap.tokensIssued == 1);

  // a revoked token is renewed once
  sap.validToken = "revoked";
  assert(call(base, GET, "/instances").expect(200).content["data"][0]["id"] == "i1");
  assert(sap.tokensIssued == 2);

  // mappings
  auto r = call(base, GET, "/instances/i1/mappings").expect(200);
  assert(r.content["mappings"][0]["secondaryId"] == "ns");
  r = call(base, POST, "/instances/i1/mappings", `{"platform": "kubernetes", "primaryId": "c", "secondaryId": "ns"}`).expect(200);
  assert(r.content["created"] == true && sap.lastBody["primaryID"] == "c");
  call(base, DELETE, "/instances/i1/mappings?primaryId=c%261&secondaryId=ns").expect(200);
  assert(sap.lastUrl == "/inventory/v2/serviceInstances/i1/instanceMappings?primaryID=c%261&secondaryID=ns", sap.lastUrl);

  // alerts, metrics, metering
  call(base, GET, "/instances/i1/alerts/events?alertState=Active&startTimestamp=2026-01-01T00:00:00Z").expect(200);
  assert(sap.lastUrl == "/alerts/v1/serviceInstances/i1/events?alertState=Active&startTimestamp=2026-01-01T00%3A00%3A00Z", sap.lastUrl);
  call(base, GET, "/instances/i1/alerts/rules/HDBDiskUsage").expect(200);
  assert(sap.lastUrl == "/alerts/v1/serviceInstances/i1/rules/HDBDiskUsage");
  call(base, PATCH, "/instances/i1/alerts/rules", `{"data": [{"alertRule": "HDBDiskUsage", "enabled": true}]}`).expect(200);
  assert(sap.lastMethod == "PATCH" && sap.lastBody["data"][0]["alertRule"] == "HDBDiskUsage");
  call(base, PATCH, "/alerts/rules", `{"data": [{"alertRule": "HDBDiskUsage"}]}`).expect(400);
  call(base, GET, "/metrics/values?names=HDBCPU&aggregates=max&interval=3600&filter=dimensions/service_name%20eq%20indexserver").expect(200);
  assert(sap.lastUrl == "/metrics/v1/values?names=HDBCPU&aggregates=max&interval=3600&%24filter=dimensions%2Fservice_name%20eq%20indexserver", sap.lastUrl);
  call(base, GET, "/instances/i1/metrics/values").expect(400);
  call(base, GET, "/instances/i1/metering/definitions").expect(200);
  assert(sap.lastUrl == "/metering/v1/serviceInstances/i1/definitions");

  // life cycle
  call(base, GET, "/service-instances?fieldQuery=name%20eq%20'HC_HDB'&maxItems=5").expect(200);
  assert(sap.lastUrl == "/v1/service_instances?fieldQuery=name%20eq%20%27HC_HDB%27&max_items=5", sap.lastUrl);
  r = call(base, POST, "/service-instances", `{"name": "N", "service_plan_id": "p"}`).expect(200);
  assert(r.content["completed"] == false && r.content["instanceId"] == "i2" && r.content["operationId"] == "op-1");
  call(base, POST, "/service-instances/i1/stop").expect(200);
  assert(sap.lastBody["parameters"]["data"]["serviceStopped"] == true);
  call(base, POST, "/service-instances/i1/start").expect(200);
  assert(sap.lastBody["parameters"]["data"]["serviceStopped"] == false);
  call(base, DELETE, "/service-instances/i1").expect(200);
  call(base, GET, "/service-instances/i1/operations/op-1").expect(200);
  assert(sap.lastUrl == "/v1/service_instances/i1/operations/op-1");

  // errors
  r = call(base, GET, "/service-instances/missing").expect(404);
  assert(r.content["error"]["message"] == "Not found at SAP: no such instance" && r.content["error"]["upstreamStatus"] == 404);
  call(base, GET, "/service-instances/denied").expect(502);
  assert(call(base, GET, "/service-instances/busy").expect(429).retryAfter == "7");
  call(base, GET, "/service-instances/broken").expect(502);
  call(base, GET, "/service-instances/html").expect(502);
  call(base, GET, "/service-instances/slow").expect(504);
  call(base, POST, "/service-instances", `{"name": `).expect(400);
  const before = sap.calls;
  call(base, GET, "/service-instances/..%2Fservice_plans").expect(400);
  assert(sap.calls == before);

  // typed client from the same interface
  auto api = new RestInterfaceClient!IHanaCloudApi(root ~ "/");
  api.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
  assert(api.mappings("i1").mappings[0].platform == "kubernetes");
  assert(api.stopServiceInstance("i1").operationId == "op-1");
  assert(api.metricValues("i1", "HDBCPU")["ok"] == true);

  // unreachable SAP
  auto dead = new HttpCloudApi(CloudCredentials("http://127.0.0.1:1", "http://127.0.0.1:1/t", "c", "s"), "", 1.seconds, 1.seconds);
  string url;
  auto listener = listen(createRouter(new HanaCloudService(dead, null), key), url);
  scope (exit) listener.stopListening();
  call(url, GET, "/api/v1/instances").expect(503);
  call(url, GET, "/api/v1/service-plans").expect(501);
}

/// Eager map, so that all tasks start before the first join.
private auto map_(alias fun, T)(T[] items) {
  import std.algorithm.iteration : map;
  import std.array : array;

  return items.map!fun.array;
}

void main() {}
