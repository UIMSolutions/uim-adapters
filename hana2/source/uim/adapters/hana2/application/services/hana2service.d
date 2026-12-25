module uim.adapters.hana2.application.services.hana2service;

import std.algorithm.iteration : map, sum;
import std.array : array, join;
import std.conv : to;

import uim.adapters.hana2.domain.enumerations.errorkind;
import uim.adapters.hana2.domain.exceptions.hana2exception;
import uim.adapters.hana2.domain.services.sqlbuilder;
import uim.adapters.hana2.domain.services.sqltext;
import uim.adapters.hana2.domain.types.condition;
import uim.adapters.hana2.domain.types.sqlvalue;
import uim.adapters.hana2.domain.types.statement;
import uim.adapters.hana2.ports.gateways.database;
import uim.adapters.hana2.ports.services.hana2service;

struct ServiceLimits {
  size_t defaultRows = 1000;
  size_t maxRows = 10_000;
  bool readOnly; /// rejects everything that can change data
  bool rawSql = true; /// allows query, execute and transaction
}

class Hana2Service : IHana2Service {
  private IDatabaseGateway _gateway;
  private ServiceLimits _limits;

@safe:

  this(IDatabaseGateway gateway, ServiceLimits limits) {
    _gateway = gateway;
    _limits = limits;
  }

  ResultSet databaseInfo() {
    return read("SELECT SYSTEM_ID, DATABASE_NAME, HOST, VERSION, USAGE, START_TIME FROM SYS.M_DATABASE");
  }

  ResultSet schemas() {
    return read("SELECT SCHEMA_NAME, SCHEMA_OWNER FROM SYS.SCHEMAS ORDER BY SCHEMA_NAME");
  }

  ResultSet tables(string schema) {
    return read("SELECT TABLE_NAME, TABLE_TYPE, IS_COLUMN_TABLE, COMMENTS FROM SYS.TABLES"
        ~ " WHERE SCHEMA_NAME = ? ORDER BY TABLE_NAME", schema);
  }

  ResultSet views(string schema) {
    return read("SELECT VIEW_NAME, VIEW_TYPE, IS_READ_ONLY, COMMENTS FROM SYS.VIEWS"
        ~ " WHERE SCHEMA_NAME = ? ORDER BY VIEW_NAME", schema);
  }

  ResultSet procedures(string schema) {
    return read("SELECT PROCEDURE_NAME, PROCEDURE_TYPE, INPUT_PARAMETER_COUNT,"
        ~ " OUTPUT_PARAMETER_COUNT, INOUT_PARAMETER_COUNT, RESULT_SET_COUNT, IS_READ_ONLY"
        ~ " FROM SYS.PROCEDURES WHERE SCHEMA_NAME = ? ORDER BY PROCEDURE_NAME", schema);
  }

  TableColumns describe(string schema, string table) {
    enum fields = "SELECT COLUMN_NAME, POSITION, DATA_TYPE_NAME, LENGTH, SCALE,"
      ~ " IS_NULLABLE, DEFAULT_VALUE, COMMENTS FROM ";
    immutable params = [inParam(SqlValue(schema)), inParam(SqlValue(table))];
    immutable Statement[] statements = [
      immutable Statement(fields ~ "SYS.TABLE_COLUMNS WHERE SCHEMA_NAME = ? AND TABLE_NAME = ?"
          ~ " ORDER BY POSITION", params, catalogRows),
      immutable Statement(fields ~ "SYS.VIEW_COLUMNS WHERE SCHEMA_NAME = ? AND VIEW_NAME = ?"
          ~ " ORDER BY POSITION", params, catalogRows),
      immutable Statement("SELECT COLUMN_NAME FROM SYS.CONSTRAINTS WHERE SCHEMA_NAME = ?"
          ~ " AND TABLE_NAME = ? AND IS_PRIMARY_KEY = 'TRUE' ORDER BY POSITION", params, catalogRows)
    ];
    auto results = _gateway.run(statements, TransactionMode.rollback);

    TableColumns found;
    found.columns = firstSet(results[0]);
    if (!found.columns.rows.length) found.columns = firstSet(results[1]);
    if (!found.columns.rows.length)
      throw new Hana2Exception(ErrorKind.notFound,
        "Table or view " ~ qualifiedName(schema, table) ~ " not found");
    found.primaryKey = firstSet(results[2]).rows.map!(r => r[0].text).array;
    return found;
  }

