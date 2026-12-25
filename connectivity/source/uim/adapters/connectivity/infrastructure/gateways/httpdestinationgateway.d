/// HTTPS client for the Destination service with OAuth 2.0 client credentials.
module uim.adapters.connectivity.infrastructure.gateways.httpdestinationgateway;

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

import uim.adapters.connectivity.domain.enumerations.errorkind;
import uim.adapters.connectivity.domain.exceptions.destinationexception;
import uim.adapters.connectivity.domain.types.message;
import uim.adapters.connectivity.infrastructure.configuration.binding;
import uim.adapters.connectivity.ports.gateways.destinationgateway;

struct HttpOptions {
  string caFile; /// trusted certificate authorities in PEM format
  Duration connectTimeout = 10.seconds;
  Duration readTimeout = 60.seconds;
}

/// Larger answers are refused, so that they cannot exhaust the memory.
private enum size_t maxResponseBytes = 64 * 1024 * 1024;

/// Documented limit of the Destination service.
private enum size_t maxUrlLength = 4000;

class HttpDestinationGateway : IDestinationGateway {
  private {
    Credentials _credentials;
    HTTPClientSettings _reading;
    HTTPClientSettings _writing;
    HTTPClientSettings _authenticating;
    TaskMutex _tokenLock;
    string _token;
    MonoTime _tokenExpiry;
  }

@safe:

  this(Credentials credentials, HttpOptions options) {
    _credentials = credentials;
    _reading = clientSettings(options);
    // vibe.d repeats a request if a reused connection breaks. Without reuse nothing is created twice.
    _writing = clientSettings(options);
    _writing.defaultKeepAliveTimeout = Duration.zero;
    _authenticating = clientSettings(options, credentials.certificate, credentials.privateKey);
    _authenticating.defaultKeepAliveTimeout = Duration.zero;
    _tokenLock = new TaskMutex;
  }

  SapReply send(SapRequest request) {
    auto token = accessToken();
    auto answer = exchange(request, token);
    if (answer.reply.status == 401) { // expired early or revoked
      forget(token);
      answer = exchange(request, accessToken());
    }
    const status = answer.reply.status;
    if (status != 304 && (status < 200 || status > 299)) throw toException(answer);
    return answer.reply;
  }

private:

  struct Answer {
    SapReply reply;
    string error; /// text of a failure
    string retryAfter;
    bool unknownRoute;
  }

  Answer exchange(SapRequest request, string token) {
    auto url = _credentials.baseUrl ~ request.path;
    if (request.query.length)
      url ~= "?" ~ request.query.map!(p => p.name ~ "=" ~ urlEncode(p.value)).join("&");
    enforceRequest(url.length <= maxUrlLength, "The request is too long for SAP, use fewer names or a shorter filter");

    return perform(url, request.verb == Verb.get ? _reading : _writing, (scope HTTPClientRequest req) @safe {
      req.method = toMethod(request.verb);
      foreach (h; request.headers) req.headers[h.name] = h.value;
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

    auto answer = perform(_credentials.authUrl ~ "/oauth/token", _authenticating, (scope HTTPClientRequest req) @safe {
      req.method = HTTPMethod.POST;
      req.headers["Accept"] = "application/json";
      if (!_credentials.usesCertificate)
        req.headers["Authorization"] = basicAuth(_credentials.clientId, _credentials.clientSecret);
      req.writeFormBody(["grant_type": "client_credentials", "client_id": _credentials.clientId]);
    });
    auto content = answer.reply.content;
    const token = content.type == Json.Type.object ? content["access_token"].opt!string : null;
    if (answer.reply.status != 200 || !token.length) {
      logError("SAP token endpoint answered %s", answer.reply.status);
      throw new DestinationException(ErrorKind.upstream, "SAP did not issue an access token", answer.reply.status);
    }
    // renew a minute early, but use short-lived tokens for at least half of their time
    const lifetime = content["expires_in"].opt!long(600);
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
        answer.reply.status = res.statusCode;
        answer.reply.etag = res.headers.get("ETag", null);
        answer.reply.link = res.headers.get("Link", null);
        answer.reply.pageCount = res.headers.get("Page-Count", null);
        answer.reply.entityCount = res.headers.get("Entity-Count", null);
        answer.retryAfter = res.headers.get("Retry-After", null);
        answer.unknownRoute = res.headers.get("X-Cf-RouterError", null) == "unknown_route";
        parseContent(answer, res.bodyReader.readAllUTF8(false, maxResponseBytes));
      }, settings);
    } catch (DestinationException e) {
      throw e;
    } catch (ReadTimeoutException) {
      throw new DestinationException(ErrorKind.timeout, "SAP did not answer in time");
    } catch (Exception e) {
      logError("Request to SAP failed: %s", e.msg);
      throw new DestinationException(ErrorKind.unavailable, "SAP could not be reached");
    }
    return answer;
  }

  static DestinationException toException(Answer a) {
    const status = a.reply.status;
    DestinationException error(ErrorKind kind, string message) {
      return new DestinationException(kind, a.error.length ? message ~ ": " ~ a.error : message, status, a.retryAfter);
    }

    if (a.unknownRoute) return error(ErrorKind.unavailable, "The Destination service is not available");
    switch (status) {
      case 401, 403:
        logWarn("SAP rejected the credentials with status %s", status);
        return error(ErrorKind.upstream, "SAP rejected the credentials");
      case 404: return error(ErrorKind.notFound, "Not found at SAP");
      case 409: return error(ErrorKind.conflict, "Conflict at SAP");
      case 412: return error(ErrorKind.preconditionFailed, "Changed at SAP");
      case 429: return error(ErrorKind.rateLimited, "Too many requests to SAP");
      case 503: return error(ErrorKind.unavailable, "The Destination service is not available");
      case 504: return error(ErrorKind.timeout, "SAP reported a timeout");
      default:
        return status >= 400 && status < 500
          ? error(ErrorKind.badRequest, "SAP rejected the request")
          : error(ErrorKind.upstream, "SAP answered with status " ~ status.to!string);
    }
  }

  /// Errors are `{"ErrorMessage": "..."}` or plain text, both occur for the same endpoint.
  static void parseContent(ref Answer answer, string text) {
    import std.string : strip;

    text = text.strip;
    const failed = answer.reply.status >= 400;
    if (!text.length) return;
    try answer.reply.content = parseJsonString(text);
    catch (Exception) {
      if (!failed)
        throw new DestinationException(ErrorKind.upstream, "SAP did not answer with JSON", answer.reply.status);
      if (text[0] != '<' && text.length <= 500) answer.error = text; // no error pages of proxies
      return;
    }
    if (failed) answer.error = messageOf(answer.reply.content);
  }
}

