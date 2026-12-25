/// Converts between JSON and domain types.
module uim.adapters.hana2.presentation.rest.jsonmapper;

import std.algorithm.iteration : map;
import std.array : array;
import std.base64 : Base64, Base64Exception;
import std.conv : to;

import vibe.data.json;

import uim.adapters.hana2.domain.exceptions.hana2exception;
import uim.adapters.hana2.domain.types.condition;
import uim.adapters.hana2.domain.types.sqlvalue;
import uim.adapters.hana2.domain.types.statement;
import uim.adapters.hana2.presentation.rest.dtos;

@safe:

/// Marks base64 data in a request: `{"$binary": "AAEC"}`.
enum binaryKey = "$binary";

SqlValue toSqlValue(Json json) {
  switch (json.type) {
    case Json.Type.undefined, Json.Type.null_: return SqlValue.init;
    case Json.Type.bool_: return SqlValue(json.get!bool);
    case Json.Type.int_: return SqlValue(json.get!long);
    case Json.Type.bigInt: return SqlValue(json.toString);
    case Json.Type.float_: return SqlValue(json.get!double);
    case Json.Type.string: return SqlValue(json.get!string);
    case Json.Type.object:
      if (isBinary(json)) {
        try return SqlValue((() @trusted => cast(immutable) Base64.decode(json[binaryKey].get!string))());
        catch (Base64Exception) enforceRequest(false, "'" ~ binaryKey ~ "' is not valid base64");
      }
      goto default;
    default:
      enforceRequest(false, "Arrays and objects are not valid SQL values");
      assert(false);
  }
}

private bool isBinary(Json json) {
  if (json.type != Json.Type.object || json.length != 1) return false;
  auto data = binaryKey in json; // indexing would insert a missing key
  return data !is null && data.type == Json.Type.string;
}

Json toJson(in SqlValue value) {
  final switch (value.kind) {
    case SqlKind.null_: return Json(null);
    case SqlKind.boolean: return Json(value.integer != 0);
    case SqlKind.integer: return Json(value.integer);
    case SqlKind.floating: return Json(value.floating);
    case SqlKind.text: return Json(value.text);
    case SqlKind.binary: return Json((() @trusted => cast(string) Base64.encode(value.binary))());
  }
}

SqlValue[] toSqlValues(Json[] values) {
  return values.map!(v => toSqlValue(v)).array;
}

ColumnValue[] toColumnValues(Json object, string what) {
  enforceRequest(object.type == Json.Type.object, "'" ~ what ~ "' must be a JSON object");
  ColumnValue[] values;
  foreach (string key, Json value; object.byKeyValue) values ~= ColumnValue(key, toSqlValue(value));
  return values;
}

/** Reads a filter such as `{"ID": 5, "NAME": {"like": "A%"}, "X": null}`.
  All conditions are combined with AND. */
Condition[] toConditions(Json filter) {
  if (filter.type == Json.Type.undefined || filter.type == Json.Type.null_) return null;
  enforceRequest(filter.type == Json.Type.object, "'filter' must be a JSON object");

  Condition[] conditions;
  foreach (string column, Json test; filter.byKeyValue) {
    if (test.type == Json.Type.null_) {
      conditions ~= Condition(column, CompareOp.isNull);
    } else if (test.type != Json.Type.object || isBinary(test)) {
      conditions ~= Condition(column, CompareOp.eq, [toSqlValue(test)]);
    } else {
      // An empty test would silently widen an update or delete.
      enforceRequest(test.length > 0, "Filter of '" ~ column ~ "' has no operator");
      foreach (string op, Json operand; test.byKeyValue)
        conditions ~= toCondition(column, op, operand);
    }
  }
  return conditions;
}

