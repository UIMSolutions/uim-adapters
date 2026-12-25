/** REST interface. `RestInterfaceClient!IHanaCloudApi` gives a typed D client.

  `Json` marks messages that are passed on exactly as SAP defines them. */
module uim.adapters.hanacloud.presentation.rest.api;

import vibe.data.json : Json;
import vibe.http.common : HTTPMethod;
import vibe.web.rest;

import uim.adapters.hanacloud.presentation.rest.dtos;

@path("/api/v1/")
interface IHanaCloudApi {
@safe:
  /// Liveness of the adapter; does not call SAP.
  @method(HTTPMethod.GET) @path("health")
  HealthDto health();

  // --- inventory ---

  @method(HTTPMethod.GET) @path("instances")
  Json instances();

  @method(HTTPMethod.GET) @path("instances/:id/mappings")
  MappingListDto mappings(string _id);

  @method(HTTPMethod.POST) @path("instances/:id/mappings")
  MappingCreatedDto addMapping(string _id, @viaBody() MappingDto mapping);

  @method(HTTPMethod.DELETE) @path("instances/:id/mappings")
  MappingRemovedDto removeMapping(string _id, @viaQuery("primaryId") string primaryId,
    @viaQuery("secondaryId") string secondaryId = "");

  // --- alerts ---

  @method(HTTPMethod.GET) @path("alerts/events")
  Json allAlertEvents(@viaQuery("alertState") string alertState = "", @viaQuery("severity") string severity = "",
    @viaQuery("startTimestamp") string startTimestamp = "", @viaQuery("endTimestamp") string endTimestamp = "");

  @method(HTTPMethod.GET) @path("instances/:id/alerts/events")
  Json alertEvents(string _id, @viaQuery("alertState") string alertState = "", @viaQuery("severity") string severity = "",
    @viaQuery("startTimestamp") string startTimestamp = "", @viaQuery("endTimestamp") string endTimestamp = "");

  @method(HTTPMethod.GET) @path("instances/:id/alerts/rules")
  Json alertRules(string _id);

  @method(HTTPMethod.GET) @path("instances/:id/alerts/rules/:rule")
  Json alertRule(string _id, string _rule);

  @method(HTTPMethod.PATCH) @path("instances/:id/alerts/rules")
  Json updateAlertRules(string _id, @viaBody() Json changes);

  /// Each rule names its instance in `serviceInstanceID`.
  @method(HTTPMethod.PATCH) @path("alerts/rules")
  Json updateAllAlertRules(@viaBody() Json changes);

  // --- metrics ---

  @method(HTTPMethod.GET) @path("metrics/values")
  Json allMetricValues(@viaQuery("names") string names, @viaQuery("startTimestamp") string startTimestamp = "",
    @viaQuery("endTimestamp") string endTimestamp = "", @viaQuery("aggregates") string aggregates = "",
    @viaQuery("interval") uint interval = 0, @viaQuery("filter") string filter = "", @viaQuery("orderBy") string orderBy = "");

  @method(HTTPMethod.GET) @path("instances/:id/metrics/definitions")
  Json metricDefinitions(string _id);

  @method(HTTPMethod.GET) @path("instances/:id/metrics/values")
  Json metricValues(string _id, @viaQuery("names") string names, @viaQuery("startTimestamp") string startTimestamp = "",
    @viaQuery("endTimestamp") string endTimestamp = "", @viaQuery("aggregates") string aggregates = "",
    @viaQuery("interval") uint interval = 0, @viaQuery("filter") string filter = "", @viaQuery("orderBy") string orderBy = "");

  // --- metering ---

  @method(HTTPMethod.GET) @path("metering/values")
  Json allMeteringValues(@viaQuery("names") string names, @viaQuery("startTimestamp") string startTimestamp = "",
    @viaQuery("endTimestamp") string endTimestamp = "", @viaQuery("filter") string filter = "",
    @viaQuery("orderBy") string orderBy = "");

  @method(HTTPMethod.GET) @path("instances/:id/metering/definitions")
  Json meteringDefinitions(string _id);

  @method(HTTPMethod.GET) @path("instances/:id/metering/values")
  Json meteringValues(string _id, @viaQuery("names") string names, @viaQuery("startTimestamp") string startTimestamp = "",
    @viaQuery("endTimestamp") string endTimestamp = "", @viaQuery("filter") string filter = "",
    @viaQuery("orderBy") string orderBy = "");

  // --- life cycle (Service Manager) ---

  @method(HTTPMethod.GET) @path("service-plans")
  Json servicePlans(@viaQuery("fieldQuery") string fieldQuery = "", @viaQuery("labelQuery") string labelQuery = "",
    @viaQuery("maxItems") uint maxItems = 0, @viaQuery("token") string token = "");

  @method(HTTPMethod.GET) @path("service-instances")
  Json serviceInstances(@viaQuery("fieldQuery") string fieldQuery = "", @viaQuery("labelQuery") string labelQuery = "",
    @viaQuery("maxItems") uint maxItems = 0, @viaQuery("token") string token = "");

  @method(HTTPMethod.POST) @path("service-instances")
  ChangeDto createServiceInstance(@viaBody() Json definition);

  @method(HTTPMethod.GET) @path("service-instances/:id")
  Json serviceInstance(string _id);

  @method(HTTPMethod.PATCH) @path("service-instances/:id")
  ChangeDto updateServiceInstance(string _id, @viaBody() Json changes);

  @method(HTTPMethod.DELETE) @path("service-instances/:id")
  ChangeDto deleteServiceInstance(string _id);

  @method(HTTPMethod.GET) @path("service-instances/:id/parameters")
  Json serviceInstanceParameters(string _id);

  @method(HTTPMethod.POST) @path("service-instances/:id/start")
  ChangeDto startServiceInstance(string _id);

  @method(HTTPMethod.POST) @path("service-instances/:id/stop")
  ChangeDto stopServiceInstance(string _id);

  @method(HTTPMethod.GET) @path("service-instances/:id/operations/:operation")
  Json operation(string _id, string _operation);
}
