/** End-to-end test: HTTP client -> REST -> service -> ODBC driver.

  Uses the SQLite ODBC driver as a stand-in and imitates the SYS views of HANA.
  Set HANA2_TEST_SQLITE_ODBC to the path of libsqlite3odbc.so, otherwise it is skipped.
  HANA specific behaviour (stored procedures, error codes, TLS) is not covered. */
module hana2_integration;

import std.conv : to;
import std.process : environment;
import std.stdio : writeln;

import core.time : MonoTime, msecs;

import vibe.core.core : exitEventLoop, runEventLoop, runTask, sleep;
import vibe.data.json;
import vibe.http.client;
import vibe.http.server;
import vibe.stream.operations : readAllUTF8;
import vibe.textfilter.urlencode : urlEncode;

import uim.adapters.hana2;

private enum key = "test-key";

private struct Reply {
  int status;
  Json body_;
}

private Reply call(string base, HTTPMethod verb, string path, string payload = null, string token = key) {
  Reply reply;
  requestHTTP(base ~ path, (scope HTTPClientRequest req) {
    req.method = verb;
    if (token.length) req.headers["Authorization"] = "Bearer " ~ token;
    if (payload.length) req.writeBody(cast(const(ubyte)[]) payload, "application/json");
  }, (scope HTTPClientResponse res) {
    reply.status = res.statusCode;
    const text = res.bodyReader.readAllUTF8;
    try reply.body_ = parseJsonString(text);
    catch (Exception) assert(false, "No JSON: " ~ text);
  });
  return reply;
}

private void expect(Reply r, int status, string file = __FILE__, size_t line = __LINE__) {
  if (r.status != status)
    throw new Exception("Expected " ~ status.to!string ~ ", got " ~ r.status.to!string ~ ": "
        ~ r.body_.toString, file, line);
}

unittest {
  import std.file : mkdirRecurse, rmdirRecurse, tempDir;
  import std.path : buildPath;
  import std.uuid : randomUUID;

  const driver = environment.get("HANA2_TEST_SQLITE_ODBC");
  if (!driver.length) {
    writeln("SKIPPED: hana2_integration (HANA2_TEST_SQLITE_ODBC is not set)");
    return;
  }

  const dir = tempDir.buildPath("hana2-" ~ randomUUID.toString);
  mkdirRecurse(dir);
  scope (exit) rmdirRecurse(dir);

  OdbcOptions options = {
    connectionString: "DRIVER=" ~ driver ~ ";Database=" ~ dir.buildPath("main.db") ~ ";Timeout=5000;",
    initStatements: ["ATTACH DATABASE '" ~ dir.buildPath("sys.db") ~ "' AS SYS"]
  };
  auto gateway = new OdbcGateway("libodbc.so.2", options, 2, 300.msecs);
  scope (exit) gateway.close();
  auto service = new Hana2Service(gateway, ServiceLimits(100, 1000));

  auto http = new HTTPServerSettings;
  http.port = 0;
  http.bindAddresses = ["127.0.0.1"];
  http.errorPageHandler = (req, res, error) @safe { writeErrorPage(req, res, error); };
  auto listener = listenHTTP(http, createRouter(service, key));
  scope (exit) listener.stopListening();
  const base = "http://127.0.0.1:" ~ listener.bindAddresses[0].port.to!string ~ "/api/v1";

  Throwable failure;
  runTask(() nothrow {
    try scenario(base, gateway);
    catch (Throwable t) failure = t;
    exitEventLoop();
  });
  runEventLoop();
  if (failure) throw failure;
  writeln("OK: hana2_integration");
}

