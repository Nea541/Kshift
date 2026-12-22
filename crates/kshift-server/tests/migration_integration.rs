use std::borrow::Cow;

use chrono::TimeZone;

use kshift_server::migration;

mod common;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn migration_digest_mismatch_blocks_startup() {
    let Some(db) = common::TestDatabase::create().await else {
        return;
    };
    let evidence = migration::verify(&db.pool)
        .await
        .expect("fresh migrations should verify");
    assert_eq!(evidence.schema_version, domain::SCHEMA_VERSION);
    assert_eq!(evidence.migration_digest.len(), 64);

    sqlx::query("UPDATE kshift.schema_metadata SET migration_digest = $1 WHERE id = 1")
        .bind("0000000000000000000000000000000000000000000000000000000000000000")
        .execute(&db.pool)
        .await
        .unwrap();
    let error = migration::verify(&db.pool)
        .await
        .expect_err("changed digest must block startup");
    assert!(error.to_string().contains("migration digest mismatch"));

    migration::run(&db.pool)
        .await
        .expect("migration command should repair metadata");
    migration::verify(&db.pool)
        .await
        .expect("repaired metadata should verify");

    sqlx::query("UPDATE _sqlx_migrations SET checksum = decode(repeat('00', 48), 'hex')")
        .execute(&db.pool)
        .await
        .unwrap();
    let error = migration::verify(&db.pool)
        .await
        .expect_err("changed SQL migration must block startup");
    assert!(error.to_string().contains("migration checksum mismatch"));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn audit_performance_indexes_support_exact_lookup_and_ordering() {
    let Some(db) = common::TestDatabase::create().await else {
        return;
    };

    let definitions: Vec<(String, String)> = sqlx::query_as(
        r#"
        SELECT indexname, indexdef
        FROM pg_indexes
        WHERE schemaname = 'kshift'
          AND indexname IN (
              'change_event_project_command_idx',
              'audit_project_time_idx'
          )
        ORDER BY indexname
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("performance indexes should be queryable");

    assert_eq!(definitions.len(), 2);
    let change_event = definitions
        .iter()
        .find(|(name, _)| name == "change_event_project_command_idx")
        .expect("change-event command lookup index should exist");
    assert!(change_event.1.contains("(project_id, command_id)"));
    let audit = definitions
        .iter()
        .find(|(name, _)| name == "audit_project_time_idx")
        .expect("audit ordering index should exist");
    assert!(audit.1.contains("(project_id, occurred_at DESC, id DESC)"));

    let actor = uuid::Uuid::new_v4();
    let project = uuid::Uuid::new_v4();
    let audit_id = uuid::Uuid::new_v4();
    db.seed_user(actor, "audit label", false).await;
    sqlx::query(
        "INSERT INTO kshift.project(id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,$2,'audit label','UTC',1,$3,now(),now())",
    )
    .bind(project)
    .bind(common::test_workspace_id())
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.audit_log(
            id,project_id,actor_id,client_id,command_id,command_name,
            entity_type,entity_id,before_data,after_data,occurred_at
        ) VALUES($1,$2,$3,$4,$5,'update_task','task',$6,$7,$8,now())
        "#,
    )
    .bind(audit_id)
    .bind(project)
    .bind(actor)
    .bind(uuid::Uuid::new_v4())
    .bind(uuid::Uuid::new_v4())
    .bind(uuid::Uuid::new_v4())
    .bind(serde_json::json!({"title": false, "name": [], "display_name": "before"}))
    .bind(serde_json::json!({"title": "after", "name": "ignored"}))
    .execute(&db.pool)
    .await
    .unwrap();
    let label: Option<String> =
        sqlx::query_scalar("SELECT summary_label FROM kshift.audit_log WHERE id = $1")
            .bind(audit_id)
            .fetch_one(&db.pool)
            .await
            .expect("generated audit summary label should be readable");
    assert_eq!(label.as_deref(), Some("after"));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn migration_0019_backfills_retained_audit_revisions() {
    let Some(db) = common::TestDatabase::create_unmigrated(2).await else {
        return;
    };
    sqlx::query("DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='kshift_app') THEN CREATE ROLE kshift_app NOLOGIN; END IF; END $$;")
        .execute(&db.pool)
        .await
        .unwrap();
    let through_0017 = sqlx::migrate::Migrator {
        migrations: Cow::Owned(
            migration::MIGRATOR
                .iter()
                .filter(|migration| migration.version <= 17)
                .cloned()
                .collect(),
        ),
        ..sqlx::migrate::Migrator::DEFAULT
    };
    through_0017
        .run(&db.pool)
        .await
        .expect("migrations through 0017 should apply");

    let actor = uuid::Uuid::new_v4();
    let project = uuid::Uuid::new_v4();
    let client = uuid::Uuid::new_v4();
    let command = uuid::Uuid::new_v4();
    let audit = uuid::Uuid::new_v4();
    sqlx::query(
        "INSERT INTO kshift.app_user(id,display_name,is_admin,is_active) VALUES($1,'migration audit',false,true)",
    )
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,'migration audit','UTC',42,$2,now(),now())",
    )
    .bind(project)
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.change_event(
            project_id,revision,schema_version,command_id,payload,created_at,expires_at
        ) VALUES($1,42,3,$2,$3,now(),now() + interval '1 day')
        "#,
    )
    .bind(project)
    .bind(command)
    .bind(vec![0_u8])
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.audit_log(
            id,project_id,actor_id,client_id,command_id,command_name,
            entity_type,entity_id,before_data,after_data,occurred_at,project_revision
        ) VALUES($1,$2,$3,$4,$5,'update_task','task',$6,NULL,NULL,now(),NULL)
        "#,
    )
    .bind(audit)
    .bind(project)
    .bind(actor)
    .bind(client)
    .bind(command)
    .bind(uuid::Uuid::new_v4())
    .execute(&db.pool)
    .await
    .unwrap();

    migration::run(&db.pool)
        .await
        .expect("migration should backfill retained audit revisions");
    let revision: Option<i64> =
        sqlx::query_scalar("SELECT project_revision FROM kshift.audit_log WHERE id = $1")
            .bind(audit)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(revision, Some(42));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn source_reader_0015_supports_complete_page_response_upsert() {
    let Some(db) = common::TestDatabase::create_unmigrated(4).await else {
        return;
    };
    sqlx::query("DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='kshift_app') THEN CREATE ROLE kshift_app NOLOGIN; END IF; END $$;")
        .execute(&db.pool)
        .await
        .unwrap();
    migration::run(&db.pool)
        .await
        .expect("migrations should run with runtime role present");

    let actor = uuid::Uuid::new_v4();
    let project = uuid::Uuid::new_v4();
    let connection = uuid::Uuid::new_v4();
    let repository = uuid::Uuid::new_v4();
    let binding = uuid::Uuid::new_v4();
    let object = uuid::Uuid::new_v4();
    db.seed_user(actor, "runtime role test", false).await;
    sqlx::query("INSERT INTO kshift.project(id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,$2,'runtime role project','UTC',0,$3,now(),now())")
        .bind(project)
        .bind(common::test_workspace_id())
        .bind(actor)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_connection(
            id,host,web_base,rest_base,graphql_url,provider_version,capability_profile,
            app_id,client_id,installation_id,app_private_key_ref,client_secret_ref,
            webhook_secret_ref,state,created_by,created_at,updated_at
        ) VALUES($1,'github.com','https://github.com','https://api.github.com',
                 'https://api.github.com/graphql','3.18','github.com-v1',1,'runtime-client',2,
                 'file:/tmp/app.pem','file:/tmp/client-secret',NULL,'active',$2,now(),now())
        "#,
    )
    .bind(connection)
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_repository(
            id,connection_id,repository_id,full_name,visibility,default_branch,archived,
            allowlisted,source_url,last_synced_at,created_at,updated_at
        ) VALUES($1,$2,42,'wyz541/runtime-role','private','main',false,true,
                 'https://github.com/wyz541/runtime-role',now(),now(),now())
        "#,
    )
    .bind(repository)
    .bind(connection)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_project_binding(
            id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,
            projection_revision,last_success_at,version,created_by,created_at,updated_at
        ) VALUES($1,$2,$3,$4,'read',true,'enabled','fresh',0,now(),1,$5,now(),now())
        "#,
    )
    .bind(binding)
    .bind(project)
    .bind(connection)
    .bind(repository)
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_external_object(
            id,binding_id,kind,external_object_id,source_version,payload_digest,title,
            workflow_state,author_login,source_url,last_synced_at,freshness,metadata,
            is_truncated,visibility,created_at,updated_at
        ) VALUES($1,$2,'issue','1','v1',decode(repeat('00',32),'hex'),'Issue','open',
                 'octocat','https://github.com/wyz541/runtime-role/issues/1',now(),'fresh',
                 '{"number":1}',false,'visible',now(),now())
        "#,
    )
    .bind(object)
    .bind(binding)
    .execute(&db.pool)
    .await
    .unwrap();

    sqlx::query("GRANT USAGE ON SCHEMA kshift TO kshift_app")
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("GRANT SELECT, INSERT ON kshift.github_source_document, kshift.github_source_comment TO kshift_app")
        .execute(&db.pool)
        .await
        .unwrap();

    let mut tx = db.pool.begin().await.unwrap();
    sqlx::query("SET LOCAL ROLE kshift_app")
        .execute(&mut *tx)
        .await
        .unwrap();
    for body in ["first body", "updated body"] {
        sqlx::query(
            r#"
            INSERT INTO kshift.github_source_document(
                object_id,body_markdown,body_sha256,is_truncated,fetched_at,
                comments_are_truncated,comments_complete,comments_sync_id,
                comments_snapshot_version,comments_next_cursor,comments_last_cursor,
                comments_pages_fetched,comments_page_size,comments_provider_count,
                comments_last_page_ids
            ) VALUES($1,$2,decode(repeat('11',32),'hex'),false,now(),false,true,$3,
                     'v1',NULL,NULL,1,1,2,$4)
            ON CONFLICT(object_id) DO UPDATE SET
                body_markdown=EXCLUDED.body_markdown,
                body_sha256=EXCLUDED.body_sha256,
                is_truncated=EXCLUDED.is_truncated,
                fetched_at=EXCLUDED.fetched_at,
                comments_are_truncated=EXCLUDED.comments_are_truncated,
                comments_complete=EXCLUDED.comments_complete,
                comments_sync_id=EXCLUDED.comments_sync_id,
                comments_snapshot_version=EXCLUDED.comments_snapshot_version,
                comments_next_cursor=EXCLUDED.comments_next_cursor,
                comments_last_cursor=EXCLUDED.comments_last_cursor,
                comments_pages_fetched=EXCLUDED.comments_pages_fetched,
                comments_page_size=EXCLUDED.comments_page_size,
                comments_provider_count=EXCLUDED.comments_provider_count,
                comments_last_page_ids=EXCLUDED.comments_last_page_ids
            "#,
        )
        .bind(object)
        .bind(body)
        .bind(uuid::Uuid::new_v4())
        .bind(vec!["comment-page-response".to_owned()])
        .execute(&mut *tx)
        .await
        .unwrap();
    }
    let comment = uuid::Uuid::new_v4();
    for (body, sync_id) in [
        ("first comment", uuid::Uuid::new_v4()),
        ("updated comment", uuid::Uuid::new_v4()),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.github_source_comment(
                id,binding_id,object_id,external_comment_id,parent_external_comment_id,
                author_login,body_markdown,body_sha256,is_truncated,source_created_at,
                source_updated_at,provider_position,source_url,fetched_at,deleted_at,
                comments_sync_id
            ) VALUES($1,$2,$3,'comment-1',NULL,'octocat',$4,
                     decode(repeat('22',32),'hex'),false,now(),now(),0,
                     'https://github.com/wyz541/runtime-role/issues/1#issuecomment-1',now(),NULL,$5)
            ON CONFLICT(binding_id,object_id,external_comment_id) DO UPDATE SET
                parent_external_comment_id=EXCLUDED.parent_external_comment_id,
                author_login=EXCLUDED.author_login,
                body_markdown=EXCLUDED.body_markdown,
                body_sha256=EXCLUDED.body_sha256,
                is_truncated=EXCLUDED.is_truncated,
                source_created_at=EXCLUDED.source_created_at,
                source_updated_at=EXCLUDED.source_updated_at,
                provider_position=EXCLUDED.provider_position,
                source_url=EXCLUDED.source_url,
                fetched_at=EXCLUDED.fetched_at,
                deleted_at=NULL,
                comments_sync_id=EXCLUDED.comments_sync_id
            "#,
        )
        .bind(comment)
        .bind(binding)
        .bind(object)
        .bind(body)
        .bind(sync_id)
        .execute(&mut *tx)
        .await
        .unwrap();
    }
    tx.commit().await.unwrap();
    let stored: (String, Option<String>, uuid::Uuid) = sqlx::query_as(
        "SELECT body_markdown,source_url,comments_sync_id FROM kshift.github_source_comment WHERE id=$1",
    )
    .bind(comment)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(stored.0, "updated comment");
    assert!(stored.1.is_some());
    assert!(stored.2 != uuid::Uuid::nil());

    db.cleanup().await;
}

