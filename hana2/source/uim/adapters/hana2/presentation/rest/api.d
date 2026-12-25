/// REST interface. `RestInterfaceClient!IHana2Api` gives a typed D client.
module uim.adapters.hana2.presentation.rest.api;

import vibe.http.common : HTTPMethod;
import vibe.web.rest;

import uim.adapters.hana2.presentation.rest.dtos;

@path("/api/v1/")
interface IHana2Api {
@safe:
  /// Liveness of the adapter; does not touch the database.
  @method(HTTPMethod.GET) @path("health")
  HealthDto health();

  @method(HTTPMethod.GET) @path("info")
  ResultSetDto info();

  // --- raw SQL ---

  @method(HTTPMethod.POST) @path("query")
  ResultSetDto query(@viaBody() QueryRequest request);

  @method(HTTPMethod.POST) @path("execute")
  ExecuteDto execute(@viaBody() StatementRequest request);

  @method(HTTPMethod.POST) @path("transaction")
  TransactionDto transaction(@viaBody() TransactionRequest request);

  // --- catalog ---

  @method(HTTPMethod.GET) @path("schemas")
  ResultSetDto schemas();

  @method(HTTPMethod.GET) @path("schemas/:schema/tables")
  ResultSetDto tables(string _schema);

  @method(HTTPMethod.GET) @path("schemas/:schema/views")
  ResultSetDto views(string _schema);

  @method(HTTPMethod.GET) @path("schemas/:schema/procedures")
  ResultSetDto procedures(string _schema);

  /// Columns and primary key of a table or view.
  @method(HTTPMethod.GET) @path("schemas/:schema/tables/:table")
  TableDto describe(string _schema, string _table);

  // --- rows of a table or view ---

  @method(HTTPMethod.GET) @path("schemas/:schema/tables/:table/rows")
  ResultSetDto rows(string _schema, string _table, @viaQuery("select") string select = "", @viaQuery("filter") string filter = "",
    @viaQuery("orderBy") string orderBy = "", @viaQuery("limit") size_t limit = 0, @viaQuery("offset") size_t offset = 0);

  @method(HTTPMethod.POST) @path("schemas/:schema/tables/:table/rows")
  AffectedDto insertRows(string _schema, string _table, @viaBody() InsertRequest request);

  @method(HTTPMethod.PATCH) @path("schemas/:schema/tables/:table/rows")
  AffectedDto updateRows(string _schema, string _table, @viaBody() UpdateRequest request);

  @method(HTTPMethod.DELETE) @path("schemas/:schema/tables/:table/rows")
  AffectedDto deleteRows(string _schema, string _table, @viaQuery("filter") string filter = "");

  // --- procedures ---

  @method(HTTPMethod.POST) @path("schemas/:schema/procedures/:procedure/call")
  CallDto callProcedure(string _schema, string _procedure, @viaBody() CallRequest request);
}
