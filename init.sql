-- Auto-runs when PostgreSQL container starts
CREATE TABLE IF NOT EXISTS faxes (
  id           SERIAL PRIMARY KEY,
  job_id       VARCHAR(255),
  to_number    VARCHAR(20)  NOT NULL,
  status       VARCHAR(50)  DEFAULT 'pending',
  s3_key       TEXT,
  file_name    VARCHAR(255),
  pages        INTEGER,
  error_msg    TEXT,
  created_at   TIMESTAMP    DEFAULT NOW(),
  updated_at   TIMESTAMP    DEFAULT NOW()
);

-- Index for faster status queries
CREATE INDEX IF NOT EXISTS idx_faxes_status ON faxes(status);
CREATE INDEX IF NOT EXISTS idx_faxes_created ON faxes(created_at DESC);

-- ===========================================================
--  FAX SERVICE — REPORTING TABLES, VIEWS & QUERIES
--  Compatible with: PostgreSQL 14+ (minor adjustments for MySQL)
-- ===========================================================

-- ── 1. BASE TABLE (already exists in the microservice) ───────
-- Included here for reference / standalone reporting DB setup

CREATE TABLE IF NOT EXISTS fax_jobs (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    direction        VARCHAR(20)  NOT NULL,  -- OUTBOUND | INBOUND
    delivery_method  VARCHAR(20)  NOT NULL,  -- FAX | EMAIL_FALLBACK
    status           VARCHAR(20)  NOT NULL,  -- QUEUED|SENDING|SENT|FAILED|RETRYING|RECEIVED|EMAIL_SENT
    to_fax_number    VARCHAR(30),
    from_fax_number  VARCHAR(30),
    to_email         VARCHAR(255),
    from_email       VARCHAR(255),
    subject          VARCHAR(500),
    notes            TEXT,
    hylafax_job_id   VARCHAR(50),
    page_count       INTEGER,
    document_path    VARCHAR(500),
    error_message    TEXT,
    attempts         INTEGER DEFAULT 0,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at     TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_fax_jobs_status      ON fax_jobs (status);
CREATE INDEX IF NOT EXISTS idx_fax_jobs_direction   ON fax_jobs (direction);
CREATE INDEX IF NOT EXISTS idx_fax_jobs_created_at  ON fax_jobs (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_fax_jobs_to_fax_num  ON fax_jobs (to_fax_number);
CREATE INDEX IF NOT EXISTS idx_fax_jobs_delivery    ON fax_jobs (delivery_method);

-- ===========================================================
--  2. REPORTING VIEWS
-- ===========================================================

-- ── v_fax_summary_daily : one row per day with KPIs ─────────
CREATE OR REPLACE VIEW v_fax_summary_daily AS
SELECT
    DATE_TRUNC('day', created_at)::DATE                        AS report_date,
    COUNT(*)                                                   AS total_jobs,
    COUNT(*) FILTER (WHERE direction = 'OUTBOUND')             AS outbound_total,
    COUNT(*) FILTER (WHERE direction = 'INBOUND')              AS inbound_total,
    COUNT(*) FILTER (WHERE status = 'SENT')                    AS sent_success,
    COUNT(*) FILTER (WHERE status = 'EMAIL_SENT')              AS email_fallback_sent,
    COUNT(*) FILTER (WHERE status = 'FAILED')                  AS failed_total,
    COUNT(*) FILTER (WHERE status = 'RETRYING')                AS currently_retrying,
    COUNT(*) FILTER (WHERE delivery_method = 'EMAIL_FALLBACK') AS email_fallback_total,
    COUNT(*) FILTER (WHERE delivery_method = 'FAX')            AS fax_delivery_total,
    COALESCE(SUM(page_count), 0)                               AS total_pages,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE status IN ('SENT','EMAIL_SENT'))
        / NULLIF(COUNT(*) FILTER (WHERE direction = 'OUTBOUND'), 0), 2
    )                                                          AS outbound_success_rate_pct,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE status = 'EMAIL_SENT')
        / NULLIF(COUNT(*) FILTER (WHERE delivery_method = 'EMAIL_FALLBACK'), 0), 2
    )                                                          AS email_fallback_rate_pct,
    ROUND(AVG(attempts) FILTER (WHERE direction = 'OUTBOUND'), 2)
                                                               AS avg_attempts,
    ROUND(
        EXTRACT(EPOCH FROM AVG(completed_at - created_at))
        FILTER (WHERE completed_at IS NOT NULL) / 60, 2
    )                                                          AS avg_completion_minutes
FROM fax_jobs
GROUP BY DATE_TRUNC('day', created_at)::DATE
ORDER BY report_date DESC;


