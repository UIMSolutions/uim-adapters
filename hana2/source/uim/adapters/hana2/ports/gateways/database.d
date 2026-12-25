module uim.adapters.hana2.ports.gateways.database;

import uim.adapters.hana2.domain.types.statement;

/// Driven port: runs statements on the database.
interface IDatabaseGateway {
@safe:
  /** Runs all statements in order on one connection and in one transaction.
    If one of them fails, everything is rolled back and a `Hana2Exception` is thrown. */
  StatementResult[] run(immutable(Statement)[] statements, TransactionMode mode);
}
