/// HTTPS client for the SAP APIs with OAuth 2.0 client credentials.
module uim.adapters.hanacloud.infrastructure.gateways.httpcloudapi;

import std.algorithm.iteration : map;
import std.array : join;
import std.conv : to;

import core.time : Duration, MonoTime, seconds;

import vibe.core.log : logError, logWarn;
import vibe.core.net : ReadTimeoutException;
import vibe.core.sync : TaskMutex;
import vibe.data.json;
import vibe.http.client;
import vibe.stream.operations : readAllUTF8;
import vibe.stream.tls : TLSContext, TLSPeerValidationMode;
import vibe.textfilter.urlencode : urlEncode;

import uim.adapters.hanacloud.domain.enumerations.errorkind;
import uim.adapters.hanacloud.domain.exceptions.hanacloudexception;
import uim.adapters.hanacloud.domain.types.message;
import uim.adapters.hanacloud.infrastructure.configuration.servicekey;
import uim.adapters.hanacloud.ports.gateways.cloudapi;

/// Larger answers are refused, so that they cannot exhaust the memory.
private enum size_t maxResponseBytes = 64 * 1024 * 1024;

class HttpCloudApi : ICloudApi {
  private {
    CloudCredentials _credentials;
    HTTPClientSettings _reading;
    HTTPClientSettings _writing;
    TaskMutex _tokenLock;
    string _token;
    MonoTime _tokenExpiry;
  }

@safe:

  /// `caFile`: trusted certificate authorities in PEM format.
  this(CloudCredentials credentials, string caFile, Duration connectTimeout = 10.seconds,
    Duration readTimeout = 60.seconds) {
    _credentials = credentials;
    _reading = clientSettings(caFile, connectTimeout, readTimeout);
    _writing = clientSettings(caFile, connectTimeout, readTimeout);
    // vibe.d repeats a request if a reused connection breaks. Without reuse nothing is created twice.
    _writing.defaultKeepAliveTimeout = Duration.zero;
    _tokenLock = new TaskMutex;
  }

  CloudReply send(CloudRequest request) {
    auto token = accessToken();
    auto answer = exchange(request, token);
    if (answer.status == 401) { // expired early or revoked
      forget(token);
      answer = exchange(request, accessToken());
    }
    if (answer.status < 200 || answer.status > 299) throw toException(answer);
    return CloudReply(answer.status, answer.content, answer.location);
  }

private:

  struct Answer {
    int status;
    Json content;
    string location;
    string retryAfter;
    bool unknownRoute;
  }

  Answer exchange(CloudRequest request, string token) {
    auto url = _credentials.baseUrl ~ request.path;
    if (request.query.length)
      url ~= "?" ~ request.query.map!(p => urlEncode(p.name) ~ "=" ~ urlEncode(p.value)).join("&");

    return perform(url, request.verb == Verb.get ? _reading : _writing, (scope HTTPClientRequest req) @safe {
      req.method = toMethod(request.verb);
      req.headers["Authorization"] = "Bearer " ~ token;
      req.headers["Accept"] = "application/json";
      if (request.content.type != Json.Type.undefined) req.writeJsonBody(request.content);
    });
  }

  /// Returns the cached token or fetches a new one. Concurrent requests share one fetch.
  string accessToken() {
    _tokenLock.lock();
    scope (exit) _tokenLock.unlock();
    if (_token.length && MonoTime.currTime < _tokenExpiry) return _token;

    auto answer = perform(_credentials.tokenUrl, _writing, (scope HTTPClientRequest req) @safe {
      req.method = HTTPMethod.POST;
      req.headers["Authorization"] = basicAuth(_credentials.clientId, _credentials.clientSecret);
      req.headers["Accept"] = "application/json";
      req.writeFormBody(["grant_type": "client_credentials"]);
    });
    const token = answer.content.type == Json.Type.object ? answer.content["access_token"].opt!string : null;
    if (answer.status != 200 || !token.length) {
      logError("SAP token endpoint answered %s", answer.status);
      throw new HanaCloudException(ErrorKind.upstream, "SAP did not issue an access token", answer.status);
    }
    // renew a minute early, but use short-lived tokens for at least half of their time
    const lifetime = answer.content["expires_in"].opt!long(600);
    _token = token;
    _tokenExpiry = MonoTime.currTime + (lifetime > 120 ? lifetime - 60 : lifetime / 2).seconds;
    return _token;
  }

