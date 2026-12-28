#ifndef KSHIFT_FFI_H
#define KSHIFT_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void *KshiftClientHandle;
typedef void *KshiftSubscriptionHandle;
typedef void *KshiftCancelHandle;

typedef enum KshiftStatus {
  KSHIFT_STATUS_OK = 0,
  KSHIFT_STATUS_INVALID_ARGUMENT = 1,
  KSHIFT_STATUS_INVALID_HANDLE = 2,
  KSHIFT_STATUS_INVALID_STATE = 3,
  KSHIFT_STATUS_INVALID_UTF8 = 4,
  KSHIFT_STATUS_MESSAGE_TOO_LARGE = 5,
  KSHIFT_STATUS_DEADLINE_EXCEEDED = 6,
  KSHIFT_STATUS_CANCELLED = 7,
  KSHIFT_STATUS_UNAUTHENTICATED = 8,
  KSHIFT_STATUS_PERMISSION_DENIED = 9,
  KSHIFT_STATUS_NOT_FOUND = 10,
  KSHIFT_STATUS_CONFLICT = 11,
  KSHIFT_STATUS_RESET_REQUIRED = 12,
  KSHIFT_STATUS_RESOURCE_EXHAUSTED = 13,
  KSHIFT_STATUS_UNAVAILABLE = 14,
  KSHIFT_STATUS_PROTOCOL_ERROR = 15,
  KSHIFT_STATUS_INTERNAL = 16
} KshiftStatus;

typedef struct KshiftSlice {
  const uint8_t *data;
  size_t len;
} KshiftSlice;

typedef struct KshiftBuffer {
  uint8_t *data;
  size_t len;
  size_t capacity;
} KshiftBuffer;

typedef struct KshiftClientConfig {
  KshiftSlice endpoint_utf8;
  KshiftSlice ca_pem;
  KshiftSlice tls_domain_utf8;
  uint64_t default_deadline_ms;
  size_t max_response_bytes;
} KshiftClientConfig;

/* Every string and JSON input uses an explicit byte length. */
KshiftStatus kshift_client_create(const KshiftClientConfig *config,
                                  KshiftClientHandle *out_client);
KshiftStatus kshift_client_destroy(KshiftClientHandle client);

/* Tokens are bounded ASCII bytes. They are never logged or returned. */
KshiftStatus kshift_client_update_token(KshiftClientHandle client,
                                        KshiftSlice token_utf8);
KshiftStatus kshift_client_clear_token(KshiftClientHandle client);
KshiftStatus kshift_client_clear_caches(KshiftClientHandle client);
KshiftStatus kshift_client_clear_project_cache(KshiftClientHandle client,
                                                KshiftSlice project_id_utf8);
KshiftStatus kshift_client_cache_attachment(KshiftClientHandle client,
                                            KshiftSlice sha256_hex_utf8,
                                            KshiftSlice bytes);
KshiftStatus kshift_client_get_cached_attachment(KshiftClientHandle client,
                                                 KshiftSlice sha256_hex_utf8,
                                                 KshiftBuffer *out_bytes);
KshiftStatus kshift_client_clear_attachment_cache(KshiftClientHandle client);

KshiftStatus kshift_client_list_projects(KshiftClientHandle client,
                                         uint64_t deadline_ms,
                                         KshiftCancelHandle cancel,
                                         KshiftBuffer *out_json);
KshiftStatus kshift_client_list_workspaces(KshiftClientHandle client,
                                           uint64_t deadline_ms,
                                           KshiftCancelHandle cancel,
                                           KshiftBuffer *out_json);
KshiftStatus kshift_client_list_workspace_projects(KshiftClientHandle client,
                                                    KshiftSlice workspace_id_utf8,
                                                    uint64_t deadline_ms,
                                                    KshiftCancelHandle cancel,
                                                    KshiftBuffer *out_json);
KshiftStatus kshift_client_get_workspace_snapshot(KshiftClientHandle client,
                                                   KshiftSlice workspace_id_utf8,
                                                   uint64_t deadline_ms,
                                                   KshiftCancelHandle cancel,
                                                   KshiftBuffer *out_json);
