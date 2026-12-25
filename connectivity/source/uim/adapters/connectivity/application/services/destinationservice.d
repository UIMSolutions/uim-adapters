module uim.adapters.connectivity.application.services.destinationservice;

import std.algorithm.iteration : map;
import std.algorithm.searching : all, canFind;
import std.array : array, join, replace;
import std.conv : to;

import vibe.data.json;
import vibe.textfilter.urlencode : urlEncode;

import uim.adapters.connectivity.domain.enumerations.errorkind;
import uim.adapters.connectivity.domain.enumerations.scopes;
import uim.adapters.connectivity.domain.exceptions.destinationexception;
import uim.adapters.connectivity.domain.services.checks;
import uim.adapters.connectivity.domain.services.filter;
import uim.adapters.connectivity.domain.types.configuration;
import uim.adapters.connectivity.domain.types.message;
import uim.adapters.connectivity.domain.types.options;
import uim.adapters.connectivity.domain.types.results;
import uim.adapters.connectivity.ports.gateways.destinationgateway;
import uim.adapters.connectivity.ports.services.destinationservice;

/// Maps the use cases to the endpoints of SAP.
class DestinationService : IDestinationService {
  private {
    IDestinationGateway _sap;
    bool _readOnly;
  }

@safe:

  this(IDestinationGateway sap, bool readOnly = false) {
    _sap = sap;
    _readOnly = readOnly;
  }

  // --- lookup ---

  Lookup find(string name, LookupOptions options) {
    return lookup("/v1/destinations/" ~ urlEncode(checkName(name)), options);
  }

  Lookup consume(string name, string level, LookupOptions options) {
    if (!level.length) level = "instance"; // the default of SAP
    enforceRequest(["instance", "subaccount", "provider_instance", "provider_subaccount"].canFind(level),
      "'level' must be instance, subaccount, provider_instance or provider_subaccount");
    enforceRequest(!options.clientAssertionDestination.length,
      "'clientAssertionDestination' is only available for find");
    return lookup("/v2/destinations/" ~ urlEncode(checkName(name)) ~ "@" ~ level, options);
  }

  // --- configurations ---

  Page!Json list(Level level, Kind kind, ListOptions options) {
    Field[] query;
    query.add("$filter", options.filter);
    query.add("$includeMetadata", options.includeMetadata);
    if (options.namesOnly) query.add("$select", "Name");
    if (options.page) query.add("$page", options.page.to!string);
    if (options.pageSize) query.add("$pageSize", options.pageSize.to!string);
    if (options.count) {
      query.add("$pageCount", "true");
      query.add("$entityCount", "true");
    }
    auto reply = _sap.send(SapRequest(Verb.get, collectionPath(level, kind), query));
    return Page!Json(items(reply.content), toCount(reply.pageCount), toCount(reply.entityCount),
      reply.link.canFind("rel='next'") || reply.link.canFind(`rel="next"`));
  }

  Document!Json get(Level level, Kind kind, string name, string ifNoneMatch, string ifMatch) {
    auto reply = _sap.send(SapRequest(Verb.get, itemPath(level, kind, name), null,
        conditions(ifNoneMatch, ifMatch)));
    return Document!Json(reply.etag, reply.status == 304, asObject(reply.content));
  }

  ChangeResult create(Level level, Kind kind, Json item, string includeMetadata) {
    const name = nameOf(kind, item);
    return toResult(name, change(Verb.post, collectionPath(level, kind), item, metadataQuery(includeMetadata)));
  }

  ChangeResult[] createAll(Level level, Kind kind, Json[] items, string includeMetadata) {
    return bulk(Verb.post, level, kind, items, metadataQuery(includeMetadata));
  }

  ChangeResult update(Level level, Kind kind, Json item) {
    const name = nameOf(kind, item);
    return toResult(name, change(Verb.put, collectionPath(level, kind), item));
  }

  ChangeResult[] updateAll(Level level, Kind kind, Json[] items) {
    return bulk(Verb.put, level, kind, items, null);
  }

  void patch(Level level, Kind kind, Json changes) {
    nameOf(kind, changes);
    change(Verb.patch, collectionPath(level, kind), changes);
  }

  Removed remove(Level level, Kind kind, string name) {
    return toRemoved(change(Verb.delete_, itemPath(level, kind, name)));
  }

  RemovedList removeAll(Level level, Kind kind, string[] names) {
    foreach (name; names) checkName(name);
    auto content = asObject(change(Verb.delete_, collectionPath(level, kind), Json.undefined,
        [Field("$filter", nameIn(names))]).content);
    return RemovedList(content["Count"].opt!int, items(content["Summary"])
        .map!(i => RemovedItem(i["name"].opt!string, i["status"].opt!string, i["reason"].opt!string)).array);
  }

