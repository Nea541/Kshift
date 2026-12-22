-- Optional Task recurrence and travel buffer (Issue #545, Feature #536).
-- Both columns are nullable so existing tasks remain non-repeating with no travel time.

ALTER TABLE kshift.task
    ADD COLUMN repeat_rule text,
    ADD COLUMN travel_minutes_before smallint;

ALTER TABLE kshift.task
    ADD CONSTRAINT task_repeat_rule_check CHECK (
        repeat_rule IS NULL
        OR repeat_rule IN ('daily', 'weekly', 'monthly', 'yearly')
    ),
    ADD CONSTRAINT task_travel_minutes_range_check CHECK (
        travel_minutes_before IS NULL
        OR (
            travel_minutes_before BETWEEN 5 AND 1440
            AND travel_minutes_before % 5 = 0
        )
    );