KshiftStatus kshift_client_search_workspace_member_candidates(
    KshiftClientHandle client, KshiftSlice input_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_execute_workspace_command(
    KshiftClientHandle client, KshiftSlice command_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_create_workspace_invite_link(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_list_workspace_invite_links(
    KshiftClientHandle client, KshiftSlice workspace_id_utf8, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_revoke_workspace_invite_link(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_accept_workspace_invite_link(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_sign_in_with_apple(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_get_snapshot(KshiftClientHandle client,
                                         KshiftSlice project_id_utf8,
                                         uint64_t deadline_ms,
                                         KshiftCancelHandle cancel,
                                         KshiftBuffer *out_json);
KshiftStatus kshift_client_list_github_work_items(KshiftClientHandle client,
                                                   KshiftSlice project_id_utf8,
                                                   uint64_t deadline_ms,
                                                   KshiftCancelHandle cancel,
                                                   KshiftBuffer *out_json);
KshiftStatus kshift_client_list_github_connections(KshiftClientHandle client,
                                                    uint64_t deadline_ms,
                                                    KshiftCancelHandle cancel,
                                                    KshiftBuffer *out_json);
KshiftStatus kshift_client_get_github_authorization_status(KshiftClientHandle client,
                                                           KshiftSlice connection_id_utf8,
                                                           uint64_t deadline_ms,
                                                           KshiftCancelHandle cancel,
                                                           KshiftBuffer *out_json);
KshiftStatus kshift_client_list_github_repositories(KshiftClientHandle client,
                                                     KshiftSlice input_json,
                                                     uint64_t deadline_ms,
                                                     KshiftCancelHandle cancel,
                                                     KshiftBuffer *out_json);
KshiftStatus kshift_client_list_github_bindings(KshiftClientHandle client,
                                                 KshiftSlice project_id_utf8,
                                                 uint64_t deadline_ms,
                                                 KshiftCancelHandle cancel,
                                                 KshiftBuffer *out_json);
KshiftStatus kshift_client_import_github_repository(KshiftClientHandle client,
                                                     KshiftSlice input_json,
                                                     uint64_t deadline_ms,
                                                     KshiftCancelHandle cancel,
                                                     KshiftBuffer *out_json);
KshiftStatus kshift_client_get_github_sync_status(KshiftClientHandle client,
                                                   KshiftSlice input_json,
                                                   uint64_t deadline_ms,
                                                   KshiftCancelHandle cancel,
                                                   KshiftBuffer *out_json);
KshiftStatus kshift_client_trigger_github_reconcile(KshiftClientHandle client,
                                                     KshiftSlice input_json,
                                                     uint64_t deadline_ms,
                                                     KshiftCancelHandle cancel,
                                                     KshiftBuffer *out_json);
KshiftStatus kshift_client_get_plan_depth_snapshot(KshiftClientHandle client,
                                                     KshiftSlice project_id_utf8,
                                                     uint64_t deadline_ms,
                                                     KshiftCancelHandle cancel,
                                                     KshiftBuffer *out_json);
KshiftStatus kshift_client_get_cached_snapshot(KshiftClientHandle client,
                                                KshiftSlice project_id_utf8,
                                                KshiftBuffer *out_json);
KshiftStatus kshift_client_execute_command(KshiftClientHandle client,
                                            KshiftSlice command_json,
                                            uint64_t deadline_ms,
                                            KshiftCancelHandle cancel,
                                            KshiftBuffer *out_json);
KshiftStatus kshift_client_execute_plan_depth_command(KshiftClientHandle client,
                                                       KshiftSlice command_json,
                                                       uint64_t deadline_ms,
                                                       KshiftCancelHandle cancel,
                                                       KshiftBuffer *out_json);
/* Additive scheduling JSON APIs. Inputs and results use snake_case names.
 * Linked commands require the server-generated preview and a stable command ID. */
KshiftStatus kshift_client_preview_linked_reschedule(KshiftClientHandle client,
    KshiftSlice request_json, uint64_t deadline_ms, KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_execute_linked_reschedule(KshiftClientHandle client,
    KshiftSlice request_json, uint64_t deadline_ms, KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_get_plan_predictions(KshiftClientHandle client,
    KshiftSlice request_json, uint64_t deadline_ms, KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_get_plan_depth_report(KshiftClientHandle client,
                                                  KshiftSlice project_id_utf8,
                                                  KshiftSlice starts_on_utf8,
                                                  KshiftSlice ends_on_utf8,
                                                  KshiftSlice today_utf8,
                                                  uint64_t deadline_ms,
                                                  KshiftCancelHandle cancel,
                                                  KshiftBuffer *out_json);

/* Controlled GitHub writes. Input mutation JSON uses the Kshift GitHub contract. */
KshiftStatus kshift_client_get_github_source_document(KshiftClientHandle client,
                                                       KshiftSlice input_json,
                                                       uint64_t deadline_ms,
                                                       KshiftCancelHandle cancel,
                                                       KshiftBuffer *out_json);
KshiftStatus kshift_client_submit_github_mutation(KshiftClientHandle client,
                                                   KshiftSlice input_json,
                                                   uint64_t deadline_ms,
                                                   KshiftCancelHandle cancel,
                                                   KshiftBuffer *out_json);
KshiftStatus kshift_client_get_github_operation(KshiftClientHandle client,
                                                 KshiftSlice project_id_utf8,
                                                 KshiftSlice operation_id_utf8,
                                                 uint64_t deadline_ms,
                                                 KshiftCancelHandle cancel,
                                                 KshiftBuffer *out_json);
KshiftStatus kshift_client_list_github_operations(KshiftClientHandle client,
                                                   KshiftSlice input_json,
                                                   uint64_t deadline_ms,
                                                   KshiftCancelHandle cancel,
                                                   KshiftBuffer *out_json);
KshiftStatus kshift_client_reconcile_github_operation(KshiftClientHandle client,
                                                       KshiftSlice project_id_utf8,
                                                       KshiftSlice operation_id_utf8,
                                                       uint64_t deadline_ms,
                                                       KshiftCancelHandle cancel,
                                                       KshiftBuffer *out_json);
KshiftStatus kshift_client_retry_github_operation(KshiftClientHandle client,
                                                   KshiftSlice project_id_utf8,
                                                   KshiftSlice operation_id_utf8,
                                                   uint64_t deadline_ms,
                                                   KshiftCancelHandle cancel,
                                                   KshiftBuffer *out_json);
KshiftStatus kshift_client_abandon_github_operation(KshiftClientHandle client,
                                                     KshiftSlice project_id_utf8,
                                                     KshiftSlice operation_id_utf8,
                                                     KshiftSlice reason_utf8,
                                                     uint64_t deadline_ms,
                                                     KshiftCancelHandle cancel,
                                                     KshiftBuffer *out_json);

KshiftStatus kshift_client_watch_project(KshiftClientHandle client,
                                          KshiftSlice project_id_utf8,
                                          uint64_t since_revision,
                                          KshiftCancelHandle cancel,
                                          KshiftSubscriptionHandle *out_subscription);
/* Returns one JSON ClientEvent. timeout_ms=0 polls without waiting. */
KshiftStatus kshift_subscription_next(KshiftSubscriptionHandle subscription,
                                       uint64_t timeout_ms,
                                       KshiftBuffer *out_json);
KshiftStatus kshift_subscription_destroy(KshiftSubscriptionHandle subscription);

KshiftStatus kshift_cancel_token_create(KshiftCancelHandle *out_cancel);
KshiftStatus kshift_cancel_token_cancel(KshiftCancelHandle cancel);
KshiftStatus kshift_cancel_token_destroy(KshiftCancelHandle cancel);

/* The JSON projection of the most recent error on this thread. */
KshiftStatus kshift_last_error_json(KshiftBuffer *out_json);

/* Copy the JSON error projection. The caller must call kshift_buffer_free once. */
KshiftStatus kshift_buffer_free(KshiftBuffer *buffer);

const char *kshift_status_name(KshiftStatus status);

/* Workflow v1 JSON projections: snake_case keys and numeric protobuf enums.
 * Inspect decision.allowed on preview/execute even when the call returns OK.
 * Use {} for the template request. Free output with kshift_buffer_free. */
KshiftStatus kshift_client_get_workflow_template(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_create_workflow(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_get_workflow(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_get_delivery_pipeline(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_record_workflow_evidence(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_explain_workflow_gates(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_preview_workflow_transition(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_preview_s3_workflow_transition(void *client, KshiftSlice request_json,
    uint64_t deadline_ms, void *cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_issue_workflow_transition_challenge(void *client, KshiftSlice request_json,
    uint64_t deadline_ms, void *cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_commit_s3_workflow_transition(void *client, KshiftSlice request_json,
    uint64_t deadline_ms, void *cancel, KshiftBuffer *out_json);
KshiftStatus kshift_client_execute_workflow_transition(
    KshiftClientHandle client, KshiftSlice request_json, uint64_t deadline_ms,
    KshiftCancelHandle cancel, KshiftBuffer *out_json);

KshiftStatus kshift_client_list_workflow_binding_sources(
    KshiftClientHandle client, KshiftSlice request_json, KshiftSlice session,
    uint64_t deadline_ms, KshiftCancelHandle cancel, KshiftBuffer *out_json);

KshiftStatus kshift_client_preview_workflow_binding(
    KshiftClientHandle client, KshiftSlice request_json, KshiftSlice session,
    uint64_t deadline_ms, KshiftCancelHandle cancel, KshiftBuffer *out_json);

KshiftStatus kshift_client_commit_workflow_binding(
    KshiftClientHandle client, KshiftSlice request_json, KshiftSlice session,
    uint64_t deadline_ms, KshiftCancelHandle cancel, KshiftBuffer *out_json);

#ifdef __cplusplus
}
#endif

#endif
