module uim.adapters.hana2.persistence.storages.connectionstring;

@safe:

/// Connection data of a HANA database, see the ODBC chapter of the SAP HANA client documentation.
struct HanaEndpoint {
  string driver = "HDBODBC";
  string host = "localhost";
  ushort port = 30_015;
  string user;
  string password;
  string databaseName; /// tenant; only needed when connecting through the SYSTEMDB port
  string schema;
  bool encrypt = true;
  bool validateCertificate = true;
}

string buildConnectionString(HanaEndpoint e) pure {
  import std.conv : to;

  string s = "DRIVER={" ~ e.driver ~ "};SERVERNODE=" ~ escapeValue(e.host ~ ":" ~ e.port.to!string)
    ~ ";UID=" ~ escapeValue(e.user) ~ ";PWD=" ~ escapeValue(e.password);
  if (e.databaseName.length) s ~= ";DATABASENAME=" ~ escapeValue(e.databaseName);
  if (e.schema.length) s ~= ";CURRENTSCHEMA=" ~ escapeValue(e.schema);
  s ~= ";ENCRYPT=" ~ (e.encrypt ? "TRUE" : "FALSE");
  if (e.encrypt) s ~= ";sslValidateCertificate=" ~ (e.validateCertificate ? "TRUE" : "FALSE");
  return s;
}

/// Values with special characters are put in braces, as ODBC defines it.
private string escapeValue(string value) pure {
  import std.array : replace;
  import std.string : indexOfAny, strip;

  if (value.indexOfAny("[]{}(),;?*=!@") < 0 && value.strip == value) return value;
  return "{" ~ value.replace("}", "}}") ~ "}";
}

unittest {
  HanaEndpoint e = {host: "h", user: "U", password: "a;PWD=}x"};
  assert(buildConnectionString(e) == "DRIVER={HDBODBC};SERVERNODE=h:30015;UID=U;PWD={a;PWD=}}x}"
      ~ ";ENCRYPT=TRUE;sslValidateCertificate=TRUE");
}
