-- Workspace becomes the first-class tenant boundary above Project.
-- SQLx applies this migration in one transaction, so any failed invariant
-- rolls back the schema, backfill, memberships and triggers together.

CREATE TABLE kshift.workspace (
    id uuid PRIMARY KEY,
    name text NOT NULL CHECK (
        name = btrim(name) AND char_length(name) BETWEEN 1 AND 120
    ),
    kind text NOT NULL CHECK (kind IN ('personal', 'team')),
    color_hex text NOT NULL CHECK (color_hex ~ '^#[0-9A-F]{6}$'),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    personal_owner_id uuid UNIQUE REFERENCES kshift.app_user(id),
    created_by uuid NOT NULL REFERENCES kshift.app_user(id),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    CHECK (
        (kind = 'personal' AND personal_owner_id IS NOT NULL)
        OR (kind = 'team' AND personal_owner_id IS NULL)
    )
);

CREATE INDEX workspace_kind_name_idx
    ON kshift.workspace (kind, name, id);

CREATE TABLE kshift.workspace_member (
    workspace_id uuid NOT NULL REFERENCES kshift.workspace(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES kshift.app_user(id),
    role text NOT NULL CHECK (role IN ('owner', 'admin', 'member', 'guest')),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    PRIMARY KEY (workspace_id, user_id)
);

CREATE INDEX workspace_member_workspace_idx
    ON kshift.workspace_member (workspace_id, user_id);

CREATE INDEX workspace_member_user_idx
    ON kshift.workspace_member (user_id, workspace_id);

CREATE TABLE kshift.workspace_audit_log (
    id uuid PRIMARY KEY,
    workspace_id uuid NOT NULL REFERENCES kshift.workspace(id) ON DELETE CASCADE,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_name text NOT NULL,
    target_user_id uuid REFERENCES kshift.app_user(id),
    target_role text CHECK (target_role IN ('owner', 'admin', 'member', 'guest')),
    before_data jsonb,
    after_data jsonb,
    occurred_at timestamptz NOT NULL
);

CREATE INDEX workspace_audit_workspace_time_idx
    ON kshift.workspace_audit_log (workspace_id, occurred_at DESC, id DESC);

CREATE INDEX workspace_audit_command_idx
    ON kshift.workspace_audit_log (client_id, command_id);

CREATE TABLE kshift.workspace_command_result (
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    workspace_id uuid NOT NULL REFERENCES kshift.workspace(id) ON DELETE CASCADE,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    request_digest bytea NOT NULL CHECK (octet_length(request_digest) = 32),
    response_payload bytea NOT NULL,
    created_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    PRIMARY KEY (client_id, command_id)
);

CREATE INDEX workspace_command_result_expiry_idx
    ON kshift.workspace_command_result (expires_at);

CREATE INDEX workspace_command_result_workspace_idx
    ON kshift.workspace_command_result (workspace_id, created_at DESC);

ALTER TABLE kshift.project
    ADD COLUMN workspace_id uuid;

-- Every active user gets exactly one personal workspace and an owner row.
INSERT INTO kshift.workspace (
    id, name, kind, color_hex, version, personal_owner_id, created_by,
    created_at, updated_at
)
SELECT
    gen_random_uuid(), '个人空间', 'personal', '#0A84FF', 1, u.id, u.id,
    now(), now()
FROM kshift.app_user u
WHERE u.is_active = true
ON CONFLICT (personal_owner_id) DO NOTHING;

INSERT INTO kshift.workspace_member (
    workspace_id, user_id, role, created_at, updated_at
)
SELECT w.id, w.personal_owner_id, 'owner', now(), now()
FROM kshift.workspace w
JOIN kshift.app_user u ON u.id = w.personal_owner_id
WHERE w.kind = 'personal'
  AND u.is_active = true
ON CONFLICT (workspace_id, user_id) DO NOTHING;

-- Existing projects belong to one migration team workspace. The migration is
-- fail-closed when projects exist without any active user to own that team.
DO $migration$
DECLARE
    migration_team_id uuid;
    fallback_owner_id uuid;
BEGIN
    IF EXISTS (SELECT 1 FROM kshift.project) THEN
        IF NOT EXISTS (SELECT 1 FROM kshift.app_user WHERE is_active = true) THEN
            RAISE EXCEPTION 'workspace migration cannot create an owner for existing projects'
                USING ERRCODE = '23514';
        END IF;

        SELECT u.id
        INTO fallback_owner_id
        FROM kshift.app_user u
        WHERE u.is_active = true
        ORDER BY u.created_at ASC, u.id ASC
        LIMIT 1;

        INSERT INTO kshift.workspace (
            id, name, kind, color_hex, version, personal_owner_id, created_by,
            created_at, updated_at
        )
        VALUES (
            gen_random_uuid(), '默认工作区', 'team', '#5E5CE6', 1, NULL,
            fallback_owner_id, now(), now()
        )
        RETURNING id INTO migration_team_id;

        UPDATE kshift.project
        SET workspace_id = migration_team_id
        WHERE workspace_id IS NULL;

        -- Active administrators become owners; other active project members
        -- become members or guests based on their strongest project role.
        INSERT INTO kshift.workspace_member (
            workspace_id, user_id, role, created_at, updated_at
        )
        SELECT
            migration_team_id,
            u.id,
            CASE
                WHEN u.is_admin THEN 'owner'
                WHEN EXISTS (
                    SELECT 1
                    FROM kshift.project_member pm
                    WHERE pm.user_id = u.id
                      AND pm.role IN ('admin', 'editor')
                ) THEN 'member'
                ELSE 'guest'
            END,
            now(),
            now()
        FROM kshift.app_user u
        WHERE u.is_active = true
          AND (
              u.is_admin
              OR EXISTS (
                  SELECT 1
                  FROM kshift.project_member pm
                  WHERE pm.user_id = u.id
              )
          )
        ON CONFLICT (workspace_id, user_id) DO NOTHING;

        -- Every existing ProjectMember, including inactive accounts, must have
        -- a WorkspaceMember row. Preserve the stronger role on conflict.
        WITH mapped AS (
            SELECT
                p.workspace_id,
                pm.user_id,
                CASE
                    WHEN bool_or(u.is_admin) THEN 'owner'
                    WHEN bool_or(pm.role IN ('admin', 'editor')) THEN 'member'
                    ELSE 'guest'
                END AS role
            FROM kshift.project_member pm
            JOIN kshift.project p ON p.id = pm.project_id
            JOIN kshift.app_user u ON u.id = pm.user_id
            GROUP BY p.workspace_id, pm.user_id
        )
        INSERT INTO kshift.workspace_member (
            workspace_id, user_id, role, created_at, updated_at
        )
        SELECT workspace_id, user_id, role, now(), now()
        FROM mapped
        ON CONFLICT (workspace_id, user_id) DO UPDATE
        SET
            role = CASE
                WHEN workspace_member.role = 'owner' OR EXCLUDED.role = 'owner' THEN 'owner'
                WHEN workspace_member.role = 'admin' OR EXCLUDED.role = 'admin' THEN 'admin'
                WHEN workspace_member.role = 'member' OR EXCLUDED.role = 'member' THEN 'member'
                ELSE 'guest'
            END,
            updated_at = CASE
                WHEN workspace_member.role = EXCLUDED.role THEN workspace_member.updated_at
                ELSE EXCLUDED.updated_at
            END;

        IF NOT EXISTS (
            SELECT 1
            FROM kshift.workspace_member wm
            WHERE wm.workspace_id = migration_team_id
              AND wm.role = 'owner'
        ) THEN
            INSERT INTO kshift.workspace_member (
                workspace_id, user_id, role, created_at, updated_at
            )
            VALUES (
                migration_team_id, fallback_owner_id, 'owner', now(), now()
            )
            ON CONFLICT (workspace_id, user_id) DO UPDATE
            SET role = 'owner', updated_at = EXCLUDED.updated_at;
        END IF;
    END IF;
END
$migration$;

ALTER TABLE kshift.project
    ALTER COLUMN workspace_id SET NOT NULL;

ALTER TABLE kshift.project
    ADD CONSTRAINT project_workspace_id_fkey
    FOREIGN KEY (workspace_id) REFERENCES kshift.workspace(id) ON DELETE RESTRICT;

CREATE INDEX project_workspace_name_idx
    ON kshift.project (workspace_id, name, id);

-- Database-level invariants protect against direct SQL and future adapters.
CREATE FUNCTION kshift.enforce_workspace_member_role()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
DECLARE
    workspace_kind text;
    personal_owner uuid;
BEGIN
    SELECT w.kind, w.personal_owner_id
    INTO workspace_kind, personal_owner
    FROM kshift.workspace w
    WHERE w.id = NEW.workspace_id;

    IF workspace_kind = 'personal'
       AND (NEW.user_id <> personal_owner OR NEW.role <> 'owner') THEN
        RAISE EXCEPTION 'personal workspace only permits its owner'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.role = 'guest' AND EXISTS (
        SELECT 1
        FROM kshift.project_member pm
        JOIN kshift.project p ON p.id = pm.project_id
        WHERE p.workspace_id = NEW.workspace_id
          AND pm.user_id = NEW.user_id
          AND pm.role = 'admin'
    ) THEN
        RAISE EXCEPTION 'guest cannot retain project admin'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END
$function$;

CREATE TRIGGER workspace_member_enforce_role
BEFORE INSERT OR UPDATE ON kshift.workspace_member
FOR EACH ROW EXECUTE FUNCTION kshift.enforce_workspace_member_role();

CREATE FUNCTION kshift.protect_last_workspace_owner()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
BEGIN
    IF OLD.role = 'owner'
       AND (TG_OP = 'DELETE' OR NEW.role <> 'owner')
       AND NOT EXISTS (
           SELECT 1
           FROM kshift.workspace_member other
           WHERE other.workspace_id = OLD.workspace_id
             AND other.user_id <> OLD.user_id
             AND other.role = 'owner'
       ) THEN
        RAISE EXCEPTION 'workspace must retain at least one owner'
            USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END
$function$;

CREATE TRIGGER workspace_member_protect_last_owner
BEFORE UPDATE OR DELETE ON kshift.workspace_member
FOR EACH ROW EXECUTE FUNCTION kshift.protect_last_workspace_owner();

CREATE FUNCTION kshift.enforce_project_member_workspace()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM kshift.project p
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = NEW.user_id
        WHERE p.id = NEW.project_id
    ) THEN
        RAISE EXCEPTION 'project member must belong to the project workspace'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END
