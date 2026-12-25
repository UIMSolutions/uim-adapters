/** End-to-end test: typed client -> REST -> service -> HTTP(S) -> imitation of SAP.
  The imitation follows the API description of SAP; no real SAP system is involved. */
module connectivity_integration;

import std.conv : to;
import std.exception : collectException, enforce;
import std.stdio : writeln;

import core.time : msecs, seconds;

import vibe.core.core : exitEventLoop, runEventLoop, runTask, sleep;
import vibe.data.json;
import vibe.http.client;
import vibe.http.router;
import vibe.http.server;
import vibe.stream.operations : readAllUTF8;
import vibe.stream.tls;
import vibe.web.rest : RestException, RestInterfaceClient;

import uim.adapters.connectivity;

private enum key = "test-key";
private enum root = "/destination-configuration";

/// Records requests and answers like SAP.
private class FakeSap {
  int tokensIssued;
  int calls;
  bool expectCertificate;
  string validToken;
  string lastCall; /// verb and URL without the common root
  string[string] lastHeaders;
  Json lastBody;

  void token(HTTPServerRequest req, HTTPServerResponse res) @safe {
    const authorized = expectCertificate
      ? req.headers.get("Authorization", "") == "" && req.form.get("client_id", "") == "client"
      : req.headers.get("Authorization", "") == "Basic Y2xpZW50OnMkZWNyZXQ="; // client:s$ecret
    if (!authorized || req.form.get("grant_type", "") != "client_credentials")
      return res.writeJsonBody(["error": "unauthorized"], 401);
    sleep(20.msecs); // lets concurrent requests overlap
    validToken = "token-" ~ (++tokensIssued).to!string;
    res.writeJsonBody(Json(["access_token": Json(validToken), "expires_in": Json(43199)]));
  }

