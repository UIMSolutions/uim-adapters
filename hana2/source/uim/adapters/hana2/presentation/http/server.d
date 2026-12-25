/// Router with authentication and uniform JSON errors.
module uim.adapters.hana2.presentation.http.server;

import vibe.core.log : logError, logException;
import vibe.data.json;
import vibe.http.common : HTTPStatusException;
import vibe.http.router;
import vibe.http.server;
import vibe.http.status;
import vibe.web.rest;

import uim.adapters.hana2.domain.enumerations.errorkind;
import uim.adapters.hana2.domain.exceptions.hana2exception;
import uim.adapters.hana2.infrastructure.security.apikey;
import uim.adapters.hana2.ports.services.hana2service;
import uim.adapters.hana2.presentation.rest.api;
import uim.adapters.hana2.presentation.rest.controller;

/// An empty `apiKey` disables authentication.
URLRouter createRouter(IHana2Service service, string apiKey) @safe {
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
  router.registerRestInterface!IHana2Api(new Hana2Controller(service), settings);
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
    case ErrorKind.unavailable: return HTTPStatus.serviceUnavailable;
    case ErrorKind.timeout: return HTTPStatus.gatewayTimeout;
    case ErrorKind.internal: return HTTPStatus.internalServerError;
  }
}

void writeException(HTTPServerResponse res, Exception e, HTTPStatus status) {
  if (auto he = cast(Hana2Exception) e) {
    status = toStatus(he.kind);
    if (status >= 500) logError("Database error %s [%s]: %s", he.nativeCode, he.sqlState, he.msg);
    writeError(res, status, he.msg, he.sqlState, he.nativeCode);
  } else if (status < 500) {
    writeError(res, status, e.msg);
  } else {
    logException(e, "Request failed");
    writeError(res, status, "Internal error"); // details stay in the log
  }
}

void writeError(HTTPServerResponse res, HTTPStatus status, string message,
  string sqlState = null, int nativeCode = 0) {
  auto error = Json.emptyObject;
  error["status"] = cast(int) status;
  error["message"] = message;
  if (sqlState.length) {
    error["sqlState"] = sqlState;
    error["nativeCode"] = nativeCode;
  }
  res.writeJsonBody(Json(["error": error]), cast(int) status);
}
