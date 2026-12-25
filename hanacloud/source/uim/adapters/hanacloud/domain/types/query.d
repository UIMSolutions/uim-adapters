module uim.adapters.hanacloud.domain.types.query;

/// Filter for triggered alerts. Empty fields are not sent.
struct EventQuery {
  string alertState; /// `All` or `Active`
  string severity; /// comma separated: `INFO,NOTICE,WARNING,ERROR`
  string startTimestamp; /// ISO 8601
  string endTimestamp;
}

/// Selects values of metrics or metering.
struct ValuesQuery {
  string names; /// comma separated, for example `HDBCPU,HDBMemoryUsed`
  string startTimestamp; /// ISO 8601
  string endTimestamp;
  string aggregates; /// for example `max`
  uint interval; /// seconds; 0: not sent
  string filter; /// `$filter`, for example `resourceType eq hana-cloud-hdb`
  string orderBy; /// `$orderby`, for example `values/value desc`
}

/// Lists of the Service Manager.
struct ListQuery {
  string fieldQuery; /// for example `name eq 'HC_HDB'`
  string labelQuery;
  uint maxItems; /// 0: not sent
  string token; /// next page, from the previous answer
}
