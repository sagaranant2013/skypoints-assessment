USE WAREHOUSE SKYPOINTS_WH;

CREATE OR REPLACE VIEW SKYPOINTS.STG.REDEMPTION_ENVELOPES AS
WITH envelopes AS (
    SELECT
        record_id, source_file, source_position, payload,
        SKYPOINTS.STG.CLEAN_TEXT(payload:member_id) AS member_id,
        SKYPOINTS.STG.ISO_OR_YMD(SKYPOINTS.STG.CLEAN_TEXT(payload:feed_date)) AS feed_date
    FROM SKYPOINTS.RAW.EVENTS
    WHERE record_type = 'redemption_feed' AND contract_version = 1
)
SELECT
    *,
    ARRAY_CONSTRUCT_COMPACT(
        IFF(member_id IS NULL OR LENGTH(member_id) > 18, 'INVALID_MEMBER_ID', NULL),
        IFF(feed_date IS NULL, 'INVALID_FEED_DATE', NULL),
        IFF(COALESCE(TYPEOF(payload:redemptions), '') <> 'ARRAY', 'EXPECTED_REDEMPTIONS_ARRAY', NULL)
    ) AS errors
FROM envelopes;

CREATE TABLE IF NOT EXISTS SKYPOINTS.STG.REDEMPTION (
    record_id VARCHAR NOT NULL,
    source_file VARCHAR NOT NULL,
    source_position NUMBER NOT NULL,
    array_index NUMBER NOT NULL,
    member_id VARCHAR NOT NULL,
    feed_date DATE NOT NULL,
    partner VARCHAR,
    txn_id VARCHAR,
    txn_date DATE,
    miles_redeemed NUMBER(38, 0),
    status VARCHAR,
    errors ARRAY NOT NULL
);

INSERT OVERWRITE INTO SKYPOINTS.STG.REDEMPTION
WITH flattened AS (
    SELECT
        e.record_id, e.source_file, e.source_position, item.index AS array_index,
        e.member_id, e.feed_date,
        UPPER(SKYPOINTS.STG.CLEAN_TEXT(item.value:partner)) AS partner,
        SKYPOINTS.STG.CLEAN_TEXT(item.value:txn_id) AS txn_id,
        SKYPOINTS.STG.ISO_OR_YMD(SKYPOINTS.STG.CLEAN_TEXT(item.value:txn_date)) AS txn_date,
        SKYPOINTS.STG.CLEAN_TEXT(item.value:miles_redeemed) AS miles_text,
        UPPER(SKYPOINTS.STG.CLEAN_TEXT(item.value:status)) AS status
    FROM (
        SELECT * FROM SKYPOINTS.STG.REDEMPTION_ENVELOPES WHERE ARRAY_SIZE(errors) = 0
    ) AS e, LATERAL FLATTEN(INPUT => e.payload:redemptions) AS item
),
typed AS (
    SELECT *, IFF(REGEXP_LIKE(miles_text, '[0-9]{1,38}'), TRY_TO_NUMBER(miles_text), NULL) AS miles_redeemed
    FROM flattened
)
SELECT
    record_id, source_file, source_position, array_index, member_id, feed_date,
    partner, txn_id, txn_date, miles_redeemed, status,
    ARRAY_CONSTRUCT_COMPACT(
        IFF(partner IS NULL, 'MISSING_PARTNER', NULL),
        IFF(txn_id IS NULL, 'MISSING_TRANSACTION_ID', NULL),
        IFF(txn_date IS NULL OR txn_date > feed_date, 'INVALID_TRANSACTION_DATE', NULL),
        IFF(miles_redeemed IS NULL OR miles_redeemed <= 0, 'INVALID_MILES', NULL),
        IFF(status IS NULL OR status NOT IN ('COMPLETED', 'PENDING', 'CANCELLED'), 'INVALID_STATUS', NULL)
    )
FROM typed;

CREATE OR REPLACE VIEW SKYPOINTS.STG.REDEMPTION_REJECTS AS
SELECT record_id, source_file, source_position, NULL::NUMBER AS array_index, errors
FROM SKYPOINTS.STG.REDEMPTION_ENVELOPES
WHERE ARRAY_SIZE(errors) > 0
UNION ALL
SELECT record_id, source_file, source_position, array_index, errors
FROM SKYPOINTS.STG.REDEMPTION
WHERE ARRAY_SIZE(errors) > 0;

CREATE OR REPLACE VIEW SKYPOINTS.STG.REDEMPTION_CANDIDATES AS
SELECT
    *,
    SHA2(TO_JSON(ARRAY_CONSTRUCT(member_id, txn_date, miles_redeemed, status)), 256) AS redemption_hash
FROM SKYPOINTS.STG.REDEMPTION
WHERE partner IS NOT NULL AND txn_id IS NOT NULL
QUALIFY feed_date = MAX(feed_date) OVER (PARTITION BY partner, txn_id);

CREATE OR REPLACE VIEW SKYPOINTS.STG.BLOCKED_REDEMPTIONS AS
SELECT
    partner, txn_id, feed_date,
    SUM(IFF(ARRAY_SIZE(errors) > 0, 1, 0)) AS invalid_rows,
    COUNT(DISTINCT redemption_hash) AS distinct_transactions
FROM SKYPOINTS.STG.REDEMPTION_CANDIDATES
GROUP BY partner, txn_id, feed_date
HAVING SUM(IFF(ARRAY_SIZE(errors) > 0, 1, 0)) > 0 OR COUNT(DISTINCT redemption_hash) > 1;

CREATE TABLE IF NOT EXISTS SKYPOINTS.CURATED.FACT_REDEMPTION (
    partner VARCHAR NOT NULL,
    txn_id VARCHAR NOT NULL,
    member_id VARCHAR(18) NOT NULL,
    txn_date DATE NOT NULL,
    feed_date DATE NOT NULL,
    miles_redeemed NUMBER(38, 0) NOT NULL,
    status VARCHAR NOT NULL,
    redemption_hash VARCHAR NOT NULL,
    record_id VARCHAR NOT NULL,
    array_index NUMBER NOT NULL,
    PRIMARY KEY (partner, txn_id)
);

MERGE INTO SKYPOINTS.CURATED.FACT_REDEMPTION AS target
USING (
    SELECT
        r.partner, r.txn_id, r.member_id, r.txn_date, r.feed_date,
        r.miles_redeemed, r.status, r.redemption_hash, r.record_id, r.array_index
    FROM SKYPOINTS.STG.REDEMPTION_CANDIDATES AS r
    WHERE NOT EXISTS (
        SELECT 1 FROM SKYPOINTS.STG.BLOCKED_REDEMPTIONS AS b
        WHERE b.partner = r.partner AND b.txn_id = r.txn_id
    )
    QUALIFY ROW_NUMBER() OVER (PARTITION BY r.partner, r.txn_id ORDER BY r.record_id, r.array_index) = 1
) AS source
ON target.partner = source.partner AND target.txn_id = source.txn_id
WHEN MATCHED AND source.feed_date > target.feed_date THEN UPDATE ALL BY NAME
WHEN NOT MATCHED THEN INSERT ALL BY NAME;

CREATE OR REPLACE VIEW SKYPOINTS.CURATED.REDEMPTION_WITH_CURRENT_MEMBER AS
SELECT r.*, m.member_name, m.country AS current_country, m.member_id IS NOT NULL AS profile_matched
FROM SKYPOINTS.CURATED.FACT_REDEMPTION AS r
LEFT JOIN SKYPOINTS.CURATED.MEMBER_CURRENT AS m ON m.member_id = r.member_id;
