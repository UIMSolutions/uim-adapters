/** REST interface. `RestInterfaceClient!IGttApi` gives a typed D client.

  `Json` marks messages that are passed on as SAP or the deployed model defines them.
  `model` is a short name (`sof`) or a complete namespace (`com.sap.gtt.app.tfo`). */
module uim.adapters.gtt.presentation.rest.api;

import vibe.core.stream : InputStream;
import vibe.data.json : Json;
import vibe.http.common : HTTPMethod;
import vibe.web.rest;

import uim.adapters.gtt.presentation.rest.dtos;

@path("/api/v1/")
interface IGttApi {
@safe:
  /// Liveness of the adapter; does not call SAP.
  @method(HTTPMethod.GET) @path("health")
  HealthDto health();

  // --- tracked processes and events, reading ---

  @method(HTTPMethod.GET) @path("models/:model/entities/:entity")
  EntityListDto entities(string _model, string _entity, @viaQuery("filter") string filter = "",
    @viaQuery("orderBy") string orderBy = "", @viaQuery("select") string select = "",
    @viaQuery("expand") string expand = "", @viaQuery("top") uint top = 0, @viaQuery("skip") uint skip = 0,
    @viaQuery("count") bool count = false, @viaQuery("service") string service = "");

  // before `:id`, the first matching route wins
  @method(HTTPMethod.GET) @path("models/:model/entities/:entity/count")
  CountDto countEntities(string _model, string _entity, @viaQuery("filter") string filter = "",
    @viaQuery("service") string service = "");

  @method(HTTPMethod.GET) @path("models/:model/entities/:entity/:id")
  Json entity(string _model, string _entity, string _id, @viaQuery("expand") string expand = "",
    @viaQuery("select") string select = "", @viaQuery("service") string service = "");

  /// For example `plannedEvents` of a `TrackedProcess`.
  @method(HTTPMethod.GET) @path("models/:model/entities/:entity/:id/:navigation")
  EntityListDto related(string _model, string _entity, string _id, string _navigation,
    @viaQuery("filter") string filter = "", @viaQuery("orderBy") string orderBy = "",
    @viaQuery("select") string select = "", @viaQuery("expand") string expand = "", @viaQuery("top") uint top = 0,
    @viaQuery("skip") uint skip = 0, @viaQuery("count") bool count = false, @viaQuery("service") string service = "");

  // --- tracked processes and events, writing ---

  /** Posts an event, or creates and changes a tracked process with its own event, such as `ShipmentEvent`.
    `attachments`: the payload contains files in `fileContentBase64`. */
  @method(HTTPMethod.POST) @path("models/:model/events/:event")
  AcceptedDto postEvent(string _model, string _event, @viaBody() Json payload,
    @viaQuery("attachments") bool attachments = false, @viaQuery("sourceId") string sourceId = "",
    @viaQuery("messageNumber") string messageNumber = "", @viaQuery("partitionKey") string partitionKey = "",
    @viaQuery("service") string service = "");

  /// EM IDocs as SOAP message, in a JSON body `{"xml": "..."}`.
  @method(HTTPMethod.POST) @path("idocs/tracked-processes")
  DocumentDto postTrackedProcessIdoc(@viaBody("xml") string xml);

  @method(HTTPMethod.POST) @path("idocs/events")
  DocumentDto postEventIdoc(@viaBody("xml") string xml);

  @method(HTTPMethod.POST) @path("idocs/tracked-processes-and-events")
  DocumentDto postCombinedIdoc(@viaBody("xml") string xml);

  // --- locations ---

  @method(HTTPMethod.GET) @path("locations")
  EntityListDto locations(@viaQuery("filter") string filter = "", @viaQuery("orderBy") string orderBy = "",
    @viaQuery("top") uint top = 0, @viaQuery("skip") uint skip = 0, @viaQuery("count") bool count = false);

  /// `correctGeocode`: SAP determines the coordinates from the address.
  @method(HTTPMethod.POST) @path("locations")
  Json createLocation(@viaBody() Json location, @viaQuery("correctGeocode") bool correctGeocode = false);

  // --- models ---

  @method(HTTPMethod.GET) @path("process-types")
  Json processTypes();

  /// `$metadata` of the read service (EDMX).
  @method(HTTPMethod.GET) @path("models/:model/metadata")
  DocumentDto serviceMetadata(string _model, @viaQuery("service") string service = "");

  @method(HTTPMethod.GET) @path("models/:model/annotation")
  DocumentDto annotation(string _model, @viaQuery("complete") bool complete = false);

  /// `file`: for example `i18n.properties`.
  @method(HTTPMethod.GET) @path("models/:model/i18n/:file")
  DocumentDto translations(string _model, string _file);

  /// `type`: for example `Shipment.Shipment`.
  @method(HTTPMethod.GET) @path("models/:model/process-types/:type/event-types")
  Json admissibleEventTypes(string _model, string _type, @viaQuery("language") string language = "");

  /// `type`: for example `Shipment.Arrival`.
  @method(HTTPMethod.GET) @path("models/:model/event-types/:type/elements")
  Json eventElements(string _model, string _type);

  // --- export of business data ---

  @method(HTTPMethod.POST) @path("models/:model/exports")
  Json createExport(string _model, @viaBody() Json request);

  @method(HTTPMethod.GET) @path("models/:model/exports")
  Json exports(string _model);

  @method(HTTPMethod.GET) @path("models/:model/exports/:id")
  Json exportRequest(string _model, string _id);

  /// ZIP file; `file` is a `fileID` of a completed export.
  @method(HTTPMethod.GET) @path("export-files/:file")
  InputStream exportedFile(string _file);

  // --- SAP Business Accelerator Hub: Provider API for Order Events (GTT) ---

  @method(HTTPMethod.POST) @path("order-events")
  OrderEventsDto postOrderEvents(@viaBody() Json payload);
}

/** SAP Business Accelerator Hub: Consumer API for Order Tracking (GTT).

  The direction is reversed: SAP calls this interface to start and stop the tracking of an order.
  A project implements it and registers it in its own router, with its own authentication. */
interface IOrderForTrackingApi {
@safe:
  /// Creates or changes a tracking request.
  @method(HTTPMethod.PUT) @path("OrderForTracking")
  TrackingDto putOrderForTracking(@viaBody() Json order);

  /// Ends a tracking request.
  @method(HTTPMethod.DELETE) @path("OrderForTracking")
  TrackingDto deleteOrderForTracking(@viaBody() Json order);
}
