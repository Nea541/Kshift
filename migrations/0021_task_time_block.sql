-- Optional Task time block (Research #474 Option A).
-- The column pair is nullable so existing all-day tasks remain unchanged.

ALTER TABLE kshift.task
    ADD COLUMN time_block_start_minute smallint,
    ADD COLUMN time_block_duration_minutes smallint;

ALTER TABLE kshift.task
    ADD CONSTRAINT task_time_block_pair_check CHECK (
        (time_block_start_minute IS NULL) = (time_block_duration_minutes IS NULL)
    ),
    ADD CONSTRAINT task_time_block_range_check CHECK (
        time_block_start_minute IS NULL
        OR (
            time_block_start_minute BETWEEN 0 AND 1439
            AND time_block_duration_minutes BETWEEN 15 AND 1440
            AND time_block_start_minute % 15 = 0
            AND time_block_duration_minutes % 15 = 0
            AND time_block_start_minute + time_block_duration_minutes <= 2880
        )
    );
