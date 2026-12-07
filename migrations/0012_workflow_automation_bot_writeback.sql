-- Dedicated bot-attributed GitHub operation dispatch.
-- This migration does not enable any worker or project policy.
ALTER TABLE kshift.workflow_writeback
    ADD COLUMN lease_owner uuid,
    ADD COLUMN lease_expires_at timestamptz;
ALTER TABLE kshift.workflow_automation_audit
    ADD COLUMN operation_id uuid;

ALTER TABLE kshift.github_outbound_operation
    ADD COLUMN requester_kind text NOT NULL DEFAULT 'human'
        CHECK (requester_kind IN ('human', 'automation_principal')),
    ADD COLUMN automation_principal_id uuid REFERENCES kshift.workflow_automation_principal(id),
    ADD COLUMN automation_policy_id uuid REFERENCES kshift.workflow_automation_policy(id),
    ADD COLUMN automation_policy_epoch bigint,
    ADD COLUMN github_bot_identity_id uuid REFERENCES kshift.workflow_automation_github_identity(id),
    ADD COLUMN outbox_event_id uuid REFERENCES kshift.workflow_writeback(event_id),
    ADD CONSTRAINT github_outbound_operation_requester_check CHECK (
        (requester_kind = 'human'
            AND automation_principal_id IS NULL
            AND automation_policy_id IS NULL
            AND automation_policy_epoch IS NULL
            AND github_bot_identity_id IS NULL
            AND outbox_event_id IS NULL)
        OR
        (requester_kind = 'automation_principal'
            AND automation_principal_id IS NOT NULL
            AND automation_policy_id IS NOT NULL
            AND automation_policy_epoch > 0
            AND github_bot_identity_id IS NOT NULL
            AND outbox_event_id IS NOT NULL)
    );

CREATE INDEX github_outbound_operation_requester_due_idx
    ON kshift.github_outbound_operation(requester_kind, state, next_attempt_at, created_at)
    WHERE state = 'pending' OR reconcile_requested = true;

CREATE INDEX workflow_writeback_bot_due_idx
    ON kshift.workflow_writeback(next_attempt_at, event_id)
    WHERE operation_id IS NULL AND github_bot_identity_id IS NOT NULL;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        GRANT UPDATE(lease_owner,lease_expires_at) ON kshift.workflow_writeback TO kshift_app;
        GRANT INSERT(requester_kind,automation_principal_id,automation_policy_id,
            automation_policy_epoch,github_bot_identity_id,outbox_event_id)
            ON kshift.github_outbound_operation TO kshift_app;
    END IF;
END $$;
