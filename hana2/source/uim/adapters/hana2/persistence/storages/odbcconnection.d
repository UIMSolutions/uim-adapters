/// One ODBC connection. All calls block, so they must not run on the event loop thread.
module uim.adapters.hana2.persistence.storages.odbcconnection;

import etc.c.odbc;

import std.conv : to;
import std.utf : toUTF16, toUTF8;

import uim.adapters.hana2.domain.enumerations.errorkind;
import uim.adapters.hana2.domain.exceptions.hana2exception;
import uim.adapters.hana2.domain.services.sqltext : isSessionNeutral;
import uim.adapters.hana2.domain.types.sqlvalue;
import uim.adapters.hana2.domain.types.statement;
import uim.adapters.hana2.persistence.mappers.errormapper;
import uim.adapters.hana2.persistence.storages.odbclibrary;

struct OdbcOptions {
  string connectionString;
  immutable(string)[] initStatements; /// run on each new connection
  uint connectTimeoutSeconds = 10;
  uint queryTimeoutSeconds = 60; /// 0: no limit
}

/// Result or error of a unit of work, used to carry both across threads.
struct Outcome {
  StatementResult[] results;
  Hana2Exception error;
}

final class OdbcConnection {
  private {
    OdbcApi _api;
    OdbcOptions _options;
    SQLHENV _env;
    SQLHDBC _dbc;
    bool _connected;
    bool _executed; // something of the current unit of work reached the database
  }

  this(OdbcApi api, OdbcOptions options) {
    _api = api;
    _options = options;
  }

  /// Runs the statements in one transaction. The connection is opened on demand.
  Outcome run(immutable(Statement)[] statements, TransactionMode mode) nothrow {
    const reused = _connected;
    auto outcome = attempt(statements, mode);
    // A pooled connection may have been closed by the server. Repeating is safe
    // as long as nothing was executed.
    if (outcome.error && reused && !_connected && !_executed)
      outcome = attempt(statements, mode);
    return outcome;
  }

  void close() nothrow {
    if (_dbc !is null) {
      if (_connected) {
        _api.endTran(SQL_HANDLE_DBC, _dbc, SQL_ROLLBACK);
        _api.disconnect(_dbc);
      }
      _api.freeHandle(SQL_HANDLE_DBC, _dbc);
    }
    if (_env !is null) _api.freeHandle(SQL_HANDLE_ENV, _env);
    _dbc = null;
    _env = null;
    _connected = false;
  }

  private Outcome attempt(immutable(Statement)[] statements, TransactionMode mode) nothrow {
    Outcome outcome;
    _executed = false;
    bool neutral;
    try {
      import std.algorithm.searching : all;

      neutral = statements.all!(st => isSessionNeutral(st.sql));
      if (_connected && isDead()) close();
      if (!_connected) connect();
      outcome.results = runAll(statements);
      check(_api.endTran(SQL_HANDLE_DBC, _dbc,
          mode == TransactionMode.commit ? SQL_COMMIT : SQL_ROLLBACK), SQL_HANDLE_DBC, _dbc);
    } catch (Exception e) {
      auto error = cast(Hana2Exception) e;
      if (error is null) error = new Hana2Exception(ErrorKind.internal, e.msg);
      outcome = Outcome(null, error);
      if (error.kind == ErrorKind.unavailable || !_connected
        || !succeeded(_api.endTran(SQL_HANDLE_DBC, _dbc, SQL_ROLLBACK)))
        close();
    }
    // SET SCHEMA, temporary tables and the like must not leak into the next request.
    if (!neutral) close();
    return outcome;
  }

  private bool isDead() {
    SQLUINTEGER dead;
    const rc = _api.getConnectAttr(_dbc, SQL_ATTR_CONNECTION_DEAD, &dead, 0, null);
    return succeeded(rc) && dead == SQL_CD_TRUE;
  }

  private void connect() {
    scope (failure) close();
    if (!succeeded(_api.allocHandle(SQL_HANDLE_ENV, null, &_env)))
      throw new Hana2Exception(ErrorKind.internal, "Cannot allocate the ODBC environment");
    check(_api.setEnvAttr(_env, SQL_ATTR_ODBC_VERSION, cast(void*) SQL_OV_ODBC3, 0), SQL_HANDLE_ENV, _env);
    check(_api.allocHandle(SQL_HANDLE_DBC, _env, &_dbc), SQL_HANDLE_ENV, _env);
    _api.setConnectAttr(_dbc, SQL_ATTR_LOGIN_TIMEOUT,
      cast(void*) size_t(_options.connectTimeoutSeconds), 0);

    const text = _options.connectionString.toUTF16;
    check(_api.driverConnect(_dbc, null, text.ptr, text.length.to!short, null, 0, null,
        SQL_DRIVER_NOPROMPT), SQL_HANDLE_DBC, _dbc, ErrorKind.unavailable);
    _connected = true;

    foreach (sql; _options.initStatements) runAll([immutable Statement(sql)]);
    _executed = false;
    check(_api.setConnectAttr(_dbc, SQL_ATTR_AUTOCOMMIT, cast(void*) SQL_AUTOCOMMIT_OFF, 0),
      SQL_HANDLE_DBC, _dbc);
  }

