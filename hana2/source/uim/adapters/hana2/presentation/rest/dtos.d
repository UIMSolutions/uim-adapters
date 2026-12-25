/// JSON messages of the REST interface.
module uim.adapters.hana2.presentation.rest.dtos;

import vibe.data.json;

struct StatementRequest {
  string sql;
  @optional Json[] params;
}

struct QueryRequest {
  string sql;
  @optional Json[] params;
  @optional size_t limit;
}

struct TransactionRequest {
  StatementRequest[] statements;
}

struct InsertRequest {
  Json[] rows; /// objects: column name -> value
}

struct UpdateRequest {
  Json filter;
  Json values;
}

struct CallRequest {
  @optional Json parameters; /// object: parameter name -> value
}

struct ColumnDto {
  string name;
  string type;
  bool nullable;
}

struct ResultSetDto {
  ColumnDto[] columns;
  Json[] rows;
  size_t rowCount;
  bool truncated; /// more rows exist than were returned
}

struct ExecuteDto {
  long affectedRows;
  ResultSetDto[] resultSets;
}

struct TransactionDto {
  ExecuteDto[] results;
}

struct AffectedDto {
  long affectedRows;
}

struct CallDto {
  Json output;
  ResultSetDto[] resultSets;
}

struct TableDto {
  string schema;
  string name;
  Json[] columns;
  string[] primaryKey;
}

struct HealthDto {
  string status;
}
