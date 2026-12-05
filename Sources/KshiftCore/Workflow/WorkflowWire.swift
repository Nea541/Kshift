import Foundation

// #291 C ABI JSON projection: snake_case, numeric enums, byte arrays, and integer revisions.
// Keep the wire structs private to the Core adapter instead of teaching the UI the protobuf shape.
enum WorkflowWire {
    struct Empty: Encodable {}
    struct Selector: Codable, Sendable { let project_id: String; let workflow_id: String }
    struct Read: Encodable { let selector: Selector; let include_recent_history = true }
    struct Explain: Encodable { let selector: Selector }
    struct Command: Codable, Sendable {
        struct Transition: Codable, Sendable {
            let client_id: String
            let command_id: String
            let expected_revision: Int
            let source: Attempt
            let action: Int
            let rollback_target: Int?
            let reason: String?
        }
        let selector: Selector
        let transition: Transition
    }
    struct Attempt: Codable, Equatable, Sendable { let stage: Int; let attempt: UInt64 }
    struct Pin: Decodable, Equatable { let key: String; let version: UInt32; let content_sha256: [UInt8] }
    struct TemplateReply: Decodable {
        let template: Template
        let pin: Pin
    }
    struct Template: Decodable {
        let key: String; let version: UInt32; let stages: [Stage]
    }
    struct Stage: Decodable { let stage: Int; let gates: [GateDefinition]; let transitions: [Edge] }
    struct GateDefinition: Decodable { let key: String; let dri_role: Int; let all_target_platforms: Bool }
    struct Edge: Decodable, Sendable { let from: Int; let action: Int; let to: Int; let guards: [Int]; let side_effects: [Int] }
    struct Instance: Decodable {
        let state: State
        let locked_stages: [Int]
        let inherited_platforms: Platforms?
        let writeback_delivery: Delivery?
        let recent_history: [History]?
        let active_sources: [AttemptSources]?
        let repository_binding_status: Int?
    }
    struct State: Decodable {
        let workflow_id: String
        let discussion: Discussion
        let revision: Int
        let template: Pin
        let active_attempts: [Node]
        let baseline: Baseline?
    }
    struct Discussion: Decodable, Sendable { let binding_id: String; let external_object_id: String }
    struct Platforms: Decodable { let intake_revision: UInt64; let platform_keys: [String] }
    struct Node: Decodable {
        let attempt: Attempt; let status: Int; let intake_revision: UInt64?; let baseline_version: UInt32?
        let matrix_items: [Item]
    }
    struct Item: Decodable {
        let gate_key: String; let status: Int; let dri: DRI?; let supporting_roles: [Int]
        let conclusion: String?; let evidence: [Evidence]
    }
    struct DRI: Decodable { let actor_id: String; let role: Int }
    struct Evidence: Decodable, Sendable { let evidence_id: String; let source_version: String? }
    struct Baseline: Decodable {
        let status: Int; let locked_versions: [Version]; let draft_content: Content?
    }
    struct Version: Decodable { let version: UInt32; let content: Content? }
    struct Content: Decodable { let target_metrics: String; let experience_boundaries: String; let acceptance_criteria: String }
    struct Gates: Decodable { let revision: Int; let gates: [Gate]; let requirements: [EffectiveGate] }
    struct Gate: Decodable, Sendable {
        let gate_key: String; let attempt: Attempt?; let verdict: Int
        let branch_results: [Branch]; let explanation: String?; let evidence: [Evidence]
    }
    struct Branch: Decodable, Sendable { let branch_key: String; let verdict: Int }
    struct EffectiveGate: Decodable { let stage: Int; let gate_key: String; let requirement: Requirement? }
    struct Requirement: Decodable { let mode: Int; let evidence_requirement: String; let routing_reason: String? }
    struct DecisionReply: Decodable { let decision: Decision }
    struct ExecuteReply: Decodable, Sendable { let decision: Decision; let record: Receipt? }
    struct Receipt: Decodable, Sendable { let event_id: String; let revision: Int }
    struct Decision: Decodable, Sendable {
        let current_revision: Int; let allowed: Bool; let reasons: [String]; let edge: Edge?
        let destination: Attempt?; let unlock_successor: Attempt?; let rollback: Rollback?; let gates: [Gate]
    }
    struct Rollback: Decodable, Sendable {
        let target_previous_attempt: Attempt?; let invalidated_downstream: [Attempt]
        let unfreeze_baseline: Bool; let previous_locked_baseline_version: UInt32?; let unlock_intake_metadata: Bool
    }
    struct History: Decodable {
        let event_id: String; let revision: Int; let source: Attempt?; let action: Int
        let destination: Attempt?; let occurred_at: Timestamp?
    }
    struct AttemptSources: Decodable { let attempt: Attempt?; let source_facts: [Fact] }
    struct Timestamp: Decodable { let seconds: Int64; let nanos: Int32 }
    struct Fact: Decodable { let binding_id: String; let kind: Int; let external_object_id: String; let source_version: String }
    struct Delivery: Decodable { let event_id: String; let operation_id: String?; let operation_state: Int; let handoff_error: String? }
}
