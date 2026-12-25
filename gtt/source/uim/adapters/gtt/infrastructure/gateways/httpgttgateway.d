/// HTTPS client for the SAP APIs with Basic authentication or OAuth 2.0 client credentials.
module uim.adapters.gtt.infrastructure.gateways.httpgttgateway;

import std.algorithm.iteration : map;
import std.array : join;
import std.conv : to;
import std.string : representation;

import core.time : Duration, MonoTime, seconds;

import vibe.core.log : logError, logWarn;
import vibe.core.net : ReadTimeoutException;
import vibe.core.sync : TaskMutex;
import vibe.data.json;
import vibe.http.client;
import vibe.stream.tls : TLSContext, TLSPeerValidationMode;
import vibe.textfilter.urlencode : urlEncode;

import uim.adapters.gtt.domain.enumerations.errorkind;
import uim.adapters.gtt.domain.exceptions.gttexception;
import uim.adapters.gtt.domain.types.message;
import uim.adapters.gtt.ports.gateways.gttgateway;

struct GttCredentials {
  string baseUrl; /// without a slash at the end
  string user; /// or client ID
  string password; /// or client secret
  string tokenUrl; /// empty: Basic authentication
}

struct HttpOptions {
  string caFile; /// trusted certificate authorities in PEM format
  Duration connectTimeout = 10.seconds;
  Duration readTimeout = 120.seconds;
  size_t maxResponseBytes = 64 * 1024 * 1024; /// larger answers are refused, they are kept in memory
}

class HttpGttGateway : IGttGateway {
  private {
    GttCredentials _credentials;
    size_t _maxResponseBytes;
    HTTPClientSettings _reading;
    HTTPClientSettings _writing;
    TaskMutex _tokenLock;
    string _token;
    MonoTime _tokenExpiry;
  }

@safe:

  this(GttCredentials credentials, HttpOptions options) {
    _credentials = credentials;
    _maxResponseBytes = options.maxResponseBytes;
    _reading = clientSettings(options);
    _writing = clientSettings(options);
    // vibe.d repeats a request if a reused connection breaks. Without reuse no event is posted twice.
    _writing.defaultKeepAliveTimeout = Duration.zero;
    _tokenLock = new TaskMutex;
  }

  GttReply send(GttRequest request) {
    Answer answer;
    if (!_credentials.tokenUrl.length)
      answer = exchange(request, basicAuth(_credentials.user, _credentials.password));
    else {
      auto token = accessToken();
      answer = exchange(request, "Bearer " ~ token);
      if (answer.status == 401) { // expired early or revoked
        if (_token == token) _token = null; // another task may already have renewed it
        answer = exchange(request, "Bearer " ~ accessToken());
      }
    }
    if (answer.status < 200 || answer.status > 299) throw toException(answer);
    return GttReply(answer.status, answer.contentType, answer.content);
  }

private:

  struct Answer {
    int status;
    string contentType;
    immutable(ubyte)[] content;
    string retryAfter;
  }

  Answer exchange(GttRequest request, string authorization) {
    auto url = _credentials.baseUrl ~ request.path;
    if (request.query.length)
      url ~= "?" ~ request.query.map!(p => p.name ~ "=" ~ urlEncode(p.value)).join("&");

    return perform(url, request.verb == Verb.get ? _reading : _writing, (scope HTTPClientRequest req) @safe {
      req.method = request.verb == Verb.get ? HTTPMethod.GET : HTTPMethod.POST;
      req.headers["Authorization"] = authorization;
      req.headers["Accept"] = request.accept;
      foreach (h; request.headers) req.headers[h.name] = h.value;
      if (request.contentType.length) req.writeBody(request.content.representation, request.contentType);
    });
  }

  /// Returns the cached token or fetches a new one. Concurrent requests share one fetch.
  string accessToken() {
    _tokenLock.lock();
    scope (exit) _tokenLock.unlock();
    if (_token.length && MonoTime.currTime < _tokenExpiry) return _token;

    auto answer = perform(_credentials.tokenUrl, _writing, (scope HTTPClientRequest req) @safe {
      req.method = HTTPMethod.POST;
      req.headers["Authorization"] = basicAuth(_credentials.user, _credentials.password);
      req.headers["Accept"] = "application/json";
      req.writeFormBody(["grant_type": "client_credentials"]);
    });
    auto content = tryJson(answer.content);
    const token = content.type == Json.Type.object ? content["access_token"].opt!string : null;
    if (answer.status != 200 || !token.length) {
      logError("SAP token endpoint answered %s", answer.status);
      throw new GttException(ErrorKind.upstream, "SAP did not issue an access token", answer.status);
    }
    // renew a minute early, but use short-lived tokens for at least half of their time
    const lifetime = lifetimeOf(content["expires_in"]);
    _token = token;
    _tokenExpiry = MonoTime.currTime + (lifetime > 120 ? lifetime - 60 : lifetime / 2).seconds;
    return _token;
  }

