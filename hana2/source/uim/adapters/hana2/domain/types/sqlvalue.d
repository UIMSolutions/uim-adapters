module uim.adapters.hana2.domain.types.sqlvalue;

enum SqlKind { null_, boolean, integer, floating, text, binary }

/** A single SQL value.

  DECIMAL, date and time values are carried as `text`, so no precision is lost.
  The struct only references immutable data and can be passed between threads. */
struct SqlValue {
  SqlKind kind;
  long integer; /// also holds 0/1 for `boolean`
  double floating = 0;
  string text;
  immutable(ubyte)[] binary;

@safe pure nothrow @nogc:

  this(bool value) { kind = SqlKind.boolean; integer = value; }
  this(int value) { kind = SqlKind.integer; integer = value; }
  this(long value) { kind = SqlKind.integer; integer = value; }
  this(double value) { kind = SqlKind.floating; floating = value; }
  this(string value) { kind = SqlKind.text; text = value; }
  this(immutable(ubyte)[] value) { kind = SqlKind.binary; binary = value; }

  bool isNull() const { return kind == SqlKind.null_; }
}

unittest {
  assert(SqlValue.init.isNull);
  assert(SqlValue(true).kind == SqlKind.boolean);
  assert(SqlValue(42L).integer == 42);
  assert(SqlValue("x").text == "x");
}