  private StatementResult[] runAll(immutable(Statement)[] statements) {
    StatementResult[] results;
    SQLHSTMT stmt;
    string prepared;
    scope (exit) if (stmt !is null) _api.freeHandle(SQL_HANDLE_STMT, stmt);

    foreach (st; statements) {
      if (stmt !is null && st.sql == prepared) { // bulk insert: keep the plan
        _api.freeStmt(stmt, SQL_CLOSE);
        _api.freeStmt(stmt, SQL_RESET_PARAMS);
      } else {
        if (stmt !is null) _api.freeHandle(SQL_HANDLE_STMT, stmt);
        stmt = null;
        check(_api.allocHandle(SQL_HANDLE_STMT, _dbc, &stmt), SQL_HANDLE_DBC, _dbc);
        if (_options.queryTimeoutSeconds)
          _api.setStmtAttr(stmt, SQL_ATTR_QUERY_TIMEOUT,
            cast(void*) size_t(_options.queryTimeoutSeconds), 0);
        const text = st.sql.toUTF16;
        check(_api.prepare(stmt, text.ptr, text.length.to!int), SQL_HANDLE_STMT, stmt);
        prepared = st.sql;
      }
      results ~= runPrepared(stmt, st);
    }
    return results;
  }

  private StatementResult runPrepared(SQLHSTMT stmt, immutable Statement st) {
    auto bound = new Binding[st.params.length]; // referenced by the driver until all results are read
    foreach (i, ref b; bound) bind(stmt, (i + 1).to!ushort, st.params[i], b);

    _executed = true;
    SQLRETURN rc = _api.execute(stmt);
    if (rc != SQL_NO_DATA) check(rc, SQL_HANDLE_STMT, stmt); // NO_DATA: no row affected

    StatementResult result;
    SQLLEN affected;
    if (succeeded(_api.rowCount(stmt, &affected)) && affected > 0) result.affectedRows = affected;

    while (rc != SQL_NO_DATA) {
      SQLSMALLINT columnCount;
      check(_api.numResultCols(stmt, &columnCount), SQL_HANDLE_STMT, stmt);
      if (columnCount > 0) result.resultSets ~= readResultSet(stmt, columnCount, st.maxRows);
      rc = _api.moreResults(stmt);
      if (rc != SQL_NO_DATA) check(rc, SQL_HANDLE_STMT, stmt);
    }
    if (result.resultSets.length) result.affectedRows = 0; // some drivers report the row count of a query

    foreach (i, ref b; bound)
      if (st.params[i].direction != ParamDirection.in_)
        result.outValues ~= OutValue(st.params[i].name, b.outValue(st.params[i]));
    return result;
  }

