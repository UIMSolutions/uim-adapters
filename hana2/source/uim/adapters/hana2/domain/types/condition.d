module uim.adapters.hana2.domain.types.condition;

import uim.adapters.hana2.domain.types.sqlvalue;

enum CompareOp { eq, ne, lt, le, gt, ge, like, in_, isNull, isNotNull }

/// One comparison of a row filter; several conditions are combined with AND.
struct Condition {
  string column;
  CompareOp op;
  SqlValue[] values;
}

struct OrderBy {
  string column;
  bool descending;
}

struct ColumnValue {
  string column;
  SqlValue value;
}
