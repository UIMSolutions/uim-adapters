module uim.adapters.gtt.presentation.rest.controller;

import vibe.core.stream : InputStream;
import vibe.data.json : Json;

import uim.adapters.gtt.domain.enumerations.idockind;
import uim.adapters.gtt.domain.types.query;
import uim.adapters.gtt.domain.types.results;
import uim.adapters.gtt.ports.services.gttservice;
import uim.adapters.gtt.presentation.rest.api;
import uim.adapters.gtt.presentation.rest.dtos;

/// Translates REST calls to the service port. Also usable directly, without HTTP in between.
class GttController : IGttApi {
  private IGttService _service;

@safe:

  this(IGttService service) { _service = service; }

  HealthDto health() { return HealthDto("ok"); }

  EntityListDto entities(string _model, string _entity, string filter = "", string orderBy = "", string select = "",
    string expand = "", uint top = 0, uint skip = 0, bool count = false, string service = "") {
    return toDto(_service.entities(_model, service, _entity,
        ListQuery(filter, orderBy, select, expand, top, skip, count)));
  }

  CountDto countEntities(string _model, string _entity, string filter = "", string service = "") {
    return CountDto(_service.countEntities(_model, service, _entity, filter));
  }

  Json entity(string _model, string _entity, string _id, string expand = "", string select = "",
    string service = "") {
    return _service.entity(_model, service, _entity, _id, expand, select);
  }

  EntityListDto related(string _model, string _entity, string _id, string _navigation, string filter = "",
    string orderBy = "", string select = "", string expand = "", uint top = 0, uint skip = 0, bool count = false,
    string service = "") {
    return toDto(_service.related(_model, service, _entity, _id, _navigation,
        ListQuery(filter, orderBy, select, expand, top, skip, count)));
  }

  AcceptedDto postEvent(string _model, string _event, Json payload, bool attachments = false, string sourceId = "",
    string messageNumber = "", string partitionKey = "", string service = "") {
    _service.postEvent(_model, service, _event, payload,
      MessageOrigin(sourceId, messageNumber, partitionKey), attachments);
    return AcceptedDto(true);
  }

  DocumentDto postTrackedProcessIdoc(string xml) { return toDto(_service.postIdoc(IdocKind.trackedProcess, xml)); }
  DocumentDto postEventIdoc(string xml) { return toDto(_service.postIdoc(IdocKind.event, xml)); }
  DocumentDto postCombinedIdoc(string xml) { return toDto(_service.postIdoc(IdocKind.trackedProcessAndEvent, xml)); }

  EntityListDto locations(string filter = "", string orderBy = "", uint top = 0, uint skip = 0, bool count = false) {
    return toDto(_service.locations(ListQuery(filter, orderBy, null, null, top, skip, count)));
  }

  Json createLocation(Json location, bool correctGeocode = false) {
    return _service.createLocation(location, correctGeocode);
  }

  Json processTypes() { return _service.processTypes(); }

  DocumentDto serviceMetadata(string _model, string service = "") {
    return toDto(_service.serviceMetadata(_model, service));
  }

  DocumentDto annotation(string _model, bool complete = false) {
    return toDto(_service.annotation(_model, complete));
  }

  DocumentDto translations(string _model, string _file) { return toDto(_service.translations(_model, _file)); }

  Json admissibleEventTypes(string _model, string _type, string language = "") {
    return _service.admissibleEventTypes(_model, _type, language);
  }

  Json eventElements(string _model, string _type) { return _service.eventElements(_model, _type); }

  Json createExport(string _model, Json request) { return _service.createExport(_model, request); }
  Json exports(string _model) { return _service.exports(_model); }
  Json exportRequest(string _model, string _id) { return _service.exportRequest(_model, _id); }

  InputStream exportedFile(string _file) {
    import vibe.stream.memory : createMemoryStream;

    return createMemoryStream(_service.exportedFile(_file).dup, false);
  }

  OrderEventsDto postOrderEvents(Json payload) { return OrderEventsDto(true, _service.postOrderEvents(payload)); }
}

private @safe:

EntityListDto toDto(EntityList list) { return EntityListDto(list.items, list.count); }
DocumentDto toDto(TextDocument document) { return DocumentDto(document.contentType, document.content); }
