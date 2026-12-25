/// Lexical helpers for SQL text.
module uim.adapters.hana2.domain.services.sqltext;

import uim.adapters.hana2.domain.exceptions.hana2exception;

@safe:

/// Quotes an identifier so that it can never leave the identifier position.
string quoteIdentifier(string name) {
  import std.algorithm.searching : canFind;
  import std.array : replace;

  enforceRequest(name.length > 0, "Identifier must not be empty");
  enforceRequest(!name.canFind('\0'), "Identifier must not contain NUL");
  return `"` ~ name.replace(`"`, `""`) ~ `"`;
}

/// First keyword in upper case; leading blanks, comments and parentheses are skipped.
string firstKeyword(string sql) pure {
  import std.ascii : isAlpha, isWhite;
  import std.string : indexOf, toUpper;

  size_t i;
  while (i < sql.length) {
    const rest = sql[i .. $];
    if (isWhite(rest[0]) || rest[0] == '(') {
      i++;
    } else if (rest.length >= 2 && rest[0 .. 2] == "--") {
      const end = rest.indexOf('\n');
      if (end < 0) return "";
      i += end + 1;
    } else if (rest.length >= 2 && rest[0 .. 2] == "/*") {
      const end = rest[2 .. $].indexOf("*/");
      if (end < 0) return "";
      i += end + 4;
    } else break;
  }
  const start = i;
  while (i < sql.length && isAlpha(sql[i])) i++;
  return sql[start .. i].toUpper;
}

/// True for statements that may be sent to the query endpoint.
bool isReadStatement(string sql) pure {
  const keyword = firstKeyword(sql);
  return keyword == "SELECT" || keyword == "WITH";
}

/// True for plain DML, i.e. statements that cannot change the state of the session.
bool isSessionNeutral(string sql) pure {
  switch (firstKeyword(sql)) {
    case "SELECT", "WITH", "INSERT", "UPDATE", "DELETE", "UPSERT", "REPLACE", "MERGE":
      return true;
    default:
      return false;
  }
}

unittest {
  import std.exception : assertThrown;

  assert(quoteIdentifier("A") == `"A"`);
  assert(quoteIdentifier(`a" OR "1`) == `"a"" OR ""1"`);
  assertThrown!Hana2Exception(quoteIdentifier(""));

  assert(firstKeyword("  /* x */ -- y\n (select 1") == "SELECT");
  assert(firstKeyword("/* open") == "");
  assert(isReadStatement("WITH a AS (SELECT 1 FROM DUMMY) SELECT * FROM a"));
  assert(!isReadStatement("/* SELECT */ DELETE FROM T"));
  assert(!isSessionNeutral("SET SCHEMA X"));
}
