-- Extend Task repeat rules with canonical bounded custom intervals (Issue #547).
-- Presets keep their original wire values; N=1 is normalized by Domain before write.

ALTER TABLE kshift.task
    DROP CONSTRAINT task_repeat_rule_check;

ALTER TABLE kshift.task
    ADD CONSTRAINT task_repeat_rule_check CHECK (
        repeat_rule IS NULL
        OR repeat_rule IN ('daily', 'weekly', 'monthly', 'yearly')
        OR repeat_rule ~ '^every:([2-9]|[1-9][0-9]):(day|week|month|year)$'
    );