  /// Another task may already have renewed the token.
  void forget(string token) {
    if (_token == token) _token = null;
  }

  Answer perform(string url, HTTPClientSettings settings, scope void delegate(scope HTTPClientRequest) @safe fill) {
    Answer answer;
    try {
      requestHTTP(url, (scope HTTPClientRequest req) { fill(req); }, (scope HTTPClientResponse res) {
        answer.status = res.statusCode;
        answer.location = res.headers.get("Location", null);
        answer.retryAfter = res.headers.get("Retry-After", null);
        answer.unknownRoute = res.headers.get("X-Cf-RouterError", null) == "unknown_route";
        answer.content = parseContent(res.bodyReader.readAllUTF8(false, maxResponseBytes), res.statusCode);
      }, settings);
    } catch (HanaCloudException e) {
      throw e;
    } catch (ReadTimeoutException) {
      throw new HanaCloudException(ErrorKind.timeout, "SAP did not answer in time");
    } catch (Exception e) {
      logError("Request to SAP failed: %s", e.msg);
      throw new HanaCloudException(ErrorKind.unavailable, "SAP could not be reached");
    }
    return answer;
  }

  static HanaCloudException toException(Answer a) {
    const text = messageOf(a.content);
    HanaCloudException error(ErrorKind kind, string message) {
      return new HanaCloudException(kind, text.length ? message ~ ": " ~ text : message, a.status, a.retryAfter);
    }

    if (a.unknownRoute) return error(ErrorKind.unavailable, "The SAP service is not available");
    switch (a.status) {
      case 401, 403:
        logWarn("SAP rejected the credentials of the adapter with status %s", a.status);
        return error(ErrorKind.upstream, "SAP rejected the credentials of the adapter");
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

HTTPClientSettings clientSettings(string caFile, Duration connectTimeout, Duration readTimeout) {
  auto settings = new HTTPClientSettings;
  settings.connectTimeout = connectTimeout;
  settings.readTimeout = readTimeout;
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

HTTPMethod toMethod(Verb verb) {
  final switch (verb) {
    case Verb.get: return HTTPMethod.GET;
    case Verb.post: return HTTPMethod.POST;
    case Verb.patch: return HTTPMethod.PATCH;
    case Verb.delete_: return HTTPMethod.DELETE;
  }
}

string basicAuth(string user, string password) {
  import std.base64 : Base64;
  import std.string : representation;

  return "Basic " ~ Base64.encode((user ~ ":" ~ password).representation).to!string;
}

/// Error pages of proxies are not JSON; they only matter if the request succeeded.
Json parseContent(string text, int status) {
  import std.string : strip;

  if (!text.strip.length) return Json.undefined;
  try return parseJsonString(text);
  catch (Exception) {
    if (status < 200 || status > 299) return Json.undefined;
    throw new HanaCloudException(ErrorKind.upstream, "SAP did not answer with JSON", status);
  }
}

/// Finds the text in `{"description"}`, `{"message"}` or `{"error": {"message"}}`.
string messageOf(Json content) {
  if (content.type != Json.Type.object) return null;
  foreach (field; ["description", "message", "error"]) {
    auto value = content[field];
    if (value.type == Json.Type.string) return value.get!string;
    if (value.type == Json.Type.object)
      if (auto inner = messageOf(value)) return inner;
  }
  return null;
}

unittest {
  assert(messageOf(parseJsonString(`{"error": "BadRequest", "description": "no plan"}`)) == "no plan");
  assert(messageOf(parseJsonString(`{"error": {"code": 1, "message": "m"}}`)) == "m");
  assert(messageOf(Json.undefined) is null);
  assert(basicAuth("a", "b") == "Basic YTpi");
}
