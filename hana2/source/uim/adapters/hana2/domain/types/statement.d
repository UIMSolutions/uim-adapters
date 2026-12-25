module uim.adapters.hana2.domain.types.statement;

import uim.adapters.hana2.domain.types.sqlvalue;

enum ParamDirection { in_, out_, inOut }

struct SqlParam {
  SqlValue value;
  ParamDirection direction;
  string name; /// only needed for output parameters
  SqlKind outKind = SqlKind.text; /// expected type of an output parameter
}

/// A parameterised statement; `?` marks the parameters.
struct Statement {
  string sql;
  immutable(SqlParam)[] params;
  size_t maxRows = 1000; /// limit per result set
}

/// What happens to the transaction once all statements succeeded.
enum TransactionMode { rollback, commit }

struct Column {
  string name;
  string type;
  bool nullable;
}

struct ResultSet {
  Column[] columns;
  SqlValue[][] rows;
  bool truncated; /// more rows existed than `maxRows`
}

struct OutValue {
  string name;
  SqlValue value;
}

struct StatementResult {
  long affectedRows;
  ResultSet[] resultSets;
  OutValue[] outValues;
}
