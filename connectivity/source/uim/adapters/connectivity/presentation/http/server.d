/// Router with authentication, subscribers and uniform JSON errors.
module uim.adapters.connectivity.presentation.http.server;

import vibe.core.log : logException;
import vibe.data.json;
import vibe.http.router;
import vibe.http.server;
import vibe.http.status;
import vibe.web.rest;

import uim.adapters.connectivity.domain.enumerations.errorkind;
import uim.adapters.connectivity.domain.exceptions.destinationexception;
import uim.adapters.connectivity.infrastructure.security.apikey;
import uim.adapters.connectivity.ports.services.destinationservice;
import uim.adapters.connectivity.presentation.rest.api;
import uim.adapters.connectivity.presentation.rest.controller;

/// Creates the service for the subdomain of a subscriber, or for the own subaccount if it is empty.
alias ServiceFactory = IDestinationService delegate(string subscriber) @safe;

/// Names the subscriber on whose behalf the request is made.
enum subscriberHeader = "X-Subscriber";

/// An empty `apiKey` disables authentication.
URLRouter createRouter(ServiceFactory services, string apiKey) @safe {
  auto router = new URLRouter;
  router.any("*", (HTTPServerRequest req, HTTPServerResponse res) @safe {
    res.headers["Cache-Control"] = "no-store"; // answers contain passwords and tokens
    if (!apiKey.length || req.requestPath.toString == "/api/v1/health") return;
    if (isAuthorized(req.headers.get("Authorization", null), apiKey)) return;
    res.headers["WWW-Authenticate"] = "Bearer";
    writeError(res, HTTPStatus.unauthorized, "Missing or invalid API key");
  });
  router.any("*", new SubscriberDispatcher(services));
  return router;
}

/// Handles errors outside of the REST interface, such as unknown paths.
void writeErrorPage(HTTPServerRequest req, HTTPServerResponse res, HTTPServerErrorInfo error) @safe {
  writeError(res, cast(HTTPStatus) error.code, error.message);
}

private:

/// Each subscriber has its own access token and therefore its own service.
class SubscriberDispatcher : HTTPServerRequestHandler {
  private enum maxSubscribers = 1000;
  private ServiceFactory _services;
  private URLRouter _own;
  private URLRouter[string] _subscribers;

@safe:

  this(ServiceFactory services) {
    _services = services;
    _own = createApiRouter(services(null));
  }

  void handleRequest(HTTPServerRequest req, HTTPServerResponse res) {
    const subscriber = req.headers.get(subscriberHeader, null);
    URLRouter router;
    try router = subscriber.length ? routerOf(subscriber) : _own;
    catch (Exception e) return writeException(res, e, HTTPStatus.internalServerError);
    router.handleRequest(req, res);
  }

  private URLRouter routerOf(string subscriber) {
    if (auto known = subscriber in _subscribers) return *known;
    auto router = createApiRouter(_services(subscriber));
    if (_subscribers.length >= maxSubscribers) _subscribers = null; // costs only new access tokens
    return _subscribers[subscriber] = router;
  }
}

@safe:

URLRouter createApiRouter(IDestinationService service) {
  auto settings = new RestInterfaceSettings;
  settings.errorHandler = (HTTPServerRequest req, HTTPServerResponse res, RestErrorInformation info) @safe {
    writeException(res, info.exception, info.statusCode);
  };
  auto router = new URLRouter;
  router.registerRestInterface!IDestinationServiceApi(new DestinationServiceController(service), settings);
  return router;
}

HTTPStatus toStatus(ErrorKind kind) {
  final switch (kind) {
    case ErrorKind.badRequest: return HTTPStatus.badRequest;
    case ErrorKind.forbidden: return HTTPStatus.forbidden;
    case ErrorKind.notFound: return HTTPStatus.notFound;
    case ErrorKind.conflict: return HTTPStatus.conflict;
    case ErrorKind.preconditionFailed: return HTTPStatus.preconditionFailed;
    case ErrorKind.rateLimited: return HTTPStatus.tooManyRequests;
    case ErrorKind.upstream: return HTTPStatus.badGateway;
    case ErrorKind.unavailable: return HTTPStatus.serviceUnavailable;
    case ErrorKind.timeout: return HTTPStatus.gatewayTimeout;
  }
}

void writeException(HTTPServerResponse res, Exception e, HTTPStatus status) {
  if (auto de = cast(DestinationException) e) {
    if (de.retryAfter.length) res.headers["Retry-After"] = de.retryAfter;
    writeError(res, toStatus(de.kind), de.msg, de.upstreamStatus);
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
