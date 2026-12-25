/** Loads the ODBC driver manager at runtime.

  No development package is needed to build the adapter, and the library can be
  chosen by configuration. */
module uim.adapters.hana2.persistence.storages.odbclibrary;

import etc.c.odbc;

import uim.adapters.hana2.domain.enumerations.errorkind;
import uim.adapters.hana2.domain.exceptions.hana2exception;

version (Posix) {} else static assert(false, "Only POSIX systems are supported");

// Constants that `etc.c.odbc` lacks or only offers as `int` functions.
enum SQLSMALLINT SQL_C_WCHAR = -8;
enum SQLSMALLINT SQL_C_BINARY = -2;
enum SQLSMALLINT SQL_C_DOUBLE = 8;
enum SQLSMALLINT SQL_C_LONGLONG = -25; // SQL_C_SBIGINT
enum SQLINTEGER SQL_ATTR_QUERY_TIMEOUT = 0;
enum SQLINTEGER SQL_ATTR_AUTOCOMMIT = 102;
enum SQLINTEGER SQL_ATTR_LOGIN_TIMEOUT = 103;

// unixODBC uses UTF-16 code units for SQLWCHAR.
extern (C) nothrow @nogc {
  alias FnAllocHandle = SQLRETURN function(SQLSMALLINT, SQLHANDLE, SQLHANDLE*);
  alias FnFreeHandle = SQLRETURN function(SQLSMALLINT, SQLHANDLE);
  alias FnSetEnvAttr = SQLRETURN function(SQLHENV, SQLINTEGER, SQLPOINTER, SQLINTEGER);
  alias FnSetConnectAttr = SQLRETURN function(SQLHDBC, SQLINTEGER, SQLPOINTER, SQLINTEGER);
  alias FnGetConnectAttr = SQLRETURN function(SQLHDBC, SQLINTEGER, SQLPOINTER, SQLINTEGER, SQLINTEGER*);
  alias FnSetStmtAttr = SQLRETURN function(SQLHSTMT, SQLINTEGER, SQLPOINTER, SQLINTEGER);
  alias FnDriverConnect = SQLRETURN function(SQLHDBC, void*, const(wchar)*, SQLSMALLINT, wchar*,
    SQLSMALLINT, SQLSMALLINT*, SQLUSMALLINT);
  alias FnDisconnect = SQLRETURN function(SQLHDBC);
  alias FnEndTran = SQLRETURN function(SQLSMALLINT, SQLHANDLE, SQLSMALLINT);
  alias FnPrepare = SQLRETURN function(SQLHSTMT, const(wchar)*, SQLINTEGER);
  alias FnBindParameter = SQLRETURN function(SQLHSTMT, SQLUSMALLINT, SQLSMALLINT, SQLSMALLINT,
    SQLSMALLINT, SQLULEN, SQLSMALLINT, SQLPOINTER, SQLLEN, SQLLEN*);
  alias FnStatement = SQLRETURN function(SQLHSTMT);
  alias FnFreeStmt = SQLRETURN function(SQLHSTMT, SQLUSMALLINT);
  alias FnNumResultCols = SQLRETURN function(SQLHSTMT, SQLSMALLINT*);
  alias FnRowCount = SQLRETURN function(SQLHSTMT, SQLLEN*);
  alias FnDescribeCol = SQLRETURN function(SQLHSTMT, SQLUSMALLINT, wchar*, SQLSMALLINT,
    SQLSMALLINT*, SQLSMALLINT*, SQLULEN*, SQLSMALLINT*, SQLSMALLINT*);
  alias FnGetData = SQLRETURN function(SQLHSTMT, SQLUSMALLINT, SQLSMALLINT, SQLPOINTER, SQLLEN, SQLLEN*);
  alias FnGetDiagRec = SQLRETURN function(SQLSMALLINT, SQLHANDLE, SQLSMALLINT, wchar*, SQLINTEGER*,
    wchar*, SQLSMALLINT, SQLSMALLINT*);
}

/// Resolved entry points of the driver manager.
struct OdbcApi {
  @(`SQLAllocHandle`) FnAllocHandle allocHandle;
  @(`SQLFreeHandle`) FnFreeHandle freeHandle;
  @(`SQLSetEnvAttr`) FnSetEnvAttr setEnvAttr;
  @(`SQLSetConnectAttr`) FnSetConnectAttr setConnectAttr;
  @(`SQLGetConnectAttr`) FnGetConnectAttr getConnectAttr;
  @(`SQLSetStmtAttr`) FnSetStmtAttr setStmtAttr;
  @(`SQLDriverConnectW`) FnDriverConnect driverConnect;
  @(`SQLDisconnect`) FnDisconnect disconnect;
  @(`SQLEndTran`) FnEndTran endTran;
  @(`SQLPrepareW`) FnPrepare prepare;
  @(`SQLBindParameter`) FnBindParameter bindParameter;
  @(`SQLExecute`) FnStatement execute;
  @(`SQLFetch`) FnStatement fetch;
  @(`SQLMoreResults`) FnStatement moreResults;
  @(`SQLFreeStmt`) FnFreeStmt freeStmt;
  @(`SQLNumResultCols`) FnNumResultCols numResultCols;
  @(`SQLRowCount`) FnRowCount rowCount;
  @(`SQLDescribeColW`) FnDescribeCol describeCol;
  @(`SQLGetData`) FnGetData getData;
  @(`SQLGetDiagRecW`) FnGetDiagRec getDiagRec;
}

/// Loads `path` and resolves all functions. The library stays loaded until the process ends.
OdbcApi loadOdbc(string path) @trusted {
  import core.sys.posix.dlfcn : dlerror, dlopen, dlsym, RTLD_LOCAL, RTLD_NOW;
  import std.string : fromStringz, toStringz;

  auto handle = dlopen(path.toStringz, RTLD_NOW | RTLD_LOCAL);
  if (handle is null)
    throw new Hana2Exception(ErrorKind.unavailable,
      "Cannot load the ODBC driver manager: " ~ dlerror().fromStringz.idup);

  OdbcApi api;
  static foreach (i, field; OdbcApi.tupleof) {{
    enum symbol = __traits(getAttributes, field)[0];
    auto address = dlsym(handle, symbol);
    if (address is null)
      throw new Hana2Exception(ErrorKind.unavailable, path ~ " does not export " ~ symbol);
    api.tupleof[i] = cast(typeof(field)) address;
  }}
  return api;
}
