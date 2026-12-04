fn main() -> Result<(), Box<dyn std::error::Error>> {
    let protoc = protoc_bin_vendored::protoc_bin_path()?;
    std::env::set_var("PROTOC", protoc);

    let mut builder = tonic_build::configure()
        .build_client(true)
        .build_server(true)
        .type_attribute(
            ".kshift.v1.PreviewLinkedRescheduleRequest",
            "#[derive(serde::Serialize, serde::Deserialize)] #[serde(deny_unknown_fields)]",
        )
        .type_attribute(
            ".kshift.v1.LinkedDateChange",
            "#[derive(serde::Serialize, serde::Deserialize)] #[serde(deny_unknown_fields)]",
        )
        .type_attribute(
            ".kshift.v1.LinkedReschedulePreview",
            "#[derive(serde::Serialize, serde::Deserialize)] #[serde(deny_unknown_fields)]",
        )
        .type_attribute(
            ".kshift.v1.ExecuteLinkedRescheduleRequest",
            "#[derive(serde::Serialize, serde::Deserialize)] #[serde(deny_unknown_fields)]",
        )
        .type_attribute(
            ".kshift.v1.ExecuteLinkedRescheduleResponse",
            "#[derive(serde::Serialize, serde::Deserialize)] #[serde(deny_unknown_fields)]",
        )
        .type_attribute(
            ".kshift.v1.GetPlanPredictionsRequest",
            "#[derive(serde::Serialize, serde::Deserialize)] #[serde(deny_unknown_fields)]",
        )
        .field_attribute(
            ".kshift.v1.WorkflowHistoryEntry.occurred_at",
            "#[serde(with = \"crate::workflow::timestamp_json\")]",
        )
        .field_attribute(
            ".kshift.v1.WorkflowTransitionRecord.occurred_at",
            "#[serde(with = \"crate::workflow::timestamp_json\")]",
        );
    // Scope the bounded FFI JSON projection to workflow message types only.
    for line in std::fs::read_to_string("../../proto/kshift/v1/workflow.proto")?.lines() {
        if let Some(name) = line
            .strip_prefix("message ")
            .and_then(|line| line.split_whitespace().next())
        {
            builder = builder.type_attribute(
                format!(".kshift.v1.{name}"),
                "#[derive(serde::Serialize, serde::Deserialize)] #[serde(default, deny_unknown_fields)]",
            );
        }
    }
    builder.compile_protos(
        &[
            "../../proto/kshift/v1/kshift.proto",
            "../../proto/kshift/v1/github.proto",
            "../../proto/kshift/v1/workflow.proto",
        ],
        &["../../proto"],
    )?;

    println!("cargo:rerun-if-changed=../../proto/kshift/v1/kshift.proto");
    println!("cargo:rerun-if-changed=../../proto/kshift/v1/github.proto");
    println!("cargo:rerun-if-changed=../../proto/kshift/v1/workflow.proto");
    Ok(())
}