  void api(HTTPServerRequest req, HTTPServerResponse res) @safe {
    calls++;
    if (req.headers.get("Authorization", "") != "Bearer " ~ validToken) return res.writeBody("Unauthorized", 401, "text/plain");
    lastCall = req.method.to!string ~ " " ~ req.requestURI[root.length .. $];
    lastHeaders = null;
    foreach (k, v; req.headers.byKeyValue) lastHeaders[k] = v;
    lastBody = req.json;

    void json(string text, int status = 200) @safe { res.writeJsonBody(parseJsonString(text), status); }
    const bulk = lastBody.type == Json.Type.array;

    switch (req.method.to!string ~ " " ~ req.requestPath.toString[root.length .. $]) {
      case "GET /v1/destinations/crm", "GET /v2/destinations/crm@subaccount":
        res.headers["ETag"] = "e1";
        if (req.headers.get("If-None-Match", "") == "e1") return res.writeBody("", 304);
        return json(`{"owner": {"SubaccountId": "s", "InstanceId": null},
          "destinationConfiguration": {"Name": "crm", "Type": "HTTP", "URL": "https://crm", "URL.headers.apikey": "k", "New": 7},
          "certificates": [{"Name": "c.p12", "Type": "CERTIFICATE", "Content": "QQ=="}],
          "authTokens": [{"type": "Bearer", "value": "v", "expires_in": "3600",
            "http_header": {"key": "Authorization", "value": "Bearer v"}}]}`);
      case "GET /v1/subaccountDestinations":
        if (req.query.get("$page", "") == "2") {
          res.headers["Link"] = "</subaccountDestinations?$page=1&$pageSize=1>; rel='previous', </subaccountDestinations?$page=3&$pageSize=1>; rel='next'";
          res.headers["Page-Count"] = "3";
          res.headers["Entity-Count"] = "3";
        }
        return json(`[{"Name": "crm", "Type": "HTTP", "$metadata": {"etag": "e1"}}]`);
      case "GET /v1/subaccountDestinations/crm":
        res.headers["ETag"] = "e1";
        if (req.headers.get("If-Match", "e1") != "e1") return res.writeBody("", 412);
        return json(`{"Name": "crm", "Type": "HTTP", "URL": "https://crm"}`);
      case "POST /v1/subaccountDestinations":
        if (bulk) return json(`[{"name": "a", "status": 201, "etag": "e"}, {"name": "b", "status": 409, "cause": "Duplicate key"}]`, 207);
        if (lastBody["Name"] == "taken") return json(`{"ErrorMessage": "Duplicate key"}`, 409);
        if ("$includeMetadata" in req.query) return json(`{"$metadata": {"etag": "e9"}}`, 201);
        return res.writeBody("", 201);
      case "PUT /v1/subaccountDestinations", "PUT /v1/instanceCertificates", "DELETE /v1/subaccountDestinations/crm",
        "DELETE /v1/saml2Metadata/certificate/passive": return json(`{"Count": 1}`);
      case "PATCH /v1/subaccountDestinations", "PATCH /v1/instanceDestinationFragments",
        "PUT /v1/subaccountDestinations/crm/labels", "PATCH /v1/subaccountDestinations/crm/labels":
        return res.writeBody("", 204);
      case "DELETE /v1/subaccountDestinations":
        return json(`{"Count": 1, "Summary": [{"name": "a", "status": "DELETED"}, {"name": "b", "status": "NOT_FOUND", "reason": "r"}]}`);
      case "GET /v1/subaccountDestinations/crm/labels": return json(`[{"key": "env", "values": ["dev", "test"]}]`);
      case "POST /v1/instanceCertificates", "POST /v1/instanceDestinationFragments": return res.writeBody("", 201);
      case "GET /v1/instanceCertificates/ks.p12/publicKeys":
        return json(`[{"Alias": "a", "Content": "PEM", "SubjectDN": "CN=x"}]`);
      case "GET /v1/instanceDestinationFragments": return json(`[{"FragmentName": "f", "URL": "https://f"}]`);
      case "GET /v1/instanceDestinationFragments/f": return json(`{"FragmentName": "f", "URL": "https://f"}`);
      case "GET /v1/saml2Metadata": return json(`{"idpMetadata": "PHg+"}`);
      case "GET /v1/saml2Metadata/certificate": return json(`{"certificate": "-----BEGIN\\nA"}`);
      case "POST /v1/saml2Metadata/certificate": return json(`{"certificate": "new"}`);
      case "POST /v1/saml2Metadata/rotateCertificate": return json(`{"activeCertificate": "a", "passiveCertificate": "p"}`);
      case "DELETE /maintenance/v1/caches/ias": return res.writeBody("", 200);
      case "GET /v1/destinations/busy":
        res.headers["Retry-After"] = "7";
        return res.writeBody("Too Many Requests", 429, "text/plain");
      case "GET /v1/destinations/denied": return res.writeBody("Forbidden", 403, "text/plain");
      case "GET /v1/destinations/broken": return res.writeBody("<html>oops</html>", 500, "text/html");
      case "GET /v1/destinations/html": return res.writeBody("<html>login</html>", 200, "text/html");
      case "GET /v1/destinations/slow": sleep(2.seconds); return res.writeBody("{}");
      default: return json(`{"ErrorMessage": "Not Found"}`, 404);
    }
  }
}

private struct Reply {
  int status;
  Json content;
  string retryAfter;
  string cacheControl;
}

