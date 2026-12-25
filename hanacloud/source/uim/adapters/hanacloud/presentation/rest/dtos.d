/// JSON messages of the REST interface that the adapter defines itself.
module uim.adapters.hanacloud.presentation.rest.dtos;

import vibe.data.json;

struct HealthDto {
  string status;
}

struct MappingDto {
  string platform; /// `cloudfoundry` or `kubernetes`
  string primaryId; /// organization GUID or cluster ID
  @optional string secondaryId; /// space GUID or namespace
  @optional bool isDefault;
}

struct MappingListDto {
  MappingDto[] mappings;
}

struct MappingCreatedDto {
  bool created; /// false: the mapping already existed
}

struct MappingRemovedDto {
  bool removed;
}

struct ChangeDto {
  bool completed; /// false: still running, poll the operation
  string instanceId;
  string operationId; /// empty if completed
  Json instance; /// null if SAP did not return it
}