  private void bind(SQLHSTMT stmt, ushort index, immutable SqlParam param, ref Binding b) {
    const isOutput = param.direction != ParamDirection.in_;
    const kind = isOutput ? param.outKind : param.value.kind;
    SQLSMALLINT cType;
    int sqlType;
    SQLULEN size;

    final switch (kind) {
      case SqlKind.null_, SqlKind.text:
        wstring text = isOutput ? inputText(param.value).toUTF16 : param.value.text.toUTF16;
        cType = SQL_C_WCHAR;
        sqlType = text.length > 4000 ? SQL_WLONGVARCHAR : SQL_WVARCHAR;
        size = isOutput ? outputChars : text.length ? text.length : 1;
        b.text = new wchar[isOutput ? outputChars + 1 : text.length + 1];
        enforceRequest(text.length < b.text.length, "Value of '" ~ param.name ~ "' is too long");
        b.text[0 .. text.length] = text[];
        b.text[text.length] = 0;
        b.pointer = b.text.ptr;
        b.capacity = b.text.length * wchar.sizeof;
        b.indicator = text.length * wchar.sizeof;
        break;
      case SqlKind.boolean:
      case SqlKind.integer:
        b.integer = new long;
        *b.integer = isOutput && !param.value.isNull ? inputNumber!long(param) : param.value.integer;
        cType = SQL_C_LONGLONG;
        sqlType = kind == SqlKind.boolean ? SQL_BIT : SQL_BIGINT;
        size = 19;
        b.pointer = b.integer;
        b.capacity = long.sizeof;
        b.indicator = long.sizeof;
        break;
      case SqlKind.floating:
        b.floating = new double;
        *b.floating = isOutput && !param.value.isNull ? inputNumber!double(param) : param.value.floating;
        cType = SQL_C_DOUBLE;
        sqlType = SQL_DOUBLE;
        size = 15;
        b.pointer = b.floating;
        b.capacity = double.sizeof;
        b.indicator = double.sizeof;
        break;
      case SqlKind.binary:
        b.bytes = param.value.binary.length ? param.value.binary.dup : new ubyte[1];
        cType = SQL_C_BINARY;
        sqlType = param.value.binary.length > 5000 ? SQL_LONGVARBINARY : SQL_VARBINARY;
        size = b.bytes.length;
        b.pointer = b.bytes.ptr;
        b.capacity = b.bytes.length;
        b.indicator = param.value.binary.length;
        break;
    }
    if (param.value.isNull) b.indicator = SQL_NULL_DATA;

    const io = param.direction == ParamDirection.in_ ? SQL_PARAM_INPUT
      : param.direction == ParamDirection.out_ ? SQL_PARAM_OUTPUT : SQL_PARAM_INPUT_OUTPUT;
    check(_api.bindParameter(stmt, index, cast(short) io, cType, cast(short) sqlType, size, 0, b.pointer,
        b.capacity, &b.indicator), SQL_HANDLE_STMT, stmt);
  }

  private ResultSet readResultSet(SQLHSTMT stmt, short columnCount, size_t maxRows) {
    ResultSet set;
    SQLSMALLINT[] types;
    foreach (ushort i; 1 .. cast(ushort)(columnCount + 1)) {
      wchar[256] name = 0;
      SQLSMALLINT nameLength, type, scale, nullable;
      SQLULEN size;
      check(_api.describeCol(stmt, i, name.ptr, cast(short) name.length, &nameLength, &type,
          &size, &scale, &nullable), SQL_HANDLE_STMT, stmt);
      const length = nameLength < name.length ? nameLength : name.length - 1;
      set.columns ~= Column(name[0 .. length].toUTF8, typeName(type), nullable != SQL_NO_NULLS);
      types ~= type;
    }

    while (true) {
      const rc = _api.fetch(stmt);
      if (rc == SQL_NO_DATA) break;
      check(rc, SQL_HANDLE_STMT, stmt);
      if (set.rows.length >= maxRows) {
        set.truncated = true;
        break;
      }
      auto row = new SqlValue[types.length];
      foreach (i, type; types) row[i] = readCell(stmt, cast(ushort)(i + 1), type);
      set.rows ~= row;
    }
    return set;
  }

  private SqlValue readCell(SQLHSTMT stmt, ushort column, SQLSMALLINT type) {
    SQLLEN indicator;
    switch (type) {
      case SQL_BIT, SQL_TINYINT, SQL_SMALLINT, SQL_INTEGER, SQL_BIGINT:
        long value;
        check(_api.getData(stmt, column, SQL_C_LONGLONG, &value, value.sizeof, &indicator),
          SQL_HANDLE_STMT, stmt);
        if (indicator == SQL_NULL_DATA) return SqlValue.init;
        return type == SQL_BIT ? SqlValue(value != 0) : SqlValue(value);
      case SQL_REAL, SQL_FLOAT, SQL_DOUBLE:
        double value;
        check(_api.getData(stmt, column, SQL_C_DOUBLE, &value, value.sizeof, &indicator),
          SQL_HANDLE_STMT, stmt);
        return indicator == SQL_NULL_DATA ? SqlValue.init : SqlValue(value);
      case SQL_BINARY, SQL_VARBINARY, SQL_LONGVARBINARY:
        ubyte[] bytes;
        return readChunks(stmt, column, SQL_C_BINARY, 0, bytes)
          ? SqlValue(bytes.idup) : SqlValue.init;
      default:
        wchar[] text;
        return readChunks(stmt, column, SQL_C_WCHAR, 1, text)
          ? SqlValue(text.toUTF8) : SqlValue.init;
    }
  }

  /// Reads a value of any length; returns false for NULL. `terminator` counts trailing zero elements.
  private bool readChunks(T)(SQLHSTMT stmt, ushort column, SQLSMALLINT cType, size_t terminator, ref T[] data) {
    T[4096] buffer = void;
    enum bytes = buffer.length * T.sizeof;
    const payload = buffer.length - terminator;
    while (true) {
      SQLLEN indicator;
      const rc = _api.getData(stmt, column, cType, buffer.ptr, bytes, &indicator);
      if (rc == SQL_NO_DATA) return true;
      check(rc, SQL_HANDLE_STMT, stmt);
      if (indicator == SQL_NULL_DATA) return false;
      const partial = indicator == SQL_NO_TOTAL || indicator > payload * T.sizeof;
      data ~= buffer[0 .. partial ? payload : indicator / T.sizeof];
      if (!partial) return true;
    }
  }

