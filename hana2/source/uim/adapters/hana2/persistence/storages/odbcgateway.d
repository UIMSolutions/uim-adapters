/** Connection pool.

  The pool state belongs to the thread of the event loop. The blocking ODBC calls
  run in a task pool of their own, so other requests continue meanwhile. */
module uim.adapters.hana2.persistence.storages.odbcgateway;

import core.time : Duration, MonoTime, seconds;

import vibe.core.concurrency : performInWorker;
import vibe.core.sync : createManualEvent, LocalManualEvent;
import vibe.core.taskpool : TaskPool;

import uim.adapters.hana2.domain.enumerations.errorkind;
import uim.adapters.hana2.domain.exceptions.hana2exception;
import uim.adapters.hana2.domain.types.statement;
import uim.adapters.hana2.persistence.storages.odbcconnection;
import uim.adapters.hana2.persistence.storages.odbclibrary;
import uim.adapters.hana2.ports.gateways.database;

final class OdbcGateway : IDatabaseGateway {
  private {
    OdbcConnection[] _idle;
    LocalManualEvent _released;
    shared(TaskPool) _workers;
    Duration _acquireTimeout;
  }

  this(string library, OdbcOptions options, uint poolSize, Duration acquireTimeout = 10.seconds) @trusted {
    enforceRequest(poolSize > 0, "The pool needs at least one connection");
    auto api = loadOdbc(library);
    foreach (i; 0 .. poolSize) _idle ~= new OdbcConnection(api, options); // connects on first use
    _workers = new shared TaskPool(poolSize, "hana2");
    _released = createManualEvent();
    _acquireTimeout = acquireTimeout;
  }

  StatementResult[] run(immutable(Statement)[] statements, TransactionMode mode) @trusted {
    auto connection = acquire();
    scope (exit) release(connection);

    // The connection is owned by this call until it is released.
    auto outcome = performInWorker(_workers, &runBlocking, cast(shared) connection, statements, mode);
    if (outcome.error) throw outcome.error;
    return outcome.results;
  }

  /// Closes idle connections and stops the workers. Call it after the event loop has ended.
  void close() @trusted {
    foreach (c; _idle) c.close();
    _idle = null;
    _workers.terminate();
  }

  private static Outcome runBlocking(shared(OdbcConnection) connection,
    immutable(Statement)[] statements, TransactionMode mode) nothrow {
    return (cast(OdbcConnection) connection).run(statements, mode);
  }

  private OdbcConnection acquire() {
    const deadline = MonoTime.currTime + _acquireTimeout;
    while (_idle.length == 0) {
      const left = deadline - MonoTime.currTime;
      if (left <= Duration.zero)
        throw new Hana2Exception(ErrorKind.unavailable, "All database connections are in use");
      _released.wait(left, _released.emitCount);
    }
    auto connection = _idle[$ - 1];
    _idle = _idle[0 .. $ - 1];
    return connection;
  }

  private void release(OdbcConnection connection) {
    _idle ~= connection;
    _released.emit();
  }
}
