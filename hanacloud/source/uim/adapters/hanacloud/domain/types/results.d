module uim.adapters.hanacloud.domain.types.results;

import vibe.data.json : Json;

/// Makes a database reachable from a Cloud Foundry space or a Kyma namespace.
struct InstanceMapping {
  string platform; /// `cloudfoundry` or `kubernetes`
  string primaryId; /// organization GUID or cluster ID
  string secondaryId; /// space GUID or namespace
  bool isDefault;
}

/// Result of a change in the Service Manager.
struct ChangeResult {
  bool completed; /// false: still running, see `operationId`
  string instanceId;
  string operationId;
  Json instance; /// the instance if SAP returned it, otherwise null
}