CREATE OR REPLACE VIEW v_fax_summary_daily AS
SELECT
    DATE_TRUNC('day', created_at)::DATE                        AS report_date,
    COUNT(*)                                                   AS total_jobs,
    COUNT(*) FILTER (WHERE direction = 'OUTBOUND')             AS outbound_total,
    COUNT(*) FILTER (WHERE direction = 'INBOUND')              AS inbound_total,
    COUNT(*) FILTER (WHERE status = 'SENT')                    AS sent_success,
    COUNT(*) FILTER (WHERE status = 'EMAIL_SENT')              AS email_fallback_sent,
    COUNT(*) FILTER (WHERE status = 'FAILED')                  AS failed_total,
    COUNT(*) FILTER (WHERE status = 'RETRYING')                AS currently_retrying,
    COUNT(*) FILTER (WHERE delivery_method = 'EMAIL_FALLBACK') AS email_fallback_total,
    COUNT(*) FILTER (WHERE delivery_method = 'FAX')            AS fax_delivery_total,
    COALESCE(SUM(page_count), 0)                               AS total_pages,

    ROUND(
        100.0 * COUNT(*) FILTER (WHERE status IN ('SENT','EMAIL_SENT'))
        / NULLIF(COUNT(*) FILTER (WHERE direction = 'OUTBOUND'), 0),
        2
    ) AS outbound_success_rate_pct,

    ROUND(
        100.0 * COUNT(*) FILTER (WHERE status = 'EMAIL_SENT')
        / NULLIF(COUNT(*) FILTER (WHERE delivery_method = 'EMAIL_FALLBACK'), 0),
        2
    ) AS email_fallback_rate_pct,

    ROUND(
        AVG(attempts) FILTER (WHERE direction = 'OUTBOUND'),
        2
    ) AS avg_attempts,

    ROUND(
        EXTRACT(EPOCH FROM AVG(completed_at - created_at) FILTER (WHERE completed_at IS NOT NULL)) / 60,
        2
    ) AS avg_completion_minutes

FROM fax_jobs
GROUP BY DATE_TRUNC('day', created_at)::DATE
ORDER BY report_date DESC;

-- ── v_fax_summary_hourly : for intraday trend charts ────────
CREATE OR REPLACE VIEW v_fax_summary_hourly AS
SELECT
    DATE_TRUNC('hour', created_at)                             AS hour_bucket,
    COUNT(*)                                                   AS total_jobs,
    COUNT(*) FILTER (WHERE status IN ('SENT','EMAIL_SENT'))    AS successful,
    COUNT(*) FILTER (WHERE status = 'FAILED')                  AS failed,
    COUNT(*) FILTER (WHERE delivery_method = 'EMAIL_FALLBACK') AS email_fallback,
    COALESCE(SUM(page_count), 0)                               AS pages_transmitted
FROM fax_jobs
WHERE created_at >= NOW() - INTERVAL '7 days'
GROUP BY DATE_TRUNC('hour', created_at)
ORDER BY hour_bucket DESC;

-- ── v_fax_by_destination : top fax number report ────────────
CREATE OR REPLACE VIEW v_fax_by_destination AS
SELECT
    COALESCE(to_fax_number, 'UNKNOWN')                         AS fax_number,
    COUNT(*)                                                   AS total_sent,
    COUNT(*) FILTER (WHERE status = 'SENT')                    AS fax_success,
    COUNT(*) FILTER (WHERE status = 'EMAIL_SENT')              AS email_fallback,
    COUNT(*) FILTER (WHERE status = 'FAILED')                  AS failed,
    COALESCE(SUM(page_count), 0)                               AS total_pages,
    MAX(created_at)                                            AS last_contact,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE status IN ('SENT','EMAIL_SENT'))
        / NULLIF(COUNT(*), 0), 2
    )                                                          AS success_rate_pct
FROM fax_jobs
WHERE direction = 'OUTBOUND'
GROUP BY to_fax_number
ORDER BY total_sent DESC;

-- ── v_fax_delivery_breakdown : delivery method analysis not working─────
CREATE OR REPLACE VIEW v_fax_delivery_breakdown AS
SELECT
    delivery_method,
    status,
    COUNT(*)                                                   AS job_count,
    ROUND(AVG(attempts), 2)                                    AS avg_attempts,
    ROUND(
        EXTRACT(EPOCH FROM AVG(completed_at - created_at))
        FILTER (WHERE completed_at IS NOT NULL) / 60, 2
    )                                                          AS avg_completion_minutes,
    COALESCE(SUM(page_count), 0)                               AS total_pages
FROM fax_jobs
GROUP BY delivery_method, status
ORDER BY delivery_method, status;
-- -------------------------- Working ---------------------------
CREATE OR REPLACE VIEW v_fax_delivery_breakdown AS
SELECT
    delivery_method,
    status,
    COUNT(*)                                                   AS job_count,
    ROUND(AVG(attempts), 2)                                    AS avg_attempts,
    ROUND(
        EXTRACT(
            EPOCH FROM AVG(completed_at - created_at)
            FILTER (WHERE completed_at IS NOT NULL)
        ) / 60,
        2
    )                                                          AS avg_completion_minutes,
    COALESCE(SUM(page_count), 0)                               AS total_pages
FROM fax_jobs
GROUP BY delivery_method, status
ORDER BY delivery_method, status;

