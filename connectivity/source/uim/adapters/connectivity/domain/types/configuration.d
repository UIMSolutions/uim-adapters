/** Destinations, certificates and fragments.

  All three are open lists of properties. They keep the JSON object of SAP as it is, so no property gets lost,
  and offer typed access on top. Copies of a value share the same object. */
module uim.adapters.connectivity.domain.types.configuration;

import vibe.data.json;

/// A destination of type `HTTP`, `RFC`, `MAIL` or `LDAP`.
struct Destination {
  mixin Properties!"Name";

@safe:

  this(string name, string type, string url = null) {
    this["Name"] = name;
    this["Type"] = type;
    if (url.length) this["URL"] = url;
  }

  string type() const { return this["Type"]; }
  string url() const { return this["URL"]; }
  string authentication() const { return this["Authentication"]; }
  string proxyType() const { return this["ProxyType"]; }
}

/// A certificate or key store.
struct Certificate {
  mixin Properties!"Name";

@safe:

  /// `content` is encoded in Base64.
  this(string name, string content) {
    this["Name"] = name;
    this["Content"] = content;
  }

  string type() const { return this["Type"]; }
  string content() const { return this["Content"]; }
}

/// Properties that extend or override those of a destination.
struct Fragment {
  mixin Properties!"FragmentName";

  this(string name) @safe { this["FragmentName"] = name; }
}

private mixin template Properties(string nameField) {
  private Json _data;

@safe:

  string name() const { return this[nameField]; }

  /// Value as text; null if the property is missing.
  string opIndex(string property) const {
    if (_data.type != Json.Type.object) return null;
    auto value = property in _data;
    if (!value || value.type == Json.Type.null_ || value.type == Json.Type.undefined) return null;
    return value.type == Json.Type.string ? value.get!string : value.toString;
  }

  /// Sets a property. In a PATCH, `null` deletes it.
  void opIndexAssign(T)(T value, string property) {
    if (_data.type != Json.Type.object) _data = Json.emptyObject;
    static if (is(T == typeof(null))) _data[property] = Json(null);
    else _data[property] = Json(value);
  }

  string[] propertyNames() const {
    string[] names;
    if (_data.type == Json.Type.object)
      foreach (entry; _data.byKeyValue) names ~= entry.key;
    return names;
  }

  /// What `includeMetadata` asked for: `etag`, `modification_time`, `labels`, `owner`, ...
  Json metadata() const {
    if (_data.type == Json.Type.object)
      if (auto value = "$metadata" in _data) return value.clone;
    return Json.emptyObject;
  }

  Json toJson() const { return _data.type == Json.Type.object ? _data.clone : Json.emptyObject; }

  static typeof(this) fromJson(Json data) {
    if (data.type != Json.Type.object) throw new JSONException("A JSON object is expected");
    typeof(this) result;
    result._data = data;
    return result;
  }
}