  Answer perform(string url, HTTPClientSettings settings, scope void delegate(scope HTTPClientRequest) @safe fill) {
    Answer answer;
    try {
      requestHTTP(url, (scope HTTPClientRequest req) { fill(req); }, (scope HTTPClientResponse res) {
        answer.status = res.statusCode;
        answer.contentType = res.headers.get("Content-Type", null);
        answer.retryAfter = res.headers.get("Retry-After", null);
        answer.content = readBody(res);
      }, settings);
    } catch (GttException e) {
      throw e;
    } catch (ReadTimeoutException) {
      throw new GttException(ErrorKind.timeout, "SAP did not answer in time");
    } catch (Exception e) {
      logError("Request to SAP failed: %s", e.msg);
      throw new GttException(ErrorKind.unavailable, "SAP could not be reached");
    }
    return answer;
  }

  immutable(ubyte)[] readBody(scope HTTPClientResponse res) {
    import std.algorithm.comparison : min;
    import std.array : appender;

    auto result = appender!(immutable(ubyte)[]);
    auto buffer = new ubyte[](16 * 1024);
    auto reader = res.bodyReader;
    while (!reader.empty) {
      const n = cast(size_t) min(reader.leastSize, buffer.length);
      if (result[].length + n > _maxResponseBytes)
        throw new GttException(ErrorKind.upstream, "The answer of SAP is too large", res.statusCode);
      reader.read(buffer[0 .. n]);
      result.put(buffer[0 .. n]);
    }
    return result[];
  }

  static GttException toException(Answer a) {
    const text = messageOf(tryJson(a.content));
    GttException error(ErrorKind kind, string message) {
      return new GttException(kind, text.length ? message ~ ": " ~ text : message, a.status, a.retryAfter);
    }

    switch (a.status) {
      case 401, 403:
        logWarn("SAP rejected the credentials of the adapter with status %s", a.status);
        return error(ErrorKind.upstream, "SAP rejected the credentials or the authorization of the adapter");
      case 404, 410: return error(ErrorKind.notFound, "Not found at SAP");
      case 409: return error(ErrorKind.conflict, "Conflict at SAP");
      case 429: return error(ErrorKind.rateLimited, "Too many requests to SAP");
      case 503: return error(ErrorKind.unavailable, "The SAP service is not available");
      case 504: return error(ErrorKind.timeout, "SAP reported a timeout");
      default:
        return a.status >= 400 && a.status < 500
          ? error(ErrorKind.badRequest, "SAP rejected the request")
          : error(ErrorKind.upstream, "SAP answered with status " ~ a.status.to!string);
    }
  }
}

private @safe:

HTTPClientSettings clientSettings(HttpOptions options) {
  auto settings = new HTTPClientSettings;
  settings.connectTimeout = options.connectTimeout;
  settings.readTimeout = options.readTimeout;
  const caFile = options.caFile;
  // vibe.d does not check server certificates unless told to.
  settings.tlsContextSetup = (TLSContext context) @safe nothrow {
    try {
      context.peerValidationMode = TLSPeerValidationMode.trustedCert;
      context.useTrustedCertificateFile(caFile);
    } catch (Exception e)
      logError("Cannot load the certificate authorities: %s", e.msg); // the handshake fails then
  };
  return settings;
}

string basicAuth(string user, string password) {
  import std.base64 : Base64;

  return "Basic " ~ Base64.encode((user ~ ":" ~ password).representation).to!string;
}

/// Some token endpoints send the number as a string.
long lifetimeOf(Json expiresIn) {
  if (expiresIn.type == Json.Type.int_) return expiresIn.get!long;
  if (expiresIn.type == Json.Type.string) {
    try return expiresIn.get!string.to!long;
    catch (Exception) {}
  }
  return 600;
}

/// Error pages of proxies are not JSON.
Json tryJson(immutable(ubyte)[] content) {
  try return parseJsonString(() @trusted { return cast(string) content; } ());
  catch (Exception) return Json.undefined;
}

/// Finds the text in `{"message"}`, `{"error": {"message"}}` or OData's `{"error": {"message": {"value"}}}`.
string messageOf(Json content) {
  if (content.type != Json.Type.object) return null;
  foreach (field; ["error_description", "description", "message", "value", "error"]) {
    auto value = content[field];
    if (value.type == Json.Type.string) return value.get!string;
    if (value.type == Json.Type.object)
      if (auto inner = messageOf(value)) return inner;
  }
  return null;
}

unittest {
  assert(messageOf(parseJsonString(`{"error": {"code": null, "message": {"lang": "en", "value": "bad"}}}`)) == "bad");
  assert(messageOf(parseJsonString(`{"error": "invalid", "error_description": "why"}`)) == "why");
  assert(messageOf(Json.undefined) is null);
  assert(basicAuth("a", "b") == "Basic YTpi");
  assert(lifetimeOf(Json("1500")) == 1500 && lifetimeOf(Json(3)) == 3 && lifetimeOf(Json.undefined) == 600);
}
