module uim.adapters.gtt.domain.types.results;

import std.typecons : Nullable;

import vibe.data.json : Json;

struct EntityList {
  Json[] items;
  Nullable!long count; /// total number, only if it was asked for
}

/// Text that is not JSON, or may be something else.
struct TextDocument {
  string contentType;
  string content;
}