  ResultSet query(string sql, SqlValue[] params, size_t limit) {
    requireRawSql();
    enforceRequest(isReadStatement(sql), "Only SELECT and WITH statements can be queried");
    immutable st = immutable Statement(sql, toParams(params), effectiveLimit(limit));
    return firstSet(_gateway.run([st], TransactionMode.rollback)[0]);
  }

  StatementResult execute(string sql, SqlValue[] params) {
    return transaction([Statement(sql, toParams(params))])[0];
  }

  StatementResult[] transaction(Statement[] statements) {
    requireRawSql();
    requireWritable();
    enforceRequest(statements.length > 0, "At least one statement is required");
    immutable(Statement)[] checked;
    foreach (st; statements) {
      enforceRequest(firstKeyword(st.sql).length > 0, "SQL statement must not be empty");
      checked ~= immutable Statement(st.sql, st.params, _limits.maxRows);
    }
    return _gateway.run(checked, TransactionMode.commit);
  }

  ResultSet selectRows(string schema, string table, string[] columns, Condition[] filter,
    OrderBy[] order, size_t limit, size_t offset) {
    immutable st = freeze(buildSelect(schema, table, columns, filter, order,
        effectiveLimit(limit), offset));
    return firstSet(_gateway.run([st], TransactionMode.rollback)[0]);
  }

  long insertRows(string schema, string table, ColumnValue[][] rows) {
    enforceRequest(rows.length > 0, "'rows' must not be empty");
    return write(rows.map!(r => freeze(buildInsert(schema, table, r))).array);
  }

  long updateRows(string schema, string table, ColumnValue[] values, Condition[] filter) {
    return write([freeze(buildUpdate(schema, table, values, filter))]);
  }

  long deleteRows(string schema, string table, Condition[] filter) {
    return write([freeze(buildDelete(schema, table, filter))]);
  }

  StatementResult callProcedure(string schema, string procedure, SqlValue[string] args) {
    requireWritable();
    auto signature = read("SELECT PARAMETER_NAME, DATA_TYPE_NAME, PARAMETER_TYPE"
        ~ " FROM SYS.PROCEDURE_PARAMETERS WHERE SCHEMA_NAME = ? AND PROCEDURE_NAME = ?"
        ~ " ORDER BY POSITION", schema, procedure);

    immutable(SqlParam)[] params;
    string[] markers;
    bool[string] known;
    foreach (row; signature.rows) {
      const name = row[0].text, type = row[1].text, direction = row[2].text;
      const isTable = type == "TABLE_TYPE";
      const isInput = direction == "IN" || direction == "INOUT";
      known[name] = true;

      if (isTable) {
        enforceRequest(!isInput, "Table input parameter '" ~ name ~ "' is not supported");
        markers ~= "NULL"; // HANA returns table outputs as result sets
        continue;
      }
      enforceRequest(!isInput || name in args, "Missing parameter '" ~ name ~ "'");
      enforceRequest(isInput || name !in args, "'" ~ name ~ "' is an output parameter");

      markers ~= "?";
      params ~= immutable SqlParam(isInput ? args[name] : SqlValue.init,
        direction == "IN" ? ParamDirection.in_
          : direction == "INOUT" ? ParamDirection.inOut : ParamDirection.out_,
        name, outputKind(type));
    }
    foreach (name; args.byKey)
      enforceRequest((name in known) !is null, "Unknown parameter '" ~ name ~ "'");

    immutable st = immutable Statement("CALL " ~ qualifiedName(schema, procedure)
        ~ "(" ~ markers.join(", ") ~ ")", params, _limits.maxRows);
    return _gateway.run([st], TransactionMode.commit)[0];
  }

  // Catalog lists are not paged, but still bounded.
  private enum size_t catalogRows = 100_000;

  private ResultSet read(string sql, string[] args...) {
    immutable(SqlParam)[] params;
    foreach (a; args) params ~= inParam(SqlValue(a));
    immutable st = immutable Statement(sql, params, catalogRows);
    return firstSet(_gateway.run([st], TransactionMode.rollback)[0]);
  }

  private long write(immutable(Statement)[] statements) {
    requireWritable();
    return _gateway.run(statements, TransactionMode.commit).map!(r => r.affectedRows).sum;
  }

  private size_t effectiveLimit(size_t limit) {
    if (limit == 0) limit = _limits.defaultRows;
    return limit > _limits.maxRows ? _limits.maxRows : limit;
  }