private Condition toCondition(string column, string op, Json operand) {
  switch (op) {
    case "eq": return Condition(column, CompareOp.eq, [toSqlValue(operand)]);
    case "ne": return Condition(column, CompareOp.ne, [toSqlValue(operand)]);
    case "lt": return Condition(column, CompareOp.lt, [toSqlValue(operand)]);
    case "le": return Condition(column, CompareOp.le, [toSqlValue(operand)]);
    case "gt": return Condition(column, CompareOp.gt, [toSqlValue(operand)]);
    case "ge": return Condition(column, CompareOp.ge, [toSqlValue(operand)]);
    case "like": return Condition(column, CompareOp.like, [toSqlValue(operand)]);
    case "in":
      enforceRequest(operand.type == Json.Type.array, "'in' needs an array");
      return Condition(column, CompareOp.in_, toSqlValues(operand.get!(Json[])));
    case "isNull":
      enforceRequest(operand.type == Json.Type.bool_, "'isNull' needs true or false");
      return Condition(column, operand.get!bool ? CompareOp.isNull : CompareOp.isNotNull);
    default:
      enforceRequest(false, "Unknown filter operator '" ~ op ~ "'");
      assert(false);
  }
}

/// Reads the filter of a query string.
Condition[] parseFilter(string text) {
  if (!text.length) return null;
  Json json;
  try json = parseJsonString(text);
  catch (Exception) enforceRequest(false, "'filter' is not valid JSON");
  return toConditions(json);
}

/// `NAME,-ID` sorts by NAME ascending, then by ID descending.
OrderBy[] parseOrder(string text) {
  return splitList(text).map!(p => p[0] == '-' ? OrderBy(p[1 .. $], true) : OrderBy(p)).array;
}

string[] splitList(string text) {
  import std.algorithm.iteration : filter, splitter;
  import std.string : strip;

  return text.splitter(',').map!(p => p.strip).filter!(p => p.length > 0).array;
}

ResultSetDto toDto(ResultSet set) {
  ResultSetDto dto;
  auto names = uniqueNames(set.columns);
  foreach (i, c; set.columns) dto.columns ~= ColumnDto(names[i], c.type, c.nullable);
  dto.rows = toObjects(set, names);
  dto.rowCount = set.rows.length;
  dto.truncated = set.truncated;
  return dto;
}

ExecuteDto toDto(StatementResult result) {
  return ExecuteDto(result.affectedRows, result.resultSets.map!(s => toDto(s)).array);
}

Json[] toObjects(ResultSet set) {
  return toObjects(set, uniqueNames(set.columns));
}

private Json[] toObjects(ResultSet set, string[] names) {
  Json[] rows;
  foreach (row; set.rows) {
    auto object = Json.emptyObject;
    foreach (i, value; row) object[names[i]] = toJson(value);
    rows ~= object;
  }
  return rows;
}

/// Joins can return a name twice; later ones get a suffix, so no value is lost.
private string[] uniqueNames(Column[] columns) {
  bool[string] used;
  string[] names;
  foreach (c; columns) used[c.name] = false;
  foreach (c; columns) {
    string name = c.name;
    if (used[name])
      for (size_t n = 2; name in used; n++) name = c.name ~ "_" ~ n.to!string;
    used[name] = true;
    names ~= name;
  }
  return names;
}

unittest {
  import std.exception : assertThrown;

  assert(toSqlValue(parseJsonString(`{"$binary": "AAEC"}`)).binary == [0, 1, 2]);
  immutable ubyte[] bytes = [0, 1, 2];
  assert(toJson(SqlValue(bytes)).get!string == "AAEC");
  assert(toSqlValue(Json(null)).isNull);
  assertThrown!Hana2Exception(toSqlValue(Json.emptyArray));

  auto c = parseFilter(`{"A": {"in": [1, 2]}}`);
  assert(c.length == 1 && c[0].op == CompareOp.in_ && c[0].values.length == 2);
  assert(parseFilter(`{"A": null}`)[0].op == CompareOp.isNull);
  assertThrown!Hana2Exception(parseFilter(`{"A": {}}`));
  assertThrown!Hana2Exception(parseFilter(`{"A": {"x": 1}}`));
  assertThrown!Hana2Exception(parseFilter(`{`));

  assert(parseOrder("NAME, -ID") == [OrderBy("NAME"), OrderBy("ID", true)]);
  assert(uniqueNames([Column("A"), Column("A"), Column("A_2")]) == ["A", "A_3", "A_2"]);
}