fn migrator_through(version: i64) -> sqlx::migrate::Migrator {
    sqlx::migrate::Migrator {
        migrations: Cow::Owned(
            migration::MIGRATOR
                .iter()
                .filter(|migration| migration.version <= version)
                .cloned()
                .collect(),
        ),
        ..sqlx::migrate::Migrator::DEFAULT
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn workspace_0020_backfills_populated_database_without_losing_rows() {
    let Some(db) = common::TestDatabase::create_unmigrated(4).await else {
        return;
    };
    migrator_through(19)
        .run(&db.pool)
        .await
        .expect("migrations through 0019 should apply");

    let base = chrono::Utc
        .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
        .single()
        .unwrap();
    let admin = uuid::Uuid::new_v4();
    let editor = uuid::Uuid::new_v4();
    let viewer = uuid::Uuid::new_v4();
    let unassigned = uuid::Uuid::new_v4();
    let inactive_member = uuid::Uuid::new_v4();
    let project_a = uuid::Uuid::new_v4();
    let project_b = uuid::Uuid::new_v4();
    let task_a = uuid::Uuid::new_v4();
    let task_b = uuid::Uuid::new_v4();
    let audit_a = uuid::Uuid::new_v4();
    let audit_b = uuid::Uuid::new_v4();
    let connection = uuid::Uuid::new_v4();
    let repository = uuid::Uuid::new_v4();
    let binding = uuid::Uuid::new_v4();
    let workflow = uuid::Uuid::new_v4();

    for (user, name, is_admin, active, created_at) in [
        (admin, "Migration Admin", true, true, base),
        (
            editor,
            "Migration Editor",
            false,
            true,
            base + chrono::Duration::seconds(1),
        ),
        (
            viewer,
            "Migration Viewer",
            false,
            true,
            base + chrono::Duration::seconds(2),
        ),
        (
            unassigned,
            "Migration Unassigned",
            false,
            true,
            base + chrono::Duration::seconds(3),
        ),
        (
            inactive_member,
            "Migration Inactive",
            false,
            false,
            base + chrono::Duration::seconds(4),
        ),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.app_user(
                id, display_name, is_admin, is_active, created_at
            ) VALUES ($1, $2, $3, $4, $5)
            "#,
        )
        .bind(user)
        .bind(name)
        .bind(is_admin)
        .bind(active)
        .bind(created_at)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    for (project, name, revision) in [
        (project_a, "Migration A", 4_i64),
        (project_b, "Migration B", 7_i64),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.project(
                id, name, time_zone, current_revision, created_by, created_at, updated_at
            ) VALUES ($1, $2, 'UTC', $3, $4, $5, $5)
            "#,
        )
        .bind(project)
        .bind(name)
        .bind(revision)
        .bind(admin)
        .bind(base)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    for (project, user, role) in [
        (project_a, admin, "admin"),
        (project_a, editor, "editor"),
        (project_a, viewer, "viewer"),
        (project_a, inactive_member, "editor"),
        (project_b, editor, "admin"),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.project_member(
                project_id, user_id, role, created_at, updated_at
            ) VALUES ($1, $2, $3, $4, $4)
            "#,
        )
        .bind(project)
        .bind(user)
        .bind(role)
        .bind(base)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    for (task, project, title) in [
        (task_a, project_a, "Migration Task A"),
        (task_b, project_b, "Migration Task B"),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.task(
                id, project_id, title, description_markdown, status, priority,
                planned_on, version, created_by, updated_by, created_at, updated_at
            ) VALUES ($1, $2, $3, '', 'todo', 3, DATE '2026-12-01', 1, $4, $4, $5, $5)
            "#,
        )
        .bind(task)
        .bind(project)
        .bind(title)
        .bind(admin)
        .bind(base)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    for (audit, project, command_id, summary) in [
        (
            audit_a,
            project_a,
            uuid::Uuid::new_v4(),
            "Migration audit A",
        ),
        (
            audit_b,
            project_b,
            uuid::Uuid::new_v4(),
            "Migration audit B",
        ),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.audit_log(
                id, project_id, actor_id, client_id, command_id, command_name,
                entity_type, entity_id, before_data, after_data, occurred_at
            ) VALUES ($1, $2, $3, $4, $5, 'create_task', 'task', $6, NULL, $7, $8)
            "#,
        )
        .bind(audit)
        .bind(project)
        .bind(admin)
        .bind(uuid::Uuid::new_v4())
        .bind(command_id)
        .bind(task_a)
        .bind(serde_json::json!({"title": summary}))
        .bind(base)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    let sha256 = "a".repeat(64);
    sqlx::query(
        r#"
        INSERT INTO kshift.plan_attachment(
            project_id, sha256, media_type, byte_size, filename, content, created_at
        ) VALUES ($1, $2, 'text/plain', 3, 'a.txt', $3, $4)
        "#,
    )
    .bind(project_a)
    .bind(&sha256)
    .bind(b"abc".as_slice())
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();

    sqlx::query(
        r#"
        INSERT INTO kshift.github_connection(
            id, host, web_base, rest_base, graphql_url, provider_version,
            capability_profile, app_id, client_id, installation_id,
            app_private_key_ref, client_secret_ref, state, created_by,
            created_at, updated_at
        ) VALUES (
            $1, 'github.com', 'https://github.com', 'https://api.github.com',
            'https://api.github.com/graphql', 'v1', 'test', 1, 'migration-client',
            9001, 'file:/tmp/app.pem', 'file:/tmp/client-secret', 'active', $2, $3, $3
        )
        "#,
    )
    .bind(connection)
    .bind(admin)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_repository(
            id, connection_id, repository_id, full_name, visibility, default_branch,
            archived, allowlisted, source_url, created_at, updated_at
        ) VALUES (
            $1, $2, 42, 'wyz541/migration', 'private', 'main', false, true,
            'https://github.com/wyz541/migration', $3, $3
        )
        "#,
    )
    .bind(repository)
    .bind(connection)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_project_binding(
            id, project_id, connection_id, repository_uuid, role, is_primary,
            state, freshness, projection_revision, version, created_by,
            created_at, updated_at
        ) VALUES (
            $1, $2, $3, $4, 'read', true, 'enabled', 'fresh', 2, 1, $5, $6, $6
        )
        "#,
    )
    .bind(binding)
    .bind(project_a)
    .bind(connection)
    .bind(repository)
    .bind(admin)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.workflow_instance(
            id, project_id, binding_id, discussion_external_id, revision, snapshot
        ) VALUES ($1, $2, $3, 'D_migration', 1, $4)
        "#,
    )
    .bind(workflow)
    .bind(project_a)
    .bind(binding)
    .bind(vec![1_u8, 2, 3])
    .execute(&db.pool)
    .await
    .unwrap();

    let before_counts: (i64, i64, i64, i64, i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT COUNT(*) FROM kshift.project),
            (SELECT COUNT(*) FROM kshift.task),
            (SELECT COUNT(*) FROM kshift.audit_log),
            (SELECT COUNT(*) FROM kshift.plan_attachment),
            (SELECT COUNT(*) FROM kshift.github_project_binding),
            (SELECT COUNT(*) FROM kshift.workflow_instance),
            (SELECT COUNT(*) FROM kshift.project_member)
        "#,
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let before_projects: Vec<(uuid::Uuid, i64)> =
        sqlx::query_as("SELECT id, current_revision FROM kshift.project ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap();
    let before_tasks: Vec<uuid::Uuid> =
        sqlx::query_scalar("SELECT id FROM kshift.task ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap();
    let before_audits: Vec<uuid::Uuid> =
        sqlx::query_scalar("SELECT id FROM kshift.audit_log ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap();
    let before_bindings: Vec<uuid::Uuid> =
        sqlx::query_scalar("SELECT id FROM kshift.github_project_binding ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap();
    let before_workflows: Vec<uuid::Uuid> =
        sqlx::query_scalar("SELECT id FROM kshift.workflow_instance ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap();

    migration::run(&db.pool)
        .await
        .expect("0020 should apply to populated database");

    let after_counts: (i64, i64, i64, i64, i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT COUNT(*) FROM kshift.project),
            (SELECT COUNT(*) FROM kshift.task),
            (SELECT COUNT(*) FROM kshift.audit_log),
            (SELECT COUNT(*) FROM kshift.plan_attachment),
            (SELECT COUNT(*) FROM kshift.github_project_binding),
            (SELECT COUNT(*) FROM kshift.workflow_instance),
            (SELECT COUNT(*) FROM kshift.project_member)
        "#,
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(after_counts, before_counts);
    assert_eq!(
        sqlx::query_as::<_, (uuid::Uuid, i64)>(
            "SELECT id, current_revision FROM kshift.project ORDER BY id"
        )
        .fetch_all(&db.pool)
        .await
        .unwrap(),
        before_projects
    );
    assert_eq!(
        sqlx::query_scalar::<_, uuid::Uuid>("SELECT id FROM kshift.task ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap(),
        before_tasks
    );
    assert_eq!(
        sqlx::query_scalar::<_, uuid::Uuid>("SELECT id FROM kshift.audit_log ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap(),
        before_audits
    );
    assert_eq!(
        sqlx::query_scalar::<_, uuid::Uuid>(
            "SELECT id FROM kshift.github_project_binding ORDER BY id"
        )
        .fetch_all(&db.pool)
        .await
        .unwrap(),
        before_bindings
    );
    assert_eq!(
        sqlx::query_scalar::<_, uuid::Uuid>("SELECT id FROM kshift.workflow_instance ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap(),
        before_workflows
    );

    let team: (uuid::Uuid, String, String, i64) = sqlx::query_as(
        r#"
        SELECT id, name, color_hex, version
        FROM kshift.workspace
        WHERE kind = 'team'
        "#,
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(team.1, "默认工作区");
    assert_eq!(team.2, "#5E5CE6");
    assert_eq!(team.3, 1);

    let project_workspaces: Vec<(uuid::Uuid, uuid::Uuid)> =
        sqlx::query_as("SELECT id, workspace_id FROM kshift.project ORDER BY id")
            .fetch_all(&db.pool)
            .await
            .unwrap();
    assert_eq!(project_workspaces.len(), 2);
    assert!(project_workspaces
        .iter()
        .all(|(_, workspace_id)| *workspace_id == team.0));

    let personal_count: i64 = sqlx::query_scalar(
        r#"
        SELECT COUNT(*)
        FROM kshift.workspace w
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = w.id
         AND wm.role = 'owner'
        WHERE w.kind = 'personal'
          AND w.name = '个人空间'
          AND w.color_hex = '#0A84FF'
        "#,
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(personal_count, 4);

    for (user, expected_role) in [
        (admin, Some("owner")),
        (editor, Some("member")),
        (viewer, Some("guest")),
        (inactive_member, Some("member")),
        (unassigned, None),
    ] {
        let actual: Option<String> = sqlx::query_scalar(
            "SELECT role FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2",
        )
        .bind(team.0)
        .bind(user)
        .fetch_optional(&db.pool)
        .await
        .unwrap();
        assert_eq!(actual.as_deref(), expected_role);
    }

    let orphan_project_members: i64 = sqlx::query_scalar(
        r#"
        SELECT COUNT(*)
        FROM kshift.project_member pm
        JOIN kshift.project p ON p.id = pm.project_id
        LEFT JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = pm.user_id
        WHERE wm.workspace_id IS NULL
        "#,
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(orphan_project_members, 0);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn workspace_0020_promotes_earliest_active_user_when_no_owner_exists() {
    let Some(db) = common::TestDatabase::create_unmigrated(2).await else {
        return;
    };
    migrator_through(19)
        .run(&db.pool)
        .await
        .expect("migrations through 0019 should apply");

    let earliest = uuid::Uuid::new_v4();
    let later = uuid::Uuid::new_v4();
    let project = uuid::Uuid::new_v4();
    let base = chrono::Utc
        .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
        .single()
        .unwrap();
    for (user, name, created_at) in [
        (later, "Later User", base + chrono::Duration::seconds(10)),
        (earliest, "Earliest User", base),
    ] {
        sqlx::query(
            "INSERT INTO kshift.app_user(id, display_name, is_admin, is_active, created_at) VALUES ($1, $2, false, true, $3)",
        )
        .bind(user)
        .bind(name)
        .bind(created_at)
        .execute(&db.pool)
        .await
        .unwrap();
    }
    sqlx::query(
        "INSERT INTO kshift.project(id, name, time_zone, current_revision, created_by, created_at, updated_at) VALUES ($1, 'No Admin', 'UTC', 1, $2, $3, $3)",
    )
    .bind(project)
    .bind(later)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project_member(project_id, user_id, role, created_at, updated_at) VALUES ($1, $2, 'editor', $3, $3)",
    )
    .bind(project)
    .bind(earliest)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();

    migration::run(&db.pool)
        .await
        .expect("0020 should promote an active fallback owner");

    let team: uuid::Uuid =
        sqlx::query_scalar("SELECT id FROM kshift.workspace WHERE kind = 'team'")
            .fetch_one(&db.pool)
            .await
            .unwrap();
    let owners: Vec<uuid::Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM kshift.workspace_member WHERE workspace_id = $1 AND role = 'owner'",
    )
    .bind(team)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(owners, vec![earliest]);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn workspace_0020_fails_closed_when_projects_have_no_active_user() {
    let Some(db) = common::TestDatabase::create_unmigrated(2).await else {
        return;
    };
    migrator_through(19)
        .run(&db.pool)
        .await
        .expect("migrations through 0019 should apply");

    let inactive = uuid::Uuid::new_v4();
    let project = uuid::Uuid::new_v4();
    sqlx::query(
        "INSERT INTO kshift.app_user(id, display_name, is_admin, is_active) VALUES ($1, 'Inactive', false, false)",
    )
    .bind(inactive)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project(id, name, time_zone, current_revision, created_by, created_at, updated_at) VALUES ($1, 'Orphan', 'UTC', 1, $2, now(), now())",
    )
    .bind(project)
    .bind(inactive)
    .execute(&db.pool)
    .await
    .unwrap();

    let error = migration::run(&db.pool)
        .await
        .expect_err("0020 must fail closed without an active owner");
    assert!(
        error.to_string().contains("migration") || error.to_string().contains("workspace"),
        "{error}"
    );
    let workspace_table: Option<String> =
        sqlx::query_scalar("SELECT to_regclass('kshift.workspace')::text")
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(workspace_table, None);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn task_time_block_migration_adds_nullable_columns_and_constraints() {
    let Some(db) = common::TestDatabase::create().await else {
        return;
    };
    let columns: Vec<(String, String)> = sqlx::query_as(
        r#"
        SELECT column_name, is_nullable
        FROM information_schema.columns
        WHERE table_schema = 'kshift'
          AND table_name = 'task'
          AND column_name IN ('time_block_start_minute', 'time_block_duration_minutes')
        ORDER BY column_name
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("time-block columns should be queryable");
    assert_eq!(
        columns,
        vec![
            ("time_block_duration_minutes".to_owned(), "YES".to_owned()),
            ("time_block_start_minute".to_owned(), "YES".to_owned()),
        ]
    );

    let constraints: Vec<String> = sqlx::query_scalar(
        r#"
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'kshift.task'::regclass
          AND conname IN ('task_time_block_pair_check', 'task_time_block_range_check')
        ORDER BY conname
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("time-block constraints should be queryable");
    assert_eq!(
        constraints,
        vec![
            "task_time_block_pair_check".to_owned(),
            "task_time_block_range_check".to_owned(),
        ]
    );
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn task_reminder_migration_adds_nullable_column_and_constraint() {
    let Some(db) = common::TestDatabase::create().await else {
        return;
    };
    let columns: Vec<(String, String)> = sqlx::query_as(
        r#"
        SELECT column_name, is_nullable
        FROM information_schema.columns
        WHERE table_schema = 'kshift'
          AND table_name = 'task'
          AND column_name = 'reminder_minutes_before'
        ORDER BY column_name
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("reminder column should be queryable");
    assert_eq!(
        columns,
        vec![("reminder_minutes_before".to_owned(), "YES".to_owned())]
    );

    let constraints: Vec<String> = sqlx::query_scalar(
        r#"
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'kshift.task'::regclass
          AND conname = 'task_reminder_range_check'
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("reminder constraint should be queryable");
    assert_eq!(constraints, vec!["task_reminder_range_check".to_owned()]);
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn task_repeat_travel_migration_adds_nullable_columns_and_constraints() {
    let Some(db) = common::TestDatabase::create().await else {
        return;
    };
    let columns: Vec<(String, String)> = sqlx::query_as(
        r#"
        SELECT column_name, is_nullable
        FROM information_schema.columns
        WHERE table_schema = 'kshift'
          AND table_name = 'task'
          AND column_name IN ('repeat_rule', 'travel_minutes_before')
        ORDER BY column_name
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("repeat/travel columns should be queryable");
    assert_eq!(
        columns,
        vec![
            ("repeat_rule".to_owned(), "YES".to_owned()),
            ("travel_minutes_before".to_owned(), "YES".to_owned()),
        ]
    );

    let constraints: Vec<String> = sqlx::query_scalar(
        r#"
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'kshift.task'::regclass
          AND conname IN ('task_repeat_rule_check', 'task_travel_minutes_range_check')
        ORDER BY conname
        "#,
    )
    .fetch_all(&db.pool)
    .await
    .expect("repeat/travel constraints should be queryable");
    assert_eq!(
        constraints,
        vec![
            "task_repeat_rule_check".to_owned(),
            "task_travel_minutes_range_check".to_owned(),
        ]
    );
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn task_repeat_rule_custom_migration_accepts_canonical_custom_values() {
    let Some(db) = common::TestDatabase::create().await else {
        return;
    };
    let definition: String = sqlx::query_scalar(
        r#"
        SELECT pg_get_constraintdef(oid)
        FROM pg_constraint
        WHERE conrelid = 'kshift.task'::regclass
          AND conname = 'task_repeat_rule_check'
        "#,
    )
    .fetch_one(&db.pool)
    .await
    .expect("repeat-rule constraint should be queryable");
    assert!(definition.contains("every:"));
    assert!(definition.contains("day|week|month|year"));
    let canonical_valid: bool = sqlx::query_scalar(
        r#"SELECT 'every:2:week' ~ '^every:([2-9]|[1-9][0-9]):(day|week|month|year)$'"#,
    )
    .fetch_one(&db.pool)
    .await
    .expect("custom repeat regex should be queryable");
    let canonical_invalid: bool = sqlx::query_scalar(
        r#"SELECT 'every:1:week' ~ '^every:([2-9]|[1-9][0-9]):(day|week|month|year)$'"#,
    )
    .fetch_one(&db.pool)
    .await
    .expect("custom repeat regex should be queryable");
    assert!(canonical_valid);
    assert!(!canonical_invalid);
    db.cleanup().await;
}
