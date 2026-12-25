module uim.adapters.gtt.domain.enumerations.idockind;

/// The endpoints for EM IDocs. The values are the last path segment at SAP.
enum IdocKind : string {
  trackedProcess = "TrackedProcess", /// `EHPOST01`
  event = "Event", /// `EVMSTA02`
  trackedProcessAndEvent = "TrackedProcessAndEvent"
}