private void scenario(string base, OdbcGateway gateway) {
  alias GET = HTTPMethod.GET, POST = HTTPMethod.POST, PATCH = HTTPMethod.PATCH, DELETE = HTTPMethod.DELETE;

  // authentication
  call(base, GET, "/health", null, null).expect(200);
  call(base, GET, "/schemas", null, null).expect(401);
  call(base, GET, "/schemas", null, "wrong").expect(401);
  call(base, GET, "/nothing").expect(404);

  // set-up
  auto r = call(base, POST, "/transaction", `{"statements": [
    {"sql": "CREATE TABLE \"/BIC/T\" (ID BIGINT PRIMARY KEY, NAME VARCHAR(100), PRICE DOUBLE, NOTE LONGVARCHAR, DATA VARBINARY(9000))"},
    {"sql": "CREATE TABLE SYS.SCHEMAS (SCHEMA_NAME VARCHAR(256), SCHEMA_OWNER VARCHAR(256))"},
    {"sql": "CREATE TABLE SYS.TABLE_COLUMNS (SCHEMA_NAME VARCHAR(256), TABLE_NAME VARCHAR(256), COLUMN_NAME VARCHAR(256), POSITION INTEGER, DATA_TYPE_NAME VARCHAR(16), LENGTH INTEGER, SCALE INTEGER, IS_NULLABLE VARCHAR(5), DEFAULT_VALUE VARCHAR(100), COMMENTS VARCHAR(100))"},
    {"sql": "CREATE TABLE SYS.VIEW_COLUMNS (SCHEMA_NAME VARCHAR(256), VIEW_NAME VARCHAR(256), COLUMN_NAME VARCHAR(256), POSITION INTEGER, DATA_TYPE_NAME VARCHAR(16), LENGTH INTEGER, SCALE INTEGER, IS_NULLABLE VARCHAR(5), DEFAULT_VALUE VARCHAR(100), COMMENTS VARCHAR(100))"},
    {"sql": "CREATE TABLE SYS.CONSTRAINTS (SCHEMA_NAME VARCHAR(256), TABLE_NAME VARCHAR(256), COLUMN_NAME VARCHAR(256), POSITION INTEGER, IS_PRIMARY_KEY VARCHAR(5))"},
    {"sql": "INSERT INTO SYS.SCHEMAS VALUES ('MAIN', 'SYSTEM')"},
    {"sql": "INSERT INTO SYS.TABLE_COLUMNS VALUES ('MAIN', '/BIC/T', 'ID', 1, 'BIGINT', 19, 0, 'FALSE', NULL, NULL)"},
    {"sql": "INSERT INTO SYS.CONSTRAINTS VALUES ('MAIN', '/BIC/T', 'ID', 1, 'TRUE')"}]}`);
  r.expect(200);

  // catalog, including an SAP name with slashes
  const table = "/schemas/MAIN/tables/%2FBIC%2FT";
  r = call(base, GET, "/schemas");
  r.expect(200);
  assert(r.body_["rows"][0]["SCHEMA_NAME"] == Json("MAIN"));
  r = call(base, GET, table);
  r.expect(200);
  assert(r.body_["name"] == Json("/BIC/T") && r.body_["primaryKey"][0] == Json("ID"), r.body_.toString);
  assert(r.body_["columns"][0]["DEFAULT_VALUE"].type == Json.Type.null_);
  call(base, GET, "/schemas/MAIN/tables/NONE").expect(404);

  // round trip of all kinds of values; the long text needs several reads
  string longText;
  foreach (i; 0 .. 3000) longText ~= "aä😀";
  auto rows = Json.emptyArray;
  auto row = Json.emptyObject;
  row["ID"] = 9_007_199_254_740_993;
  row["NAME"] = "Süel 😀 'x' \"y\"";
  row["PRICE"] = 1.5;
  row["NOTE"] = longText;
  row["DATA"] = Json(["$binary": Json("AAH/")]);
  rows ~= row;
  foreach (i; 1 .. 6) rows ~= Json(["ID": Json(i), "NAME": Json("N" ~ i.to!string), "PRICE": Json(null)]);
  r = call(base, POST, table ~ "/rows", Json(["rows": rows]).toString);
  r.expect(200);
  assert(r.body_["affectedRows"] == Json(6), r.body_.toString);

  r = call(base, GET, table ~ "/rows?filter=" ~ urlEncode(`{"PRICE": {"gt": 1}}`));
  r.expect(200);
  auto back = r.body_["rows"][0];
  assert(back["ID"] == row["ID"] && back["NAME"] == row["NAME"] && back["PRICE"] == row["PRICE"],
    back["ID"].toString ~ back["NAME"].toString);
  assert(back["NOTE"] == row["NOTE"]);
  assert(back["DATA"] == Json("AAH/"), back["DATA"].toString);

  // paging, order and projection
  r = call(base, GET, table ~ "/rows?select=ID&orderBy=-ID&limit=2&offset=1");
  r.expect(200);
  assert(r.body_["rows"].toString == `[{"ID":5},{"ID":4}]`, r.body_.toString);
  assert(r.body_["truncated"] == Json(true));
  call(base, GET, table ~ "/rows?limit=x").expect(400);
  call(base, GET, table ~ "/rows?filter=nope").expect(400);

  // update and delete need a filter
  r = call(base, PATCH, table ~ "/rows", `{"filter": {"ID": {"in": [1, 2]}}, "values": {"NAME": "new"}}`);
  r.expect(200);
  assert(r.body_["affectedRows"] == Json(2));
  call(base, PATCH, table ~ "/rows", `{"filter": {}, "values": {"NAME": "new"}}`).expect(400);
  call(base, DELETE, table ~ "/rows").expect(400);
  r = call(base, DELETE, table ~ "/rows?filter=" ~ urlEncode(`{"ID": 1}`));
  r.expect(200);
  assert(r.body_["affectedRows"] == Json(1));
  r = call(base, DELETE, table ~ "/rows?filter=" ~ urlEncode(`{"ID": 1}`));
  r.expect(200);
  assert(r.body_["affectedRows"] == Json(0));

  // a parameter is never interpreted as SQL
  r = call(base, POST, "/query", `{"sql": "SELECT COUNT(*) AS N FROM \"/BIC/T\" WHERE NAME = ?", "params": ["x' OR '1'='1"]}`);
  r.expect(200);
  assert(r.body_["rows"][0]["N"].to!string == "0" , r.body_.toString);
  call(base, POST, "/query", `{"sql": "DELETE FROM \"/BIC/T\""}`).expect(400);
  call(base, POST, "/query", `{"sql": `).expect(400);

  // a failing statement rolls back the whole transaction
  r = call(base, POST, "/transaction", `{"statements": [
    {"sql": "INSERT INTO \"/BIC/T\" (ID) VALUES (?)", "params": [77]},
    {"sql": "INSERT INTO \"/BIC/T\" (ID) VALUES (?)", "params": [77]}]}`);
  assert(r.status >= 400 && r.body_["error"]["message"].get!string.length, r.body_.toString);
  r = call(base, GET, table ~ "/rows?filter=" ~ urlEncode(`{"ID": 77}`));
  assert(r.body_["rowCount"] == Json(0));

  // slow statements neither block the event loop nor exceed the pool
  enum slow = `{"sql": "WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 8000000) SELECT MAX(x) AS M FROM c"}`;
  int done;
  void runSlow() nothrow {
    try {
      call(base, POST, "/query", slow).expect(200);
      done++;
    } catch (Exception e) assert(false, e.msg);
  }
  auto tasks = [runTask(&runSlow), runTask(&runSlow)];
  sleep(50.msecs);
  assert(done == 0, "The slow query is too fast for this test");
  const start = MonoTime.currTime;
  call(base, GET, "/health").expect(200);
  assert(MonoTime.currTime - start < 200.msecs && done == 0, "Event loop was blocked");
  call(base, GET, "/schemas").expect(503); // both connections are busy
  foreach (t; tasks) t.join();
  assert(done == 2);
  call(base, GET, "/schemas").expect(200);
}

void main() {} // the tests run before main