private @safe:

HTTPClientSettings clientSettings(HttpOptions options, string certificate = null, string privateKey = null) {
  auto settings = new HTTPClientSettings;
  settings.connectTimeout = options.connectTimeout;
  settings.readTimeout = options.readTimeout;
  const caFile = options.caFile;
  // vibe.d does not check server certificates unless told to.
  settings.tlsContextSetup = (TLSContext context) @safe nothrow {
    try {
      context.peerValidationMode = TLSPeerValidationMode.trustedCert;
      context.useTrustedCertificateFile(caFile);
      if (certificate.length) useClientCertificate(context, certificate, privateKey);
    } catch (Exception e)
      logError("Cannot set up TLS: %s", e.msg); // the handshake fails then
  };
  return settings;
}

/// OpenSSL reads certificates only from files. This one is private and exists just for a moment.
void useClientCertificate(TLSContext context, string certificate, string privateKey) {
  import std.file : remove, write;

  const path = createPrivateFile();
  scope (exit) path.remove;
  path.write(certificate ~ "\n" ~ privateKey ~ "\n");
  context.useCertificateChainFile(path);
  context.usePrivateKeyFile(path);
}

/// Creates an empty file that only the current user can read.
string createPrivateFile() @trusted {
  import core.sys.posix.stdlib : mkstemp;
  import core.sys.posix.unistd : close;
  import std.exception : errnoEnforce;
  import std.file : tempDir;
  import std.path : buildPath;

  auto path = (buildPath(tempDir, "uim-connectivity-XXXXXX") ~ '\0').dup;
  const descriptor = mkstemp(path.ptr);
  errnoEnforce(descriptor >= 0, "Cannot create a temporary file");
  close(descriptor);
  return path[0 .. $ - 1].idup;
}

HTTPMethod toMethod(Verb verb) {
  final switch (verb) {
    case Verb.get: return HTTPMethod.GET;
    case Verb.post: return HTTPMethod.POST;
    case Verb.put: return HTTPMethod.PUT;
    case Verb.patch: return HTTPMethod.PATCH;
    case Verb.delete_: return HTTPMethod.DELETE;
  }
}

string basicAuth(string user, string password) {
  import std.base64 : Base64;
  import std.string : representation;

  return "Basic " ~ Base64.encode((user ~ ":" ~ password).representation).to!string;
}

string messageOf(Json content) {
  if (content.type == Json.Type.string) return content.get!string;
  if (content.type != Json.Type.object) return null;
  foreach (field; ["ErrorMessage", "error_description", "message", "error"])
    if (content[field].type == Json.Type.string) return content[field].get!string;
  return null;
}

unittest {
  assert(messageOf(parseJsonString(`{"ErrorMessage": "Duplicate key"}`)) == "Duplicate key");
  assert(messageOf(Json("Not Found")) == "Not Found");
  assert(messageOf(Json.undefined) is null);
  assert(basicAuth("a", "b") == "Basic YTpi");
}