private Reply call(string base, HTTPMethod verb, string path, string payload = null, string token = key,
  string subscriber = null) {
  Reply reply;
  requestHTTP(base ~ path, (scope HTTPClientRequest req) {
    req.method = verb;
    if (token.length) req.headers["Authorization"] = "Bearer " ~ token;
    if (subscriber.length) req.headers["X-Subscriber"] = subscriber;
    if (payload.length) req.writeBody(cast(const(ubyte)[]) payload, "application/json");
  }, (scope HTTPClientResponse res) {
    reply.status = res.statusCode;
    reply.retryAfter = res.headers.get("Retry-After", null);
    reply.cacheControl = res.headers.get("Cache-Control", null);
    const text = res.bodyReader.readAllUTF8;
    try reply.content = text.length ? parseJsonString(text) : Json.undefined;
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

private HTTPListener listen(HTTPServerRequestHandler handler, out ushort port, TLSContext tls = null) {
  auto http = new HTTPServerSettings;
  http.port = 0;
  http.bindAddresses = ["127.0.0.1"];
  http.tlsContext = tls;
  http.errorPageHandler = (req, res, error) @safe { writeErrorPage(req, res, error); };
  auto listener = listenHTTP(http, handler);
  port = listener.bindAddresses[0].port;
  return listener;
}

private URLRouter routes(FakeSap sap) {
  auto router = new URLRouter;
  router.post("/oauth/token", &sap.token);
  router.any("*", &sap.api);
  return router;
}

private string http(ushort port) { return "http://127.0.0.1:" ~ port.to!string; }

private enum options = HttpOptions("", 1.seconds, 500.msecs);

unittest {
  Throwable failure;
  runTask(() nothrow {
    try {
      scenario();
      clientCertificate();
    } catch (Throwable t) failure = t;
    exitEventLoop();
  });
  runEventLoop();
  if (failure) throw failure;
  writeln("OK: connectivity_integration");
}

private void scenario() {
  alias GET = HTTPMethod.GET, POST = HTTPMethod.POST, PATCH = HTTPMethod.PATCH;

  auto sap = new FakeSap;
  ushort port;
  auto sapListener = listen(routes(sap), port);
  scope (exit) sapListener.stopListening();
  const credentials = Credentials(http(port) ~ root, http(port), "client", "s$ecret");

  string[] subscribers;
  IDestinationService services(string subscriber) @safe {
    subscribers ~= subscriber;
    if (subscriber.length) enforceRequest(subscriber == "sub", "unknown subscriber");
    return new DestinationService(new HttpDestinationGateway(credentials, options));
  }
  auto listener = listen(createRouter(&services, key), port);
  scope (exit) listener.stopListening();
  const url = http(port), base = url ~ "/api/v1";

  // authentication
  call(base, GET, "/health", null, null).expect(200);
  call(base, GET, "/destinations/crm", null, null).expect(401);
  call(base, GET, "/destinations/crm", null, "wrong").expect(401);
  call(base, GET, "/nothing").expect(404);
  assert(sap.calls == 0 && sap.tokensIssued == 0);

  // concurrent requests share one token
  int[] states;
  auto start() {
    return runTask(() nothrow {
      try states ~= call(base, GET, "/destinations/crm").status;
      catch (Exception) states ~= 0;
    });
  }
  auto tasks = [start(), start(), start()];
  foreach (t; tasks) t.join();
  assert(states == [200, 200, 200] && sap.tokensIssued == 1);

  // a revoked token is renewed once
  sap.validToken = "revoked";
  assert(call(base, GET, "/destinations/crm").expect(200).cacheControl == "no-store");
  assert(sap.tokensIssued == 2);

  // the same checks with both implementations of the interface
  auto remote = new RestInterfaceClient!IDestinationServiceApi(url ~ "/");
  remote.requestFilter = (HTTPClientRequest req) @safe { req.headers["Authorization"] = "Bearer " ~ key; };
  useApi(remote, sap);
  useApi(new DestinationServiceController(services(null)), sap);

  // errors
  auto r = call(base, POST, "/subaccount/destinations", `{"Name": "taken", "Type": "HTTP"}`).expect(409);
  assert(r.content["error"]["message"] == "Conflict at SAP: Duplicate key" && r.content["error"]["upstreamStatus"] == 409);
  call(base, GET, "/subaccount/destinations/crm?ifMatch=old").expect(412);
  call(base, GET, "/destinations/missing").expect(404);
  call(base, GET, "/destinations/denied").expect(502);
  assert(call(base, GET, "/destinations/busy").expect(429).retryAfter == "7");
  call(base, GET, "/destinations/broken").expect(502);
  call(base, GET, "/destinations/html").expect(502);
  call(base, GET, "/destinations/slow").expect(504);
  const before = sap.calls;
  call(base, POST, "/subaccount/destinations", `{"Name": `).expect(400);
  call(base, POST, "/subaccount/destinations", `[]`).expect(400);
  call(base, POST, "/subaccount/destinations", `{"Type": "HTTP"}`).expect(400);
  call(base, GET, "/destinations/..%2FsubaccountDestinations").expect(400);
  call(base, POST, "/destinations/crm/find", `{"userToken": "a\r\nX-Evil: 1"}`).expect(400);
  string[] many;
  foreach (i; 0 .. 500) many ~= "destination-" ~ i.to!string;
  call(base, POST, "/subaccount/destinations/delete", serializeToJsonString(many)).expect(400);
  assert(sap.calls == before);

  // typed client: errors keep their status
  assert(collectException!RestException(remote.find("missing")).status == 404);

  // PATCH passes null on
  call(base, PATCH, "/subaccount/destinations", `{"Name": "crm", "User": null}`).expect(204);
  assert(sap.lastBody["User"].type == Json.Type.null_);

  // subscribers have their own service, which is created once
  subscribers = null;
  call(base, GET, "/destinations/crm", null, key, "sub").expect(200);
  call(base, GET, "/destinations/crm", null, key, "sub").expect(200);
  call(base, GET, "/destinations/crm", null, key, "other").expect(400);
  call(base, GET, "/destinations/crm", null, null, "sub").expect(401);
  assert(subscribers == ["sub", "other"]);

  // unreachable SAP
  auto dead = new DestinationServiceController(new DestinationService(
      new HttpDestinationGateway(Credentials("http://127.0.0.1:1", "http://127.0.0.1:1", "c", "s"), options)));
  assert(collectException!DestinationException(dead.find("crm")).kind == ErrorKind.unavailable);
}

private void useApi(IDestinationServiceApi api, FakeSap sap) {
  void check(string call, string file = __FILE__, size_t line = __LINE__) {
    enforce(sap.lastCall == call, "Unexpected request to SAP: " ~ sap.lastCall, file, line);
  }

  // lookup
  auto found = api.find("crm");
  assert(found.destination.url == "https://crm" && found.destination["New"] == "7");
  assert(found.owner.subaccountId == "s" && found.certificates[0].content == "QQ==");
  assert(found.tokens[0].expiresIn == 3600);
  assert(found.headers == ["Authorization": "Bearer v", "apikey": "k"]);

  LookupOptions lookup;
  lookup.userToken = "jwt";
  lookup.fragments = ["f1", "f2"];
  lookup.chainVariables = ["samlRequestAudience": "x"];
  lookup.chain = "chain";
  lookup.skipCredentials = true;
  api.findWith("crm", lookup);
  check("GET /v1/destinations/crm?$skipCredentials=true");
  assert(sap.lastHeaders["X-user-token"] == "jwt" && sap.lastHeaders["X-fragment-name"] == "f1,f2");
  assert(sap.lastHeaders["X-chain-var-samlRequestAudience"] == "x");

  lookup = LookupOptions.init;
  lookup.ifNoneMatch = found.etag;
  assert(api.consume("crm", lookup, "subaccount").notModified);
  check("GET /v2/destinations/crm@subaccount");

  // destinations
  auto destinations = api.subaccount.destinations;
  auto page = destinations.list("", "", false, 2, 1, true);
  check("GET /v1/subaccountDestinations?$page=2&$pageSize=1&$pageCount=true&$entityCount=true");
  assert(page.hasNext && page.pageCount == 3 && page.entityCount == 3 && page.items[0].name == "crm");
  assert(page.items[0].metadata["etag"] == "e1");
  assert(!destinations.list(nameIn(["our-team's-app"])).hasNext);
  check("GET /v1/subaccountDestinations?$filter=Name%20in%20%28%27our-team%2527s-app%27%29");

  auto document = destinations.get("crm");
  assert(document.etag == "e1" && document.item.type == "HTTP");

  auto destination = Destination("new", "HTTP", "https://new");
  destination["ProxyType"] = "Internet";
  assert(destinations.create(destination).succeeded);
  assert(sap.lastBody == destination.toJson);
  assert(destinations.create(destination, "etag").metadata["etag"] == "e9");
  auto changes = destinations.createAll([Destination("a", "HTTP"), Destination("b", "HTTP")]);
  assert(changes[0].succeeded && !changes[1].succeeded && changes[1].cause == "Duplicate key");
  assert(destinations.update(destination).succeeded);
  Destination patch;
  patch["Name"] = "crm";
  patch["User"] = null;
  destinations.patch(patch);
  check("PATCH /v1/subaccountDestinations");
  assert(sap.lastBody.toString == `{"Name":"crm","User":null}` || sap.lastBody.toString == `{"User":null,"Name":"crm"}`);
  assert(destinations.remove("crm").count == 1);
  auto removed = destinations.removeAll(["a", "b"]);
  check("DELETE /v1/subaccountDestinations?$filter=Name%20in%20%28%27a%27%2C%20%27b%27%29");
  assert(removed.count == 1 && removed.items[1].status == "NOT_FOUND");

  // labels
  assert(destinations.labels("crm") == [Label("env", ["dev", "test"])]);
  destinations.setLabels("crm", [Label("env", ["dev"])]);
  check("PUT /v1/subaccountDestinations/crm/labels");
  destinations.removeLabels("crm", [Label("env", ["dev"])]);
  check("PATCH /v1/subaccountDestinations/crm/labels");
  assert(sap.lastBody["action"] == "DELETE" && sap.lastBody["labels"][0]["values"][0] == "dev");
  destinations.addLabels("crm", [Label("env", ["dev"])]);
  assert(sap.lastBody["action"] == "ADD");

  // certificates
  auto certificates = api.instance.certificates;
  assert(certificates.create(Certificate("c.pem", "QQ==")).succeeded);
  CertificateRequest request = {name: "c.pem", commonName: "cn", automaticRenew: true};
  assert(certificates.generate(request).succeeded);
  check("POST /v1/instanceCertificates");
  assert(sap.lastBody["Attributes"]["Validity"]["TimeUnit"] == "YEARS" && sap.lastBody["Attributes"]["CN"] == "cn");
  assert(certificates.regenerate(request).succeeded);
  check("PUT /v1/instanceCertificates");
  assert(certificates.publicKeys("ks.p12") == [PublicKey("a", "PEM", "CN=x")]);

  // fragments
  auto fragments = api.instance.fragments;
  assert(fragments.list().items[0]["URL"] == "https://f" && fragments.get("f").item.name == "f");
  assert(fragments.create(Fragment("g")).succeeded);
  fragments.patch(Fragment("g"));
  check("PATCH /v1/instanceDestinationFragments");

  // trust
  assert(api.trust.metadata.idpMetadata == "PHg+");
  assert(api.trust.certificate.certificate == "-----BEGIN\nA");
  assert(api.trust.renew.certificate == "new");
  assert(api.trust.rotate == TrustCertificatePair("a", "p"));
  assert(api.trust.removePassive.count == 1);
  api.resetIdentityCache();
  check("DELETE /maintenance/v1/caches/ias");
}

/// X.509 binding: the token service demands a client certificate.
private void clientCertificate() {
  import std.file : dirEntries, mkdir, readText, rmdirRecurse, SpanMode, tempDir;
  import std.path : buildPath;
  import std.process : Config, execute;
  import std.uuid : randomUUID;
  import std.algorithm.searching : count;

  const dir = buildPath(tempDir, "uim-connectivity-test-" ~ randomUUID.toString);
  mkdir(dir);
  scope (exit) rmdirRecurse(dir);
  void openssl(string[] args...) {
    auto r = execute("openssl" ~ args, null, Config.none, size_t.max, dir);
    enforce(r.status == 0, r.output);
  }

  foreach (name; ["ca", "other"])
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", name ~ ".key", "-out", name ~ ".pem",
      "-days", "2", "-subj", "/CN=" ~ name);
  foreach (name; ["localhost", "client"]) {
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-keyout", name ~ ".key", "-out", name ~ ".csr", "-subj", "/CN=" ~ name);
    openssl("x509", "-req", "-in", name ~ ".csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial",
      "-out", name ~ ".pem", "-days", "2");
  }
  string file(string name) { return buildPath(dir, name); }

  auto tls = createTLSContext(TLSContextKind.server);
  tls.useCertificateChainFile(file("localhost.pem"));
  tls.usePrivateKeyFile(file("localhost.key"));
  tls.useTrustedCertificateFile(file("ca.pem"));
  // a client certificate has no host name to check
  tls.peerValidationMode = TLSPeerValidationMode.trustedCert & ~TLSPeerValidationMode.checkPeer;

  auto sap = new FakeSap;
  sap.expectCertificate = true;
  ushort port, tlsPort;
  auto listener = listen(routes(sap), port);
  scope (exit) listener.stopListening();
  auto tlsListener = listen(routes(sap), tlsPort, tls);
  scope (exit) tlsListener.stopListening();

  IDestinationServiceApi connect(string certificate, string caFile) {
    auto credentials = Credentials(http(port) ~ root, "https://localhost:" ~ tlsPort.to!string, "client");
    if (certificate.length) {
      credentials.certificate = file(certificate ~ ".pem").readText;
      credentials.privateKey = file(certificate ~ ".key").readText;
    }
    return connectDestinationService(credentials, HttpOptions(file(caFile), 1.seconds, 1.seconds));
  }

  assert(connect("client", "ca.pem").find("crm").destination.name == "crm");
  assert(sap.tokensIssued == 1);
  // wrong client certificate, wrong server certificate
  assert(collectException!DestinationException(connect("other", "ca.pem").find("crm")));
  assert(collectException!DestinationException(connect("client", "other.pem").find("crm")));
  assert(sap.tokensIssued == 1);
  // the private key does not stay on the disk
  assert(tempDir.dirEntries("uim-connectivity-??????", SpanMode.shallow).count == 0);
}

void main() {}
