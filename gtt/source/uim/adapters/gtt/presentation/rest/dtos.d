/// JSON messages of the REST interface that the adapter defines itself.
module uim.adapters.gtt.presentation.rest.dtos;

import std.typecons : Nullable;

import vibe.data.json;

struct HealthDto {
  string status;
}

struct EntityListDto {
  Json[] items;
  @optional Nullable!long count; /// total number, only with `count=true`
}

struct CountDto {
  long count;
}

struct AcceptedDto {
  bool accepted; /// received by SAP, but not processed yet
}

struct DocumentDto {
  string contentType;
  string content;
}

struct OrderEventsDto {
  bool accepted;
  Json response; /// answer of SAP, null if it was empty
}

/// Answer to a tracking request from SAP.
struct TrackingDto {
  string trackId; /// SAP reports error 5001 if it is missing
}
