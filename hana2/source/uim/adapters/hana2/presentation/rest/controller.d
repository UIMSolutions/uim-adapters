module uim.adapters.hana2.presentation.rest.controller;

import std.algorithm.iteration : map;
import std.array : array;

import vibe.data.json;

import uim.adapters.hana2.domain.types.sqlvalue;
import uim.adapters.hana2.domain.types.statement;
import uim.adapters.hana2.domain.services.sqlbuilder : inParam;
import uim.adapters.hana2.ports.services.hana2service;
import uim.adapters.hana2.presentation.rest.api;
import uim.adapters.hana2.presentation.rest.dtos;
import uim.adapters.hana2.presentation.rest.jsonmapper;

/// Translates REST calls to the service port.
class Hana2Controller : IHana2Api {
  private IHana2Service _service;

@safe:

  this(IHana2Service service) { _service = service; }

  HealthDto health() { return HealthDto("ok"); }
  ResultSetDto info() { return toDto(_service.databaseInfo()); }

  ResultSetDto query(QueryRequest request) {
    return toDto(_service.query(request.sql, toSqlValues(request.params), request.limit));
  }

  ExecuteDto execute(StatementRequest request) {
    return toDto(_service.execute(request.sql, toSqlValues(request.params)));
  }

  TransactionDto transaction(TransactionRequest request) {
    Statement[] statements;
    foreach (st; request.statements) {
      immutable(SqlParam)[] params;
      foreach (v; toSqlValues(st.params)) params ~= inParam(v);
      statements ~= Statement(st.sql, params);
    }
    return TransactionDto(_service.transaction(statements).map!(r => toDto(r)).array);
  }

  ResultSetDto schemas() { return toDto(_service.schemas()); }
  ResultSetDto tables(string _schema) { return toDto(_service.tables(_schema)); }
  ResultSetDto views(string _schema) { return toDto(_service.views(_schema)); }
  ResultSetDto procedures(string _schema) { return toDto(_service.procedures(_schema)); }

  TableDto describe(string _schema, string _table) {
    auto found = _service.describe(_schema, _table);
    return TableDto(_schema, _table, toObjects(found.columns), found.primaryKey);
  }

  ResultSetDto rows(string _schema, string _table, string select = "", string filter = "",
    string orderBy = "", size_t limit = 0, size_t offset = 0) {
    return toDto(_service.selectRows(_schema, _table, splitList(select), parseFilter(filter),
        parseOrder(orderBy), limit, offset));
  }

  AffectedDto insertRows(string _schema, string _table, InsertRequest request) {
    return AffectedDto(_service.insertRows(_schema, _table,
        request.rows.map!(r => toColumnValues(r, "rows")).array));
  }

  AffectedDto updateRows(string _schema, string _table, UpdateRequest request) {
    return AffectedDto(_service.updateRows(_schema, _table,
        toColumnValues(request.values, "values"), toConditions(request.filter)));
  }

  AffectedDto deleteRows(string _schema, string _table, string filter = "") {
    return AffectedDto(_service.deleteRows(_schema, _table, parseFilter(filter)));
  }

  CallDto callProcedure(string _schema, string _procedure, CallRequest request) {
    SqlValue[string] args;
    if (request.parameters.type != Json.Type.undefined)
      foreach (v; toColumnValues(request.parameters, "parameters")) args[v.column] = v.value;

    auto result = _service.callProcedure(_schema, _procedure, args);
    auto output = Json.emptyObject;
    foreach (o; result.outValues) output[o.name] = toJson(o.value);
    return CallDto(output, result.resultSets.map!(s => toDto(s)).array);
  }
}