  // --- labels ---

  Label[] labels(Level level, Kind kind, string name) {
    return items(_sap.send(SapRequest(Verb.get, labelsPath(level, kind, name))).content)
      .map!(l => Label(l["key"].opt!string, items(l["values"]).map!(v => v.opt!string).array)).array;
  }

  void setLabels(Level level, Kind kind, string name, Label[] labels) {
    change(Verb.put, labelsPath(level, kind, name), toJson(labels));
  }

  void addLabels(Level level, Kind kind, string name, Label[] labels) {
    patchLabels(level, kind, name, "ADD", labels);
  }

  /// The schema of SAP calls this action `REMOVE`, but the texts and all examples `DELETE`.
  void removeLabels(Level level, Kind kind, string name, Label[] labels) {
    patchLabels(level, kind, name, "DELETE", labels);
  }

  // --- certificates ---

  ChangeResult generateCertificate(Level level, CertificateRequest request, bool renew) {
    enforceRequest(request.commonName.length > 0, "'commonName' is required");
    enforceRequest(["DAYS", "MONTHS", "YEARS"].canFind(request.validityUnit),
      "'validityUnit' must be DAYS, MONTHS or YEARS");
    enforceRequest(request.validity > 0, "'validity' must be at least 1");

    auto attributes = Json([
      "CN": Json(request.commonName),
      "Validity": Json(["TimeUnit": Json(request.validityUnit), "Value": Json(request.validity)]),
      "AutomaticRenew": Json(request.automaticRenew)
    ]);
    if (request.password.length) attributes["Password"] = request.password;
    if (request.csr.length) attributes["CSR"] = request.csr;
    auto content = Json(["Name": Json(checkName(request.name)), "Attributes": attributes]);
    if (request.type.length) content["Type"] = request.type;
    return renew
      ? update(level, Kind.certificate, content)
      : create(level, Kind.certificate, content, null);
  }

  PublicKey[] publicKeys(Level level, string name) {
    return items(_sap.send(SapRequest(Verb.get, itemPath(level, Kind.certificate, name) ~ "/publicKeys")).content)
      .map!(k => PublicKey(k["Alias"].opt!string, k["Content"].opt!string, k["SubjectDN"].opt!string)).array;
  }

  // --- trust ---

  SamlMetadata samlMetadata() {
    return SamlMetadata(asObject(_sap.send(SapRequest(Verb.get, "/v1/saml2Metadata")).content)["idpMetadata"].opt!string);
  }

  TrustCertificate trustCertificate(bool passive) {
    return toTrust(_sap.send(SapRequest(Verb.get, trustPath(passive))));
  }

  TrustCertificate renewTrustCertificate(bool passive) {
    return toTrust(change(Verb.post, trustPath(passive)));
  }

  Removed removePassiveTrustCertificate() {
    return toRemoved(change(Verb.delete_, trustPath(true)));
  }

  TrustCertificatePair rotateTrustCertificates() {
    auto content = asObject(change(Verb.post, "/v1/saml2Metadata/rotateCertificate").content);
    return TrustCertificatePair(content["activeCertificate"].opt!string, content["passiveCertificate"].opt!string);
  }

  void resetIdentityCache() {
    change(Verb.delete_, "/maintenance/v1/caches/ias");
  }

private:

  Lookup lookup(string path, LookupOptions options) {
    Field[] query;
    query.add("$includeMetadata", options.includeMetadata);
    if (options.skipCredentials) query.add("$skipCredentials", "true");
    if (options.skipTokenRetrieval) query.add("$skipTokenRetrieval", "true");
    auto reply = _sap.send(SapRequest(Verb.get, path, query, toHeaders(options)));
    return toLookup(reply);
  }

  ChangeResult[] bulk(Verb verb, Level level, Kind kind, Json[] items, Field[] query) {
    enforceRequest(items.length > 0, "The list is empty");
    foreach (item; items) nameOf(kind, item);
    return .items(change(verb, collectionPath(level, kind), Json(items), query).content)
      .map!(r => ChangeResult(r["name"].opt!string, r["status"].opt!int, r["etag"].opt!string,
          r["cause"].opt!string, asObject(r["$metadata"]))).array;
  }

  void patchLabels(Level level, Kind kind, string name, string action, Label[] labels) {
    change(Verb.patch, labelsPath(level, kind, name),
      Json(["action": Json(action), "labels": toJson(labels)]));
  }

  /// All requests that modify something go through here.
  SapReply change(Verb verb, string path, Json content = Json.undefined, Field[] query = null) {
    if (_readOnly) throw new DestinationException(ErrorKind.forbidden, "The adapter is read-only");
    return _sap.send(SapRequest(verb, path, query, null, content));
  }
}

