-- Optional Task reminder offset (Issue #538, Feature #536).
-- The column is nullable so existing tasks remain without a reminder.

ALTER TABLE kshift.task
    ADD COLUMN reminder_minutes_before smallint;

ALTER TABLE kshift.task
    ADD CONSTRAINT task_reminder_range_check CHECK (
        reminder_minutes_before IS NULL
        OR (
            reminder_minutes_before BETWEEN 0 AND 10080
            AND reminder_minutes_before % 5 = 0
        )
    );
