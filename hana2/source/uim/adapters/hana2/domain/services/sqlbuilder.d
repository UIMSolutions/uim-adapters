/// Builds parameterised statements for single tables or views.
module uim.adapters.hana2.domain.services.sqlbuilder;

import std.algorithm.iteration : map;
import std.array : join;
import std.conv : to;

import uim.adapters.hana2.domain.exceptions.hana2exception;
import uim.adapters.hana2.domain.services.sqltext;
import uim.adapters.hana2.domain.types.condition;
import uim.adapters.hana2.domain.types.sqlvalue;
import uim.adapters.hana2.domain.types.statement;

@safe:

immutable(SqlParam) inParam(SqlValue value) pure {
  return immutable SqlParam(value);
}

string qualifiedName(string schema, string name) {
  return quoteIdentifier(schema) ~ "." ~ quoteIdentifier(name);
}

Statement buildSelect(string schema, string table, string[] columns, Condition[] filter,
  OrderBy[] order, size_t limit, size_t offset) {
  Statement st;
  st.maxRows = limit;
  st.sql = "SELECT " ~ (columns.length ? columns.map!quoteIdentifier.join(", ") : "*")
    ~ " FROM " ~ qualifiedName(schema, table);
  appendWhere(st, filter);
  if (order.length)
    st.sql ~= " ORDER BY " ~ order.map!(o => quoteIdentifier(o.column)
        ~ (o.descending ? " DESC" : " ASC")).join(", ");
  // One extra row tells whether another page exists.
  st.sql ~= " LIMIT " ~ (limit + 1).to!string ~ " OFFSET " ~ offset.to!string;
  return st;
}

Statement buildInsert(string schema, string table, ColumnValue[] values) {
  enforceRequest(values.length > 0, "A row needs at least one column");
  Statement st;
  st.sql = "INSERT INTO " ~ qualifiedName(schema, table) ~ " ("
    ~ values.map!(v => quoteIdentifier(v.column)).join(", ") ~ ") VALUES ("
    ~ values.map!(v => "?").join(", ") ~ ")";
  foreach (v; values) st.params ~= inParam(v.value);
  return st;
}

/// An empty filter is rejected, so a whole table is never changed by accident.
Statement buildUpdate(string schema, string table, ColumnValue[] values, Condition[] filter) {
  enforceRequest(values.length > 0, "'values' must not be empty");
  enforceRequest(filter.length > 0, "'filter' must not be empty");
  Statement st;
  st.sql = "UPDATE " ~ qualifiedName(schema, table) ~ " SET "
    ~ values.map!(v => quoteIdentifier(v.column) ~ " = ?").join(", ");
  foreach (v; values) st.params ~= inParam(v.value);
  appendWhere(st, filter);
  return st;
}

/// ditto
Statement buildDelete(string schema, string table, Condition[] filter) {
  enforceRequest(filter.length > 0, "'filter' must not be empty");
  Statement st;
  st.sql = "DELETE FROM " ~ qualifiedName(schema, table);
  appendWhere(st, filter);
  return st;
}

private void appendWhere(ref Statement st, Condition[] filter) {
  string[] parts;
  foreach (c; filter) {
    const column = quoteIdentifier(c.column);
    final switch (c.op) {
      case CompareOp.eq: parts ~= column ~ " = ?"; break;
      case CompareOp.ne: parts ~= column ~ " <> ?"; break;
      case CompareOp.lt: parts ~= column ~ " < ?"; break;
      case CompareOp.le: parts ~= column ~ " <= ?"; break;
      case CompareOp.gt: parts ~= column ~ " > ?"; break;
      case CompareOp.ge: parts ~= column ~ " >= ?"; break;
      case CompareOp.like: parts ~= column ~ " LIKE ?"; break;
      case CompareOp.in_:
        enforceRequest(c.values.length > 0, "'in' needs at least one value");
        parts ~= column ~ " IN (" ~ c.values.map!(v => "?").join(", ") ~ ")";
        break;
      case CompareOp.isNull: parts ~= column ~ " IS NULL"; continue;
      case CompareOp.isNotNull: parts ~= column ~ " IS NOT NULL"; continue;
    }
    foreach (v; c.values) {
      enforceRequest(!v.isNull, "Use 'isNull' to compare '" ~ c.column ~ "' with null");
      st.params ~= inParam(v);
    }
  }
  if (parts.length) st.sql ~= " WHERE " ~ parts.join(" AND ");
}

unittest {
  import std.exception : assertThrown;

  auto cond = [Condition("ID", CompareOp.in_, [SqlValue(1), SqlValue(2)]),
    Condition("X", CompareOp.isNull)];
  auto s = buildSelect("S", "T", ["ID"], cond, [OrderBy("ID", true)], 10, 5);
  assert(s.sql == `SELECT "ID" FROM "S"."T" WHERE "ID" IN (?, ?) AND "X" IS NULL`
      ~ ` ORDER BY "ID" DESC LIMIT 11 OFFSET 5`);
  assert(s.params.length == 2 && s.maxRows == 10);

  auto u = buildUpdate("S", "T", [ColumnValue("N", SqlValue("x"))],
    [Condition("ID", CompareOp.eq, [SqlValue(7)])]);
  assert(u.sql == `UPDATE "S"."T" SET "N" = ? WHERE "ID" = ?`);
  assert(u.params[0].value.text == "x" && u.params[1].value.integer == 7);

  assert(buildInsert("S", "T", [ColumnValue("A", SqlValue(1)), ColumnValue("B")]).sql
      == `INSERT INTO "S"."T" ("A", "B") VALUES (?, ?)`);
  assertThrown!Hana2Exception(buildDelete("S", "T", null));
  assertThrown!Hana2Exception(buildDelete("S", "T", [Condition("A", CompareOp.eq, [SqlValue.init])]));
}
