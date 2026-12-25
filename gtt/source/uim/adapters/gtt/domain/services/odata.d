/// Translates between OData V2 and plain values.
module uim.adapters.gtt.domain.services.odata;

import std.conv : to;

import vibe.data.json;

import uim.adapters.gtt.domain.enumerations.errorkind;
import uim.adapters.gtt.domain.exceptions.gttexception;
import uim.adapters.gtt.domain.services.names;
import uim.adapters.gtt.domain.types.message;
import uim.adapters.gtt.domain.types.query;
import uim.adapters.gtt.domain.types.results;

@safe:

/// `(guid'...')` for a UUID, otherwise `('...')`.
string entityKey(string id) {
  import std.uuid : UUID, UUIDParsingException;

  checkName(id, "entity ID");
  if (id.length == 36) {
    try {
      cast(void) UUID(id); // parseUUID would consume `id`
      return "(guid'" ~ id ~ "')";
    } catch (UUIDParsingException) {}
  }
  return "('" ~ id ~ "')";
}

/// Empty fields are not sent.
NameValue[] toParams(ListQuery query) {
  NameValue[] params;
  void add(string name, string value) {
    if (value.length) params ~= NameValue(name, value);
  }

  add("$filter", query.filter);
  add("$orderby", query.orderBy);
  add("$select", query.select);
  add("$expand", query.expand);
  if (query.top > 0) add("$top", query.top.to!string);
  if (query.skip > 0) add("$skip", query.skip.to!string);
  if (query.count) add("$inlinecount", "allpages");
  return params;
}

/// Unwraps `{"d": {"results": [...], "__count": "5"}}`. A single entity becomes a list of one.
EntityList toList(Json content) {
  auto d = unwrap(content);
  EntityList list;
  if (d.type == Json.Type.array) list.items = d.get!(Json[]);
  else if (d.type == Json.Type.object && d["results"].type == Json.Type.array) {
    list.items = d["results"].get!(Json[]);
    const count = d["__count"];
    if (count.type == Json.Type.string || count.type == Json.Type.int_) {
      try list.count = count.to!string.to!long;
      catch (Exception) throw new GttException(ErrorKind.upstream, "SAP sent an invalid count");
    }
  } else if (d.type == Json.Type.object) list.items = [d];
  return list;
}

/// Removes the envelope `{"d": ...}`, if there is one.
Json unwrap(Json content) {
  if (content.type == Json.Type.object && content.length == 1 && content["d"].type != Json.Type.undefined)
    return content["d"];
  return content;
}

unittest {
  import std.exception : assertThrown;

  assert(entityKey("6d49b8f3-5599-5cbf-b9d0-b06bfb4e24a9") == "(guid'6d49b8f3-5599-5cbf-b9d0-b06bfb4e24a9')");
  assert(entityKey("NOT_STARTED") == "('NOT_STARTED')");
  assertThrown!GttException(entityKey("x') or ('"));

  ListQuery q;
  assert(toParams(q).length == 0);
  q.filter = "trackingId eq '1'";
  q.top = 2;
  q.count = true;
  assert(toParams(q) == [NameValue("$filter", "trackingId eq '1'"), NameValue("$top", "2"),
      NameValue("$inlinecount", "allpages")]);

  auto list = toList(parseJsonString(`{"d": {"results": [{"id": 1}, {"id": 2}], "__count": "7"}}`));
  assert(list.items.length == 2 && list.count.get == 7);
  list = toList(parseJsonString(`{"d": {"results": []}}`));
  assert(!list.items.length && list.count.isNull);
  assert(toList(parseJsonString(`{"d": {"id": 1}}`)).items[0]["id"] == 1);
  assert(unwrap(parseJsonString(`{"d": {"id": 1}}`))["id"] == 1);
  assert(unwrap(parseJsonString(`{"d": 1, "e": 2}`))["e"] == 2);
}
