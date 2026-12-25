/// REST adapter for the SAP BTP Destination service.
module uim.adapters.connectivity;

public {
  import uim.adapters.connectivity.application.services.destinationservice;
  import uim.adapters.connectivity.domain.enumerations.errorkind;
  import uim.adapters.connectivity.domain.enumerations.scopes;
  import uim.adapters.connectivity.domain.exceptions.destinationexception;
  import uim.adapters.connectivity.domain.services.filter;
  import uim.adapters.connectivity.domain.types.configuration;
  import uim.adapters.connectivity.domain.types.options;
  import uim.adapters.connectivity.domain.types.results;
  import uim.adapters.connectivity.infrastructure.configuration.binding;
  import uim.adapters.connectivity.infrastructure.configuration.settings;
  import uim.adapters.connectivity.infrastructure.factory;
  import uim.adapters.connectivity.infrastructure.gateways.httpdestinationgateway;
  import uim.adapters.connectivity.ports.gateways.destinationgateway;
  import uim.adapters.connectivity.ports.services.destinationservice;
  import uim.adapters.connectivity.presentation.http.server;
  import uim.adapters.connectivity.presentation.rest.api;
  import uim.adapters.connectivity.presentation.rest.controller;
}
