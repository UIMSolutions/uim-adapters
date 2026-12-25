module uim.adapters.hana2.ports.services.hana2service;

import uim.adapters.hana2.domain.types.condition;
import uim.adapters.hana2.domain.types.sqlvalue;
import uim.adapters.hana2.domain.types.statement;

struct TableColumns {
  ResultSet columns;
  string[] primaryKey;
}

/// Driving port: everything the presentation layer can ask for.
interface IHana2Service {
@safe:
  ResultSet databaseInfo();
  ResultSet schemas();
  ResultSet tables(string schema);
  ResultSet views(string schema);
  ResultSet procedures(string schema);
  TableColumns describe(string schema, string table);

  /// `limit` 0 selects the configured default.
  ResultSet query(string sql, SqlValue[] params, size_t limit);
  StatementResult execute(string sql, SqlValue[] params);
  StatementResult[] transaction(Statement[] statements);

  ResultSet selectRows(string schema, string table, string[] columns, Condition[] filter,
    OrderBy[] order, size_t limit, size_t offset);
  long insertRows(string schema, string table, ColumnValue[][] rows);
  long updateRows(string schema, string table, ColumnValue[] values, Condition[] filter);
  long deleteRows(string schema, string table, Condition[] filter);

  StatementResult callProcedure(string schema, string procedure, SqlValue[string] args);
}
