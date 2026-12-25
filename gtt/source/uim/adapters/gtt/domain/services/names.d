/// Names that become path segments at SAP.
module uim.adapters.gtt.domain.services.names;

import uim.adapters.gtt.domain.exceptions.gttexception;

@safe:

/** Checks a path segment and returns it. Only letters, digits, `-` and `_` are allowed, with
  single dots in between, so it cannot lead to another endpoint. */
string checkName(string value, string what) {
  import std.algorithm.iteration : splitter;
  import std.algorithm.searching : all;
  import std.ascii : isAlphaNum;
  import std.utf : byCodeUnit;

  enforceRequest(value.length > 0 && value.length <= 255
      && value.splitter('.').all!(part => part.length > 0
        && part.byCodeUnit.all!(c => c.isAlphaNum || c == '-' || c == '_')),
    "Invalid " ~ what);
  return value;
}

/// Expands `sof` to `com.<tenant>.gtt.app.sof`. A name with dots is a complete namespace already.
string modelNamespace(string tenant, string model) {
  import std.algorithm.searching : canFind;

  checkName(model, "model");
  if (model.canFind('.')) return model;
  enforceRequest(tenant.length > 0,
    "No tenant name is configured, use the complete model namespace instead of '" ~ model ~ "'");
  return "com." ~ checkName(tenant, "tenant name") ~ ".gtt.app." ~ model;
}

/** Complete name of a service. SAP names it `<model><suffix>` when it generates it;
  `service` overrides that, for example `TFOService` in `com.sap.gtt.app.tfo`. */
string serviceName(string namespace, string service, string suffix) {
  import std.string : lastIndexOf;

  if (!service.length) service = namespace[namespace.lastIndexOf('.') + 1 .. $] ~ suffix;
  return namespace ~ "." ~ checkName(service, "service");
}

unittest {
  import std.exception : assertThrown;

  assert(checkName("i18n_de.properties", "file") == "i18n_de.properties");
  foreach (bad; ["", ".", "..", "a..b", ".a", "a.", "a/b", "a?b", "a%2Fb", "a'b", "ä"])
    assertThrown!GttException(checkName(bad, "name"));

  assert(modelNamespace("t1", "sof") == "com.t1.gtt.app.sof");
  assert(modelNamespace("", "com.sap.gtt.app.tfo") == "com.sap.gtt.app.tfo");
  assertThrown!GttException(modelNamespace("", "sof"));

  assert(serviceName("com.t1.gtt.app.sof", "", "WriteService") == "com.t1.gtt.app.sof.sofWriteService");
  assert(serviceName("com.sap.gtt.app.tfo", "TFOService", "Service") == "com.sap.gtt.app.tfo.TFOService");
}
