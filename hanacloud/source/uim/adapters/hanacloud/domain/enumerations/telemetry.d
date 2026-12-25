module uim.adapters.hanacloud.domain.enumerations.telemetry;

/// The two APIs with definitions and values. The names are the first path segment at SAP.
enum Telemetry : string {
  metrics = "metrics",
  metering = "metering"
}
