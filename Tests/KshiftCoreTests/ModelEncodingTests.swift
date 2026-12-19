import XCTest
import KshiftPresentation
@testable import KshiftCore

final class ModelEncodingTests: XCTestCase {
    func testCommandEncodingUsesCStableWireKeys() throws {
        let envelope = CommandEnvelope(
            requestID: "req-1",
            expectedRevision: 4,
            actorID: "person-mia",
            command: .setStatus(
                SetTasksStatusCommand(
                    items: [TaskVersionRef(taskID: "task-1", expectedTaskVersion: 2)],
                    status: .done
                )
            )
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(envelope)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"request_id\":\"req-1\""))
        XCTAssertTrue(json.contains("\"expected_revision\":4"))
        XCTAssertTrue(json.contains("\"kind\":\"set_tasks_status\""))
        XCTAssertTrue(json.contains("\"task_id\":\"task-1\""))
        XCTAssertTrue(json.contains("\"status\":\"done\""))
    }

    func testDateConversionRoundTripsWithoutTimezoneShift() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let date = try XCTUnwrap(KshiftDate.date(from: "2026-11-13", calendar: calendar))
        XCTAssertEqual(KshiftDate.isoString(from: date, calendar: calendar), "2026-11-13")
    }

    func testCreateTaskKeepsEveryAssignee() throws {
        let envelope = CommandEnvelope(
            requestID: "req-2",
            expectedRevision: 4,
            actorID: "person-mia",
            command: .create(
                CreateTaskCommand(
                    title: "Shared task",
                    notes: "",
                    status: .todo,
                    priority: .medium,
                    assigneeIDs: ["person-mia", "person-noah"],
                    dueDate: "2026-11-13"
                )
            )
        )
        let data = try JSONEncoder().encode(envelope)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(json.contains("\"assignee_ids\":[\"person-mia\",\"person-noah\"]"))
    }

    func testCreateTaskFFIEncodingCarriesParentAndDependencies() throws {
        let envelope = CommandEnvelope(
            requestID: "req-hierarchy",
            expectedRevision: 4,
            actorID: "person-mia",
            command: .create(
                CreateTaskCommand(
                    title: "Child task",
                    notes: "",
                    status: .todo,
                    priority: .medium,
                    assigneeIDs: [],
                    dueDate: "2026-11-13",
                    parentTaskID: "parent-1",
                    dependencyTaskIDs: ["dep-1", "dep-2"]
                )
            )
        )
        let data = try RustClient.encodeCommand(
            projectID: "project-1",
            envelope: envelope,
            clientID: "client-1"
        )
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(json.contains("\"parent_task_id\":\"parent-1\""))
        XCTAssertTrue(json.contains("\"dependency_task_ids\":[\"dep-1\",\"dep-2\"]"))
    }

    func testCreateTaskFFIEncodingCarriesTimeBlock() throws {
        let envelope = CommandEnvelope(
            requestID: "req-time-block",
            expectedRevision: 4,
            actorID: "person-mia",
            command: .create(
                CreateTaskCommand(
                    title: "Timed task",
                    notes: "",
                    status: .todo,
                    priority: .medium,
                    assigneeIDs: [],
                    dueDate: "2026-12-19",
                    timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 90)
                )
            )
        )
        let data = try RustClient.encodeCommand(
            projectID: "project-1",
            envelope: envelope,
            clientID: "client-1"
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let command = try XCTUnwrap(object["command"] as? [String: Any])
        let value = try XCTUnwrap(command["value"] as? [String: Any])
        let block = try XCTUnwrap(value["time_block"] as? [String: Any])
        XCTAssertEqual(block["start_minute"] as? Int, 540)
        XCTAssertEqual(block["duration_minutes"] as? Int, 90)
    }

    func testUpdateTaskFFIEncodingDistinguishesKeepClearAndSetTimeBlock() throws {
        let base = UpdateTaskCommand(
            taskID: "task-1",
            expectedTaskVersion: 2,
            title: "Timed task",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-19",
            position: 1_024
        )
        let keep = try RustClient.encodeCommand(
            projectID: "project-1",
            envelope: CommandEnvelope(
                requestID: "req-keep",
                expectedRevision: 4,
                actorID: "person-mia",
                command: .update(base)
            ),
            clientID: "client-1"
        )
        let keepValue = try XCTUnwrap(
            (JSONSerialization.jsonObject(with: keep) as? [String: Any])?["command"] as? [String: Any]
        )?["value"] as? [String: Any]
        XCTAssertNil(keepValue?["time_block"])

        let cleared = try RustClient.encodeCommand(
            projectID: "project-1",
            envelope: CommandEnvelope(
                requestID: "req-clear",
                expectedRevision: 4,
                actorID: "person-mia",
                command: .update(
                    UpdateTaskCommand(
                        taskID: base.taskID,
                        expectedTaskVersion: base.expectedTaskVersion,
                        title: base.title,
                        notes: base.notes,
                        status: base.status,
                        priority: base.priority,
                        assigneeIDs: base.assigneeIDs,
                        dueDate: base.dueDate,
                        position: base.position,
                        clearTimeBlock: true
                    )
                )
            ),
            clientID: "client-1"
        )
        let clearValue = try XCTUnwrap(
            (JSONSerialization.jsonObject(with: cleared) as? [String: Any])?["command"] as? [String: Any]
        )?["value"] as? [String: Any]
        XCTAssertTrue(clearValue?["time_block"] is NSNull)

        let set = try RustClient.encodeCommand(
            projectID: "project-1",
            envelope: CommandEnvelope(
                requestID: "req-set",
                expectedRevision: 4,
                actorID: "person-mia",
                command: .update(
                    UpdateTaskCommand(
                        taskID: base.taskID,
                        expectedTaskVersion: base.expectedTaskVersion,
                        title: base.title,
                        notes: base.notes,
                        status: base.status,
                        priority: base.priority,
                        assigneeIDs: base.assigneeIDs,
                        dueDate: base.dueDate,
                        position: base.position,
                        timeBlock: TaskTimeBlock(startMinute: 1_380, durationMinutes: 120)
                    )
                )
            ),
            clientID: "client-1"
        )
        let setValue = try XCTUnwrap(
            (JSONSerialization.jsonObject(with: set) as? [String: Any])?["command"] as? [String: Any]
        )?["value"] as? [String: Any]
        let block = try XCTUnwrap(setValue?["time_block"] as? [String: Any])
        XCTAssertEqual(block["start_minute"] as? Int, 1_380)
        XCTAssertEqual(block["duration_minutes"] as? Int, 120)
    }

    func testTaskItemDecodesOptionalTimeBlock() throws {
        let json = """
        {
          "id": "task-1",
          "project_id": "project-1",
          "title": "Timed task",
          "notes": "",
          "status": "todo",
          "priority": "medium",
          "assignee_ids": [],
          "due_date": "2026-12-19",
          "tags": [],
          "dependency_task_ids": [],
          "position": 1024,
          "version": 1,
          "updated_at": "2026-12-19T00:00:00Z",
          "updated_by": "person-mia",
          "history": [],
          "time_block": {"start_minute": 540, "duration_minutes": 90}
        }
        """
        let task = try JSONDecoder().decode(TaskItem.self, from: Data(json.utf8))
        XCTAssertEqual(task.timeBlock, TaskTimeBlock(startMinute: 540, durationMinutes: 90))
    }

    func testGitHubWorkItemFFIMappingPreservesKindsAndNativeSubIssues() throws {
        let json = """
        {
          "objects": [
            {
              "object_id": "projection-224",
              "binding_id": "binding-1",
              "kind": "issue",
              "external_object_id": "224",
              "parent_external_object_id": null,
              "source_version": "2026-12-01T00:00:00Z",
              "title": "Parent issue",
              "workflow_state": "OPEN",
              "author_login": "wyz541",
              "source_url": "https://github.com/wyz541/Kshift/issues/224",
              "external_updated_at": "2026-12-01T00:00:00Z",
              "last_synced_at": "2026-12-01T00:05:00Z",
              "freshness": "fresh",
              "metadata_json": "{\\\"number\\\":224,\\\"labels\\\":[\\\"P1\\\",\\\"feature\\\"],\\\"assignees\\\":[\\\"wyz541\\\"]}",
              "is_truncated": false,
              "visibility": "visible"
            },
            {
              "object_id": "projection-225",
              "binding_id": "binding-1",
              "kind": "issue",
              "external_object_id": "225",
              "parent_external_object_id": "224",
              "source_version": "2026-12-01T00:00:00Z",
              "title": "Child issue",
              "workflow_state": "CLOSED",
              "author_login": "wyz541",
              "source_url": "https://github.com/wyz541/Kshift/issues/225",
              "external_updated_at": "2026-12-01T00:00:00Z",
              "last_synced_at": "2026-12-01T00:05:00Z",
              "freshness": "stale",
              "metadata_json": "{\\\"number\\\":225,\\\"labels\\\":[\\\"research\\\"],\\\"assignees\\\":[]}",
              "is_truncated": true,
              "visibility": "visible"
            },
            {
              "object_id": "projection-pr-239",
              "binding_id": "binding-1",
              "kind": "pull_request",
              "external_object_id": "239",
              "parent_external_object_id": null,
              "source_version": "2026-12-01T00:00:00Z",
              "title": "Sync PR",
              "workflow_state": "OPEN",
              "author_login": "wyz541",
              "source_url": "https://github.com/wyz541/Kshift/pull/239",
              "external_updated_at": "2026-12-01T00:00:00Z",
              "last_synced_at": "2026-12-01T00:05:00Z",
              "freshness": "fresh",
              "metadata_json": "{\\\"number\\\":239,\\\"merged\\\":true,\\\"head_ref\\\":\\\"issue/228\\\",\\\"head_sha\\\":\\\"965ec8f111ba8bfc\\\"}",
              "is_truncated": false,
              "visibility": "visible"
            },
            {
              "object_id": "projection-discussion-211",
              "binding_id": "binding-1",
              "kind": "discussion",
              "external_object_id": "211",
              "parent_external_object_id": null,
              "source_version": "2026-12-01T00:00:00Z",
              "title": "RFC",
              "workflow_state": "OPEN",
              "author_login": "wyz541",
              "source_url": "https://github.com/wyz541/Kshift/discussions/211",
              "external_updated_at": "2026-12-01T00:00:00Z",
              "last_synced_at": "2026-12-01T00:05:00Z",
              "freshness": "fresh",
              "metadata_json": "{\\\"number\\\":211}",
              "is_truncated": false,
              "visibility": "visible"
            },
            {
              "object_id": "projection-commit-dd121bf",
              "binding_id": "binding-1",
              "kind": "commit",
              "external_object_id": "dd121bf",
              "parent_external_object_id": null,
              "source_version": "dd121bf",
              "title": "Merge #234",
              "workflow_state": null,
              "author_login": "wyz541",
              "source_url": "https://github.com/wyz541/Kshift/commit/dd121bf",
              "external_updated_at": "2026-12-01T00:00:00Z",
              "last_synced_at": "2026-12-01T00:05:00Z",
              "freshness": "fresh",
              "metadata_json": "{}",
              "is_truncated": false,
              "visibility": "visible"
            }
          ],
          "permission": {"allowed": true, "effective_access": "read", "reason": "allowed"},
          "next_page_token": null,
          "truncated": false
        }
        """
        let projection = try RustClient.decodeGitHubWorkItems(
            Data(json.utf8),
            projectID: "project-1"
        )

        XCTAssertEqual(projection.items.map(\.kind), [.issue, .issue, .pullRequest, .discussion, .commit])
        XCTAssertEqual(projection.hierarchyLinks.count, 1)
        XCTAssertEqual(projection.hierarchyLinks.first?.kind, .nativeSubIssue)
        XCTAssertEqual(projection.items[0].priority, .high)
        XCTAssertEqual(projection.items[1].status, .done)
        XCTAssertEqual(projection.items[1].source.freshness, .stale)
        XCTAssertTrue(projection.items[1].source.isTruncated)
        XCTAssertEqual(projection.items[2].status, .done)
        XCTAssertEqual(projection.items[2].source.metadata.branch, "issue/228")
        XCTAssertEqual(projection.items[2].source.metadata.shortSHA, "965ec8f")
        XCTAssertEqual(projection.items[3].status, .review)
        XCTAssertEqual(projection.items[4].status, .done)
    }

    func testProjectDatesDoNotMoveWhenUserTimeZoneChanges() throws {
        var projectCalendar = Calendar(identifier: .gregorian)
        projectCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let projectDate = try XCTUnwrap(KshiftDate.date(from: "2026-11-13", calendar: projectCalendar))

        XCTAssertEqual(KshiftDate.isoString(from: projectDate, calendar: projectCalendar), "2026-11-13")
    }

    func testAbsoluteTimestampUsesUserTimeZoneForDisplay() {
        let utc = KshiftTime.formatTimestamp(
            "2026-11-13T16:30:00Z",
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US_POSIX"),
            format: "yyyy-MM-dd HH:mm"
        )
        let shanghai = KshiftTime.formatTimestamp(
            "2026-11-13T16:30:00Z",
            timeZone: TimeZone(identifier: "Asia/Shanghai")!,
            locale: Locale(identifier: "en_US_POSIX"),
            format: "yyyy-MM-dd HH:mm"
        )

        XCTAssertEqual(utc, "2026-11-13 16:30")
        XCTAssertEqual(shanghai, "2026-11-14 00:30")
    }

    func testSnapshotMappingGroupsAuditHistoryByTask() throws {
        let json = """
        {
          "project": {
            "id": "project-1",
            "name": "Live Kshift",
            "current_revision": 3
          },
          "members": [
            {
              "user_id": "person-1",
              "display_name": "Mia Chen"
            }
          ],
          "tasks": [
            {
              "id": "task-1",
              "project_id": "project-1",
              "title": "Live history task",
              "description_markdown": "",
              "status": "done",
              "priority": "high",
              "assignee_ids": ["person-1"],
              "planned_on": "2026-11-13",
              "due_on": "2026-11-13",
              "version": 2,
              "updated_by": "person-1",
              "updated_at": "2026-11-13T02:00:02Z"
            }
          ],
          "audit": [
            {
              "id": "audit-1",
              "revision": 2,
              "action": "create_task",
              "summary": "创建任务 Live history task",
              "task_id": "task-1",
              "actor_id": "person-1",
              "occurred_at": "2026-11-13T02:00:01Z"
            },
            {
              "id": "audit-2",
              "revision": 3,
              "action": "update_task",
              "summary": "更新任务 Live history task",
              "task_id": "task-1",
              "actor_id": "person-1",
              "occurred_at": "2026-11-13T02:00:02Z"
            }
          ]
        }
        """

        let snapshot = try RustClient.decodeSnapshot(Data(json.utf8))
        let task = try XCTUnwrap(snapshot.tasks.first)

        XCTAssertEqual(snapshot.audit.count, 2)
        XCTAssertEqual(task.history.map(\.revision), [2, 3])
        XCTAssertEqual(
            task.history.map(\.summary),
            ["创建任务 Live history task", "更新任务 Live history task"]
        )
        XCTAssertEqual(task.history.first?.actorID, "person-1")
    }
}
