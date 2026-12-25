/// Translates the REST interfaces to the service port.
module uim.adapters.connectivity.presentation.rest.controller;

import std.algorithm.iteration : map;
import std.array : array;

import uim.adapters.connectivity.domain.enumerations.scopes;
import uim.adapters.connectivity.domain.types.configuration;
import uim.adapters.connectivity.domain.types.options;
import uim.adapters.connectivity.domain.types.results;
import uim.adapters.connectivity.ports.services.destinationservice;
import uim.adapters.connectivity.presentation.rest.api;

class DestinationServiceController : IDestinationServiceApi {
  private {
    IDestinationService _service;
    ILevelApi _subaccount;
    ILevelApi _instance;
    ITrustApi _trust;
  }

@safe:

  this(IDestinationService service) {
    _service = service;
    _subaccount = new LevelController(service, Level.subaccount);
    _instance = new LevelController(service, Level.instance);
    _trust = new TrustController(service);
  }

  Health health() { return Health("ok"); }
  Lookup find(string _name) { return _service.find(_name, LookupOptions.init); }
  Lookup findWith(string _name, LookupOptions options) { return _service.find(_name, options); }

  Lookup consume(string _name, LookupOptions options, string level = "") {
    return _service.consume(_name, level, options);
  }

  ILevelApi subaccount() { return _subaccount; }
  ILevelApi instance() { return _instance; }
  ITrustApi trust() { return _trust; }
  void resetIdentityCache() { _service.resetIdentityCache(); }
}

private:

class LevelController : ILevelApi {
  private {
    IDestinationCollection _destinations;
    ICertificateCollection _certificates;
    IFragmentCollection _fragments;
  }

@safe:

  this(IDestinationService service, Level level) {
    _destinations = new DestinationCollection(service, level);
    _certificates = new CertificateCollection(service, level);
    _fragments = new FragmentCollection(service, level);
  }

  IDestinationCollection destinations() { return _destinations; }
  ICertificateCollection certificates() { return _certificates; }
  IFragmentCollection fragments() { return _fragments; }
}

/// What all kinds of configurations have in common.
mixin template Collection(T, Kind kind) {
  private {
    IDestinationService _service;
    Level _level;
  }

@safe:

  this(IDestinationService service, Level level) {
    _service = service;
    _level = level;
  }

  ChangeResult create(T item, string includeMetadata = "") {
    return _service.create(_level, kind, item.toJson, includeMetadata);
  }

  ChangeResult update(T item) { return _service.update(_level, kind, item.toJson); }
  Removed remove(string _name) { return _service.remove(_level, kind, _name); }
  Label[] labels(string _name) { return _service.labels(_level, kind, _name); }
  void setLabels(string _name, Label[] labels) { _service.setLabels(_level, kind, _name, labels); }
  void addLabels(string _name, Label[] labels) { _service.addLabels(_level, kind, _name, labels); }
  void removeLabels(string _name, Label[] labels) { _service.removeLabels(_level, kind, _name, labels); }

  private Page!T read(ListOptions options) {
    auto page = _service.list(_level, kind, options);
    return Page!T(page.items.map!(i => T.fromJson(i)).array, page.pageCount, page.entityCount, page.hasNext);
  }

  private Document!T read(string name, string ifNoneMatch, string ifMatch) {
    auto document = _service.get(_level, kind, name, ifNoneMatch, ifMatch);
    return Document!T(document.etag, document.notModified, T.fromJson(document.item));
  }
}

/// Conditional requests, paging and bulk requests, which SAP does not offer for fragments.
mixin template BulkCollection(T, Kind kind) {
@safe:

  Page!T list(string filter = "", string includeMetadata = "", bool namesOnly = false, uint page = 0,
    uint pageSize = 0, bool count = false) {
    return read(ListOptions(filter, includeMetadata, namesOnly, page, pageSize, count));
  }

  Document!T get(string _name, string ifNoneMatch = "", string ifMatch = "") {
    return read(_name, ifNoneMatch, ifMatch);
  }

  ChangeResult[] createAll(T[] items, string includeMetadata = "") {
    return _service.createAll(_level, kind, items.map!(i => i.toJson).array, includeMetadata);
  }

  ChangeResult[] updateAll(T[] items) {
    return _service.updateAll(_level, kind, items.map!(i => i.toJson).array);
  }

  RemovedList removeAll(string[] names) { return _service.removeAll(_level, kind, names); }
}

class DestinationCollection : IDestinationCollection {
  mixin Collection!(Destination, Kind.destination);
  mixin BulkCollection!(Destination, Kind.destination);

  void patch(Destination changes) @safe { _service.patch(_level, Kind.destination, changes.toJson); }
}

class CertificateCollection : ICertificateCollection {
  mixin Collection!(Certificate, Kind.certificate);
  mixin BulkCollection!(Certificate, Kind.certificate);

@safe:
  PublicKey[] publicKeys(string _name) { return _service.publicKeys(_level, _name); }
  ChangeResult generate(CertificateRequest request) { return _service.generateCertificate(_level, request, false); }
  ChangeResult regenerate(CertificateRequest request) { return _service.generateCertificate(_level, request, true); }
}

class FragmentCollection : IFragmentCollection {
  mixin Collection!(Fragment, Kind.fragment);

@safe:
  Page!Fragment list(string filter = "", string includeMetadata = "") {
    return read(ListOptions(filter, includeMetadata));
  }

  Document!Fragment get(string _name) { return read(_name, null, null); }
  void patch(Fragment changes) { _service.patch(_level, Kind.fragment, changes.toJson); }
}

class TrustController : ITrustApi {
  private IDestinationService _service;

@safe:
  this(IDestinationService service) { _service = service; }

  SamlMetadata metadata() { return _service.samlMetadata(); }
  TrustCertificate certificate() { return _service.trustCertificate(false); }
  TrustCertificate renew() { return _service.renewTrustCertificate(false); }
  TrustCertificate passiveCertificate() { return _service.trustCertificate(true); }
  TrustCertificate renewPassive() { return _service.renewTrustCertificate(true); }
  Removed removePassive() { return _service.removePassiveTrustCertificate(); }
  TrustCertificatePair rotate() { return _service.rotateTrustCertificates(); }
}