private @safe:

string collectionPath(Level level, Kind kind) {
  static immutable string[3] names = ["Destinations", "Certificates", "DestinationFragments"];
  return (level == Level.subaccount ? "/v1/subaccount" : "/v1/instance") ~ names[kind];
}

string itemPath(Level level, Kind kind, string name) {
  return collectionPath(level, kind) ~ "/" ~ urlEncode(checkName(name));
}

string labelsPath(Level level, Kind kind, string name) {
  return itemPath(level, kind, name) ~ "/labels";
}

string trustPath(bool passive) {
  return passive ? "/v1/saml2Metadata/certificate/passive" : "/v1/saml2Metadata/certificate";
}

void add(ref Field[] fields, string name, string value) {
  if (value.length) fields ~= Field(name, value);
}

void addHeader(ref Field[] headers, string header, string option, string value) {
  if (value.length) headers ~= Field(header, checkHeader(value, option));
}

Field[] metadataQuery(string includeMetadata) {
  Field[] query;
  query.add("$includeMetadata", includeMetadata);
  return query;
}

Field[] conditions(string ifNoneMatch, string ifMatch) {
  Field[] headers;
  headers.addHeader("If-None-Match", "ifNoneMatch", ifNoneMatch);
  headers.addHeader("If-Match", "ifMatch", ifMatch);
  return headers;
}

Field[] toHeaders(LookupOptions o) {
  import std.algorithm.sorting : sort;
  import std.ascii : isAlphaNum;
  import std.utf : byCodeUnit;

  Field[] h = conditions(o.ifNoneMatch, o.ifMatch);
  h.addHeader("X-user-token", "userToken", o.userToken);
  h.addHeader("X-tenant", "tenant", o.tenant);
  h.addHeader("X-subject-token", "subjectToken", o.subjectToken);
  h.addHeader("X-subject-token-type", "subjectTokenType", o.subjectTokenType);
  h.addHeader("X-actor-token", "actorToken", o.actorToken);
  h.addHeader("X-actor-token-type", "actorTokenType", o.actorTokenType);
  h.addHeader("X-samlAssertion", "samlAssertion", o.samlAssertion);
  h.addHeader("X-refresh-token", "refreshToken", o.refreshToken);
  h.addHeader("X-code", "code", o.code);
  h.addHeader("X-redirect-uri", "redirectUri", o.redirectUri);
  h.addHeader("X-code-verifier", "codeVerifier", o.codeVerifier);
  h.addHeader("X-client-assertion", "clientAssertion", o.clientAssertion);
  h.addHeader("X-client-assertion-type", "clientAssertionType", o.clientAssertionType);
  h.addHeader("X-client-assertion-destination-name", "clientAssertionDestination", o.clientAssertionDestination);

  enforceRequest(o.fragments.all!(f => f.length && !f.canFind(',')), "Invalid fragment name");
  h.addHeader("X-fragment-name", "fragments", o.fragments.join(","));
  if (o.fragmentOptional) h ~= Field("X-fragment-optional", "true");

  enforceRequest(o.chain.length || !o.chainVariables.length, "'chainVariables' needs 'chain'");
  h.addHeader("X-chain-name", "chain", o.chain);
  foreach (name; o.chainVariables.keys.sort) {
    enforceRequest(name.length && name.byCodeUnit.all!(c => c.isAlphaNum || c == '-' || c == '_' || c == '.'),
      "Invalid name of a chain variable");
    h.addHeader("X-chain-var-" ~ name, "chainVariables", o.chainVariables[name]);
  }
  return h;
}

/// Returns the name of a configuration, which SAP expects in the body.
string nameOf(Kind kind, Json item) {
  const field = kind == Kind.fragment ? "FragmentName" : "Name";
  enforceRequest(item.type == Json.Type.object && item[field].type == Json.Type.string, "'" ~ field ~ "' is required");
  return checkName(item[field].get!string);
}

Json asObject(Json content) {
  return content.type == Json.Type.object ? content : Json.emptyObject;
}

Json[] items(Json content) {
  return content.type == Json.Type.array ? content.get!(Json[]) : null;
}

int toCount(string header) {
  try return header.length ? header.to!int : 0;
  catch (Exception) return 0;
}

Json toJson(Label[] labels) {
  enforceRequest(labels.all!(l => l.key.length > 0), "Each label needs a 'key'");
  return serializeToJson(labels);
}

ChangeResult toResult(string name, SapReply reply) {
  return ChangeResult(name, reply.status, reply.etag, null, asObject(asObject(reply.content)["$metadata"]));
}

Removed toRemoved(SapReply reply) {
  return Removed(asObject(reply.content)["Count"].opt!int);
}

