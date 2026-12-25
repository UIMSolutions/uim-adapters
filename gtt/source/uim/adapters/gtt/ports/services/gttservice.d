module uim.adapters.gtt.ports.services.gttservice;

import vibe.data.json : Json;

import uim.adapters.gtt.domain.enumerations.idockind;
import uim.adapters.gtt.domain.types.query;
import uim.adapters.gtt.domain.types.results;

/** Driving port: everything the presentation layer can ask for.

  `model` is a short name such as `sof` or a complete namespace such as `com.sap.gtt.app.tfo`.
  `service` may be empty, then the name that SAP generates is used. */
interface IGttService {
@safe:
  // tracked processes and events, reading
  EntityList entities(string model, string service, string entity, ListQuery query);
  long countEntities(string model, string service, string entity, string filter);
  Json entity(string model, string service, string entity, string id, string expand, string select);
  EntityList related(string model, string service, string entity, string id, string navigation, ListQuery query);
  TextDocument serviceMetadata(string model, string service);

  // tracked processes and events, writing
  /** Posts an event. A tracked process is created and changed by its own event, for example
    `ShipmentEvent`. SAP only confirms the receipt and processes the event later.
    `attachments`: the payload contains files in `fileContentBase64`. */
  void postEvent(string model, string service, string event, Json payload, MessageOrigin origin, bool attachments);
  /// Returns the answer of SAP (XML).
  TextDocument postIdoc(IdocKind kind, string xml);

  // locations
  EntityList locations(ListQuery query);
  Json createLocation(Json location, bool correctGeocode);

  // models
  Json processTypes();
  TextDocument annotation(string model, bool complete);
  TextDocument translations(string model, string file);
  Json admissibleEventTypes(string model, string processType, string language);
  Json eventElements(string model, string eventType);

  // export of business data
  Json createExport(string model, Json request);
  Json exports(string model);
  Json exportRequest(string model, string id);
  immutable(ubyte)[] exportedFile(string fileId);

  // public API of the SAP Business Accelerator Hub
  /// "Provider API for Order Events (GTT)". Returns the answer of SAP, or null if it is empty.
  Json postOrderEvents(Json payload);
}
