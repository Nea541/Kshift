use std::borrow::Cow;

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
    sqlx::query(
        "INSERT INTO kshift.app_user(id,display_name,is_admin,is_active) VALUES($1,'audit label',false,true)",
    )
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,'audit label','UTC',1,$2,now(),now())",
    )
    .bind(project)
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
    sqlx::query("INSERT INTO kshift.app_user(id,display_name,is_admin,is_active) VALUES($1,'runtime role test',false,true)")
        .bind(actor)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,'runtime role project','UTC',0,$2,now(),now())")
        .bind(project)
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