/// SAP escapes the line breaks of these certificates twice.
string toPem(Json value) {
  return value.opt!string.replace(`\n`, "\n");
}

TrustCertificate toTrust(SapReply reply) {
  return TrustCertificate(toPem(asObject(reply.content)["certificate"]));
}

Lookup toLookup(SapReply reply) {
  Lookup result;
  result.etag = reply.etag;
  result.notModified = reply.status == 304;
  auto content = asObject(reply.content);
  auto owner = asObject(content["owner"]);
  result.owner = Owner(owner["SubaccountId"].opt!string, owner["InstanceId"].opt!string);
  result.destination = Destination.fromJson(asObject(content["destinationConfiguration"]));
  foreach (c; items(content["certificates"])) result.certificates ~= Certificate.fromJson(asObject(c));
  foreach (t; items(content["authTokens"])) {
    auto header = asObject(t["http_header"]);
    result.tokens ~= AuthToken(t["type"].opt!string, t["value"].opt!string, header["key"].opt!string,
      header["value"].opt!string, toSeconds(t["expires_in"]), t["scope"].opt!string,
      t["refresh_token"].opt!string, t["issued_token_type"].opt!string, t["error"].opt!string);
  }
  return result;
}

/// SAP documents the lifetime as text.
long toSeconds(Json value) {
  if (value.type == Json.Type.int_) return value.get!long;
  try return value.type == Json.Type.string ? value.get!string.to!long : 0;
  catch (Exception) return 0;
}

unittest {
  import std.exception : assertThrown, collectException;

  static class FakeGateway : IDestinationGateway {
    SapRequest last;
    SapReply reply;
    @safe SapReply send(SapRequest request) { last = request; return reply; }
  }

  auto sap = new FakeGateway;
  auto service = new DestinationService(sap);

  // every level and kind has its own endpoint
  sap.reply = SapReply(200, Json.emptyObject);
  service.get(Level.subaccount, Kind.destination, "a b", null, null);
  assert(sap.last.path == "/v1/subaccountDestinations/a%20b");
  service.get(Level.instance, Kind.certificate, "c.pem", null, null);
  assert(sap.last.path == "/v1/instanceCertificates/c.pem");
  service.labels(Level.instance, Kind.fragment, "f");
  assert(sap.last.path == "/v1/instanceDestinationFragments/f/labels");

  // lookup options become headers
  LookupOptions options;
  options.userToken = "jwt";
  options.fragments = ["f1", "f2@instance"];
  options.chain = "c";
  options.chainVariables = ["x": "1"];
  options.skipCredentials = true;
  service.consume("d", "", options);
  assert(sap.last.path == "/v2/destinations/d@instance");
  assert(sap.last.query == [Field("$skipCredentials", "true")]);
  assert(sap.last.headers == [Field("X-user-token", "jwt"), Field("X-fragment-name", "f1,f2@instance"),
      Field("X-chain-name", "c"), Field("X-chain-var-x", "1")]);

  // the answer of "Find a destination"
  sap.reply = SapReply(200, parseJsonString(`{
    "owner": {"SubaccountId": "s", "InstanceId": null},
    "destinationConfiguration": {"Name": "d", "Type": "HTTP", "URL": "https://t", "URL.headers.apikey": "k"},
    "authTokens": [{"type": "Bearer", "value": "v", "expires_in": "3600",
      "http_header": {"key": "Authorization", "value": "Bearer v"}}]}`));
  auto found = service.find("d", LookupOptions.init);
  assert(found.owner == Owner("s", "") && found.destination.url == "https://t");
  assert(found.tokens[0].expiresIn == 3600);
  assert(found.headers == ["Authorization": "Bearer v", "apikey": "k"]);
  sap.reply.content = parseJsonString(`{"authTokens": [{"type": "", "value": "", "error": "no"}]}`);
  assertThrown!DestinationException(service.find("d", LookupOptions.init).headers);

  // validation
  options = LookupOptions.init;
  options.userToken = "a\r\nX-Evil: 1";
  assertThrown!DestinationException(service.find("d", options));
  assertThrown!DestinationException(service.find("../subaccountDestinations", LookupOptions.init));
  assertThrown!DestinationException(service.consume("d", "elsewhere", LookupOptions.init));
  assertThrown!DestinationException(service.create(Level.instance, Kind.fragment, Json(["Name": Json("x")]), null));

  // read-only mode still allows lookups
  sap.last = SapRequest.init;
  auto readOnly = new DestinationService(sap, true);
  auto e = collectException!DestinationException(readOnly.remove(Level.instance, Kind.destination, "d"));
  assert(e.kind == ErrorKind.forbidden && sap.last.path is null);
  readOnly.find("d", LookupOptions.init);
}