$function$;

CREATE TRIGGER project_member_enforce_workspace
BEFORE INSERT OR UPDATE OF project_id, user_id ON kshift.project_member
FOR EACH ROW EXECUTE FUNCTION kshift.enforce_project_member_workspace();

CREATE FUNCTION kshift.prevent_workspace_member_orphan_projects()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM kshift.project_member pm
        JOIN kshift.project p ON p.id = pm.project_id
        WHERE p.workspace_id = OLD.workspace_id
          AND pm.user_id = OLD.user_id
    ) THEN
        RAISE EXCEPTION 'remove project memberships before removing workspace membership'
            USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
END
$function$;

CREATE TRIGGER workspace_member_prevent_orphan_projects
BEFORE DELETE ON kshift.workspace_member
FOR EACH ROW EXECUTE FUNCTION kshift.prevent_workspace_member_orphan_projects();

-- Fail closed if any legacy row escaped the backfill.
DO $verify$
BEGIN
    IF EXISTS (SELECT 1 FROM kshift.project WHERE workspace_id IS NULL) THEN
        RAISE EXCEPTION 'workspace migration left a project without a workspace'
            USING ERRCODE = '23514';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM kshift.project_member pm
        JOIN kshift.project p ON p.id = pm.project_id
        LEFT JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = pm.user_id
        WHERE wm.workspace_id IS NULL
    ) THEN
        RAISE EXCEPTION 'workspace migration left an orphan project member'
            USING ERRCODE = '23514';
    END IF;
END
$verify$;
