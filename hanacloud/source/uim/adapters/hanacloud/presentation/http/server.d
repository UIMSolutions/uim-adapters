/// Router with authentication and uniform JSON errors.
module uim.adapters.hanacloud.presentation.http.server;

import vibe.core.log : logException;
import vibe.data.json;
import vibe.http.router;
import vibe.http.server;
import vibe.http.status;
import vibe.web.rest;

import uim.adapters.hanacloud.domain.enumerations.errorkind;
import uim.adapters.hanacloud.domain.exceptions.hanacloudexception;
import uim.adapters.hanacloud.infrastructure.security.apikey;
import uim.adapters.hanacloud.ports.services.hanacloudservice;
import uim.adapters.hanacloud.presentation.rest.api;
import uim.adapters.hanacloud.presentation.rest.controller;

/// An empty `apiKey` disables authentication.
URLRouter createRouter(IHanaCloudService service, string apiKey) @safe {
  auto router = new URLRouter;
  if (apiKey.length)
    router.any("*", (HTTPServerRequest req, HTTPServerResponse res) @safe {
      if (req.requestPath.toString == "/api/v1/health") return;
      if (isAuthorized(req.headers.get("Authorization", null), apiKey)) return;
      res.headers["WWW-Authenticate"] = "Bearer";
      writeError(res, HTTPStatus.unauthorized, "Missing or invalid API key");
    });

  auto settings = new RestInterfaceSettings;
  settings.errorHandler = (HTTPServerRequest req, HTTPServerResponse res, RestErrorInformation info) @safe {
    writeException(res, info.exception, info.statusCode);
  };
  router.registerRestInterface!IHanaCloudApi(new HanaCloudController(service), settings);
  return router;
}

/// Handles errors outside of the REST interface, such as unknown paths.
void writeErrorPage(HTTPServerRequest req, HTTPServerResponse res, HTTPServerErrorInfo error) @safe {
  writeError(res, cast(HTTPStatus) error.code, error.message);
}

private @safe:

HTTPStatus toStatus(ErrorKind kind) {
  final switch (kind) {
    case ErrorKind.badRequest: return HTTPStatus.badRequest;
    case ErrorKind.forbidden: return HTTPStatus.forbidden;
    case ErrorKind.notFound: return HTTPStatus.notFound;
    case ErrorKind.conflict: return HTTPStatus.conflict;
    case ErrorKind.rateLimited: return HTTPStatus.tooManyRequests;
    case ErrorKind.notConfigured: return HTTPStatus.notImplemented;
    case ErrorKind.upstream: return HTTPStatus.badGateway;
    case ErrorKind.unavailable: return HTTPStatus.serviceUnavailable;
    case ErrorKind.timeout: return HTTPStatus.gatewayTimeout;
  }
}

void writeException(HTTPServerResponse res, Exception e, HTTPStatus status) {
  if (auto he = cast(HanaCloudException) e) {
    if (he.retryAfter.length) res.headers["Retry-After"] = he.retryAfter;
    writeError(res, toStatus(he.kind), he.msg, he.upstreamStatus);
  } else if (status < 500) {
    writeError(res, status, e.msg);
  } else {
    logException(e, "Request failed");
    writeError(res, status, "Internal error"); // details stay in the log
  }
}

void writeError(HTTPServerResponse res, HTTPStatus status, string message, int upstreamStatus = 0) {
  auto error = Json.emptyObject;
  error["status"] = cast(int) status;
  error["message"] = message;
  if (upstreamStatus) error["upstreamStatus"] = upstreamStatus;
  res.writeJsonBody(Json(["error": error]), cast(int) status);
}