-- ── v_fax_job_detail : enriched job list for the UI table ───
CREATE OR REPLACE VIEW v_fax_job_detail AS
SELECT
    id,
    direction,
    delivery_method,
    status,
    to_fax_number,
    from_fax_number,
    to_email,
    subject,
    page_count,
    attempts,
    hylafax_job_id,
    error_message,
    created_at,
    updated_at,
    completed_at,
    -- Computed columns for UI display
    CASE
        WHEN completed_at IS NOT NULL
        THEN ROUND(EXTRACT(EPOCH FROM (completed_at - created_at)) / 60, 1)
        ELSE NULL
    END                                                        AS duration_minutes,
    CASE status
        WHEN 'SENT'        THEN 'success'
        WHEN 'EMAIL_SENT'  THEN 'warning'
        WHEN 'FAILED'      THEN 'error'
        WHEN 'RETRYING'    THEN 'warning'
        WHEN 'SENDING'     THEN 'info'
        WHEN 'QUEUED'      THEN 'info'
        WHEN 'RECEIVED'    THEN 'success'
        ELSE 'neutral'
    END                                                        AS status_badge,
    CASE
        WHEN status IN ('SENT', 'RECEIVED', 'EMAIL_SENT') THEN TRUE
        ELSE FALSE
    END                                                        AS is_complete
FROM fax_jobs
ORDER BY created_at DESC;

-- ===========================================================
--  3. STORED QUERIES / FUNCTIONS
-- ===========================================================

-- KPI snapshot for dashboard header cards
CREATE OR REPLACE FUNCTION fn_fax_kpi_snapshot(
    p_from TIMESTAMPTZ DEFAULT NOW() - INTERVAL '30 days',
    p_to   TIMESTAMPTZ DEFAULT NOW()
)
RETURNS TABLE (
    metric_name   TEXT,
    metric_value  NUMERIC,
    metric_label  TEXT
) LANGUAGE SQL AS $$
    SELECT 'total_jobs'         , COUNT(*)::NUMERIC,                                   'Total Jobs'
    FROM fax_jobs WHERE created_at BETWEEN p_from AND p_to
    UNION ALL
    SELECT 'success_rate_pct'   ,
        ROUND(100.0 * COUNT(*) FILTER (WHERE status IN ('SENT','EMAIL_SENT'))
              / NULLIF(COUNT(*) FILTER (WHERE direction='OUTBOUND'), 0), 1),
        'Success Rate %'
    FROM fax_jobs WHERE created_at BETWEEN p_from AND p_to
    UNION ALL
    SELECT 'email_fallback_pct' ,
        ROUND(100.0 * COUNT(*) FILTER (WHERE delivery_method='EMAIL_FALLBACK')
              / NULLIF(COUNT(*), 0), 1),
        'Email Fallback %'
    FROM fax_jobs WHERE created_at BETWEEN p_from AND p_to
    UNION ALL
    SELECT 'total_pages'        , COALESCE(SUM(page_count), 0)::NUMERIC, 'Pages Transmitted'
    FROM fax_jobs WHERE created_at BETWEEN p_from AND p_to
    UNION ALL
    SELECT 'failed_jobs'        , COUNT(*) FILTER (WHERE status='FAILED')::NUMERIC, 'Failed Jobs'
    FROM fax_jobs WHERE created_at BETWEEN p_from AND p_to
    UNION ALL
    SELECT 'avg_completion_min' ,
        ROUND(EXTRACT(EPOCH FROM AVG(completed_at - created_at))
              FILTER (WHERE completed_at IS NOT NULL) / 60, 1),
        'Avg Completion (min)'
    FROM fax_jobs WHERE created_at BETWEEN p_from AND p_to;

-- ===========================================================
--  4. SAMPLE DATA (for dev/demo)
-- ===========================================================

INSERT INTO fax_jobs (direction, delivery_method, status, to_fax_number, from_fax_number, subject, page_count, attempts, created_at, completed_at)
SELECT
    (ARRAY['OUTBOUND','OUTBOUND','OUTBOUND','INBOUND'])[floor(random()*4+1)],
    (ARRAY['FAX','FAX','FAX','EMAIL_FALLBACK'])[floor(random()*4+1)],
    (ARRAY['SENT','SENT','SENT','EMAIL_SENT','FAILED','RETRYING','RECEIVED'])[floor(random()*7+1)],
    '+1' || (2000000000 + floor(random() * 999999999))::TEXT,
    '+18005550000',
    (ARRAY['Invoice #','Contract #','Report #','Claim #','Form '])[floor(random()*5+1)] ||
    floor(random()*9000+1000)::TEXT,
    floor(random()*10+1)::INTEGER,
    floor(random()*3+1)::INTEGER,
    NOW() - (random() * INTERVAL '90 days'),
    CASE WHEN random() > 0.1 THEN NOW() - (random() * INTERVAL '89 days') ELSE NULL END
FROM generate_series(1, 500);
