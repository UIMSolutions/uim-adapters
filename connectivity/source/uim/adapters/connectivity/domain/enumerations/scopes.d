module uim.adapters.connectivity.domain.enumerations.scopes;

/// Where a configuration is stored.
enum Level {
  subaccount, /// visible to all applications of the subaccount
  instance /// only for the service instance; with a subscriber token: its subscription
}

/// What is stored.
enum Kind { destination, certificate, fragment }