  private void requireWritable() {
    if (_limits.readOnly)
      throw new Hana2Exception(ErrorKind.forbidden, "The adapter runs in read-only mode");
  }

  private void requireRawSql() {
    if (!_limits.rawSql)
      throw new Hana2Exception(ErrorKind.forbidden, "Raw SQL is disabled");
  }
}

private @safe:

immutable(Statement) freeze(Statement st) {
  return immutable Statement(st.sql, st.params, st.maxRows);
}

immutable(SqlParam)[] toParams(SqlValue[] values) {
  immutable(SqlParam)[] params;
  foreach (v; values) params ~= inParam(v);
  return params;
}

ResultSet firstSet(StatementResult result) {
  return result.resultSets.length ? result.resultSets[0] : ResultSet.init;
}

SqlKind outputKind(string type) {
  switch (type) {
    case "TINYINT", "SMALLINT", "INTEGER", "BIGINT": return SqlKind.integer;
    case "REAL", "DOUBLE", "FLOAT": return SqlKind.floating;
    default: return SqlKind.text;
  }
}

version (unittest) {
  /// Records statements and replays prepared results.
  class FakeGateway : IDatabaseGateway {
    immutable(Statement)[] seen;
    TransactionMode lastMode;
    ResultSet[] answers;

    StatementResult[] run(immutable(Statement)[] statements, TransactionMode mode) @safe {
      lastMode = mode;
      StatementResult[] results;
      foreach (st; statements) {
        seen ~= st;
        StatementResult r;
        r.affectedRows = 1;
        if (answers.length) {
          r.resultSets = [answers[0]];
          answers = answers[1 .. $];
        }
        results ~= r;
      }
      return results;
    }
  }
}

unittest { // limits, transaction mode and row operations
  import std.exception : assertThrown;

  auto db = new FakeGateway;
  auto service = new Hana2Service(db, ServiceLimits(100, 500));
  service.query("SELECT 1 FROM DUMMY", null, 0);
  assert(db.seen[$ - 1].maxRows == 100 && db.lastMode == TransactionMode.rollback);
  service.query("SELECT 1 FROM DUMMY", null, 9999);
  assert(db.seen[$ - 1].maxRows == 500);
  assertThrown!Hana2Exception(service.query("DELETE FROM T", null, 0));

  auto row = [ColumnValue("ID", SqlValue(1))];
  assert(service.insertRows("S", "T", [row, row]) == 2);
  assert(db.lastMode == TransactionMode.commit);
}

unittest { // read-only mode and disabled raw SQL never reach the database
  import std.exception : assertThrown;

  auto db = new FakeGateway;
  ServiceLimits limits;
  limits.readOnly = true;
  auto service = new Hana2Service(db, limits);
  assertThrown!Hana2Exception(service.execute("DROP TABLE T", null));
  assertThrown!Hana2Exception(service.insertRows("S", "T", [[ColumnValue("A")]]));
  assertThrown!Hana2Exception(service.callProcedure("S", "P", null));
  limits.rawSql = false;
  assertThrown!Hana2Exception(new Hana2Service(db, limits).query("SELECT 1 FROM DUMMY", null, 0));
  assert(db.seen.length == 0);
}

unittest { // procedure signature
  import std.exception : assertThrown;

  auto signature = ResultSet(null, [
    [SqlValue("A"), SqlValue("INTEGER"), SqlValue("IN")],
    [SqlValue("T"), SqlValue("TABLE_TYPE"), SqlValue("OUT")],
    [SqlValue("N"), SqlValue("BIGINT"), SqlValue("OUT")]
  ]);
  auto db = new FakeGateway;
  auto service = new Hana2Service(db, ServiceLimits.init);
  db.answers = [signature];
  service.callProcedure("S", "P", ["A": SqlValue(5)]);
  const call = db.seen[$ - 1];
  assert(call.sql == `CALL "S"."P"(?, NULL, ?)`);
  assert(call.params[1].direction == ParamDirection.out_ && call.params[1].outKind == SqlKind.integer);

  db.answers = [signature];
  assertThrown!Hana2Exception(service.callProcedure("S", "P", null));
  db.answers = [signature];
  assertThrown!Hana2Exception(service.callProcedure("S", "P", ["A": SqlValue(1), "Z": SqlValue(1)]));
}