  private void check(SQLRETURN rc, int handleType, SQLHANDLE handle,
    ErrorKind fallback = ErrorKind.internal) {
    if (succeeded(rc)) return;

    string state, message;
    int code;
    for (short i = 1; i <= 5; i++) { // drivers may report several records
      wchar[6] stateBuffer = 0;
      wchar[2048] textBuffer = 0;
      SQLINTEGER native;
      SQLSMALLINT length;
      if (!succeeded(_api.getDiagRec(cast(short) handleType, handle, i, stateBuffer.ptr, &native,
          textBuffer.ptr, cast(short) textBuffer.length, &length))) break;
      if (i == 1) {
        state = stateBuffer[0 .. 5].toUTF8;
        code = native;
      } else message ~= "; ";
      message ~= textBuffer[0 .. length < textBuffer.length ? length : textBuffer.length - 1].toUTF8;
    }
    auto kind = classifyError(state, code);
    if (kind == ErrorKind.internal) kind = fallback;
    throw new Hana2Exception(kind, message.length ? message : "ODBC call failed without diagnostics",
      state, code);
  }
}

private:

enum size_t outputChars = 5000; // upper limit of NVARCHAR in HANA

/// Memory handed to the driver. Allocated on the heap, so addresses stay valid.
struct Binding {
  wchar[] text;
  ubyte[] bytes;
  long* integer;
  double* floating;
  void* pointer;
  SQLLEN capacity;
  SQLLEN indicator;

  SqlValue outValue(immutable SqlParam param) {
    if (indicator == SQL_NULL_DATA) return SqlValue.init;
    if (integer !is null) return SqlValue(*integer);
    if (floating !is null) return SqlValue(*floating);
    if (indicator == SQL_NO_TOTAL || indicator >= capacity)
      throw new Hana2Exception(ErrorKind.internal,
        "Output parameter '" ~ param.name ~ "' exceeds " ~ outputChars.to!string ~ " characters");
    return SqlValue(text[0 .. indicator / wchar.sizeof].toUTF8);
  }
}

bool succeeded(SQLRETURN rc) @safe pure nothrow @nogc {
  return rc == SQL_SUCCESS || rc == SQL_SUCCESS_WITH_INFO;
}

string inputText(immutable SqlValue v) {
  final switch (v.kind) {
    case SqlKind.null_: return "";
    case SqlKind.boolean, SqlKind.integer: return v.integer.to!string;
    case SqlKind.floating: return v.floating.to!string;
    case SqlKind.text: return v.text;
    case SqlKind.binary:
      throw new Hana2Exception(ErrorKind.badRequest, "Binary INOUT parameters are not supported");
  }
}

T inputNumber(T)(immutable SqlParam p) {
  try return p.value.kind == SqlKind.floating ? p.value.floating.to!T : inputText(p.value).to!T;
  catch (Exception)
    throw new Hana2Exception(ErrorKind.badRequest, "Parameter '" ~ p.name ~ "' must be a number");
}

string typeName(SQLSMALLINT type) {
  switch (type) {
    case SQL_BIT: return "BOOLEAN";
    case SQL_TINYINT: return "TINYINT";
    case SQL_SMALLINT: return "SMALLINT";
    case SQL_INTEGER: return "INTEGER";
    case SQL_BIGINT: return "BIGINT";
    case SQL_REAL: return "REAL";
    case SQL_FLOAT, SQL_DOUBLE: return "DOUBLE";
    case SQL_NUMERIC, SQL_DECIMAL: return "DECIMAL";
    case SQL_CHAR: return "CHAR";
    case SQL_VARCHAR: return "VARCHAR";
    case SQL_WCHAR: return "NCHAR";
    case SQL_WVARCHAR: return "NVARCHAR";
    case SQL_LONGVARCHAR: return "CLOB";
    case SQL_WLONGVARCHAR: return "NCLOB";
    case SQL_BINARY: return "BINARY";
    case SQL_VARBINARY: return "VARBINARY";
    case SQL_LONGVARBINARY: return "BLOB";
    case SQL_TYPE_DATE: return "DATE";
    case SQL_TYPE_TIME: return "TIME";
    case SQL_TYPE_TIMESTAMP: return "TIMESTAMP";
    default: return "SQL_TYPE_" ~ type.to!string;
  }
}
