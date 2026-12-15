USE WAREHOUSE SKYPOINTS_WH;

-- Set this to the business date for the run. Use the same date when replaying it.
SET as_of_date = TO_DATE('2024-05-01', 'YYYY-MM-DD');

CREATE OR REPLACE FUNCTION SKYPOINTS.STG.CLEAN_TEXT(value VARIANT)
RETURNS VARCHAR
LANGUAGE SQL
AS $$
    CASE
        WHEN value IS NULL OR IS_NULL_VALUE(value) THEN NULL
        WHEN UPPER(TRIM(value::VARCHAR)) IN ('', 'NULL') THEN NULL
        ELSE TRIM(value::VARCHAR)
    END
$$;

CREATE OR REPLACE FUNCTION SKYPOINTS.STG.ISO_OR_YMD(value VARCHAR)
RETURNS DATE
LANGUAGE SQL
AS $$
    CASE
        WHEN REGEXP_LIKE(value, '[0-9]{4}-[0-9]{2}-[0-9]{2}') THEN TRY_TO_DATE(value, 'YYYY-MM-DD')
        WHEN REGEXP_LIKE(value, '[0-9]{8}') THEN TRY_TO_DATE(value, 'YYYYMMDD')
    END
$$;

CREATE OR REPLACE FUNCTION SKYPOINTS.STG.US_DATE(value VARCHAR)
RETURNS DATE
LANGUAGE SQL
AS $$
    CASE
        WHEN REGEXP_LIKE(value, '[0-9]{8}') THEN TRY_TO_DATE(value, 'MMDDYYYY')
        WHEN REGEXP_LIKE(value, '[0-9]{7}') THEN
            CASE
                WHEN TRY_TO_DATE('0' || value, 'MMDDYYYY') IS NULL
                    THEN TRY_TO_DATE(LEFT(value, 2) || '0' || SUBSTR(value, 3), 'MMDDYYYY')
                WHEN TRY_TO_DATE(LEFT(value, 2) || '0' || SUBSTR(value, 3), 'MMDDYYYY') IS NULL
                    THEN TRY_TO_DATE('0' || value, 'MMDDYYYY')
            END
    END
$$;

CREATE OR REPLACE FUNCTION SKYPOINTS.STG.PIPE_DOB(value VARCHAR)
RETURNS DATE
LANGUAGE SQL
AS $$
    CASE
        WHEN REGEXP_LIKE(value, '[0-9]{8}') THEN
            CASE
                WHEN TRY_TO_DATE(value, 'DDMMYYYY') = TRY_TO_DATE(value, 'MMDDYYYY')
                    THEN TRY_TO_DATE(value, 'DDMMYYYY')
                WHEN TRY_TO_DATE(value, 'DDMMYYYY') IS NULL THEN TRY_TO_DATE(value, 'MMDDYYYY')
                WHEN TRY_TO_DATE(value, 'MMDDYYYY') IS NULL THEN TRY_TO_DATE(value, 'DDMMYYYY')
            END
    END
$$;

CREATE TABLE IF NOT EXISTS SKYPOINTS.STG.MEMBER_PROFILE (
    record_id VARCHAR NOT NULL,
    source_file VARCHAR NOT NULL,
    source_sheet VARCHAR,
    source_position NUMBER NOT NULL,
    trusted_profile BOOLEAN NOT NULL,
    member_id VARCHAR,
    member_name VARCHAR,
    country VARCHAR,
    profile_version NUMBER(38, 0),
    enrollment_date DATE,
    last_flight_date DATE,
    dob DATE,
    tier_code VARCHAR,
    agent_name VARCHAR,
    state VARCHAR,
    post_code VARCHAR,
    is_active VARCHAR,
    member_type VARCHAR,
    age INTEGER,
    stale_member BOOLEAN,
    as_of_date DATE NOT NULL,
    errors ARRAY NOT NULL,
    warnings ARRAY NOT NULL
);

INSERT OVERWRITE INTO SKYPOINTS.STG.MEMBER_PROFILE
WITH mapped AS (
    SELECT
        record_id, source_file, source_sheet, source_position, source_format, trusted_profile,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:member_id, payload:Member_Id, payload:ID, payload:"Unique ID")) AS member_id,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:member_name, payload:Member_Name, payload:Name, payload:"Member Name")) AS member_name,
        UPPER(COALESCE(SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:country, payload:Country)), source_country)) AS input_country,
        SKYPOINTS.STG.CLEAN_TEXT(payload:profile_version) AS version_text,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:enrollment_date, payload:Enrollment_Date, payload:EnrollmentDate, payload:"Date of Enrollment")) AS enrollment_text,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:last_flight_date, payload:Last_Flight_Date, payload:FlightDate, payload:"Flight Date", payload:"Date of Flight")) AS flight_text,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:dob, payload:DOB, payload:"Date of Birth")) AS dob_text,
        UPPER(SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:tier_code, payload:Tier_Code, payload:TierCode, payload:"Tier Type"))) AS tier_code,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:agent_name, payload:Agent_Name)) AS agent_name,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:state, payload:State)) AS state,
        SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:post_code, payload:Post_Code)) AS post_code,
        UPPER(SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:is_active, payload:Is_Active))) AS is_active,
        UPPER(SKYPOINTS.STG.CLEAN_TEXT(COALESCE(payload:member_type, payload:"Individual or Corporate"))) AS member_type,
        source_country = 'USA' AND NOT trusted_profile AS uses_us_dates
    FROM SKYPOINTS.RAW.EVENTS
    WHERE record_type = 'member_profile' AND contract_version = 1
),
typed AS (
    SELECT
        *,
        CASE input_country
            WHEN 'AU' THEN 'AUS'
            WHEN 'PHIL' THEN 'PHL'
            WHEN 'IN' THEN 'IND'
            WHEN 'US' THEN 'USA'
            WHEN 'CA' THEN 'CAN'
            WHEN 'PH' THEN 'PHL'
            ELSE input_country
        END AS country,
        IFF(REGEXP_LIKE(version_text, '[0-9]{1,38}'), TRY_TO_NUMBER(version_text), NULL) AS profile_version,
        CASE WHEN uses_us_dates AND REGEXP_LIKE(enrollment_text, '[0-9]{7,8}')
            THEN SKYPOINTS.STG.US_DATE(enrollment_text)
            ELSE SKYPOINTS.STG.ISO_OR_YMD(enrollment_text)
        END AS enrollment_date,
        CASE WHEN uses_us_dates AND REGEXP_LIKE(flight_text, '[0-9]{7,8}')
            THEN SKYPOINTS.STG.US_DATE(flight_text)
            ELSE SKYPOINTS.STG.ISO_OR_YMD(flight_text)
        END AS last_flight_date,
        CASE WHEN source_format = 'psv' AND REGEXP_LIKE(dob_text, '[0-9]{8}')
            THEN SKYPOINTS.STG.PIPE_DOB(dob_text)
            ELSE SKYPOINTS.STG.ISO_OR_YMD(dob_text)
        END AS dob
    FROM mapped
)
SELECT
    record_id, source_file, source_sheet, source_position, trusted_profile,
    member_id, member_name, country, profile_version, enrollment_date, last_flight_date,
    dob, tier_code, agent_name, state, post_code, is_active, member_type,
    CASE WHEN dob <= $as_of_date THEN
        YEAR($as_of_date) - YEAR(dob) - IFF(TO_CHAR($as_of_date, 'MMDD') < TO_CHAR(dob, 'MMDD'), 1, 0)
    END AS age,
    CASE WHEN last_flight_date <= $as_of_date THEN
        DATEDIFF('day', last_flight_date, $as_of_date) > 90
    END AS stale_member,
    $as_of_date,
    ARRAY_CONSTRUCT_COMPACT(
        IFF(member_name IS NULL, 'MISSING_MEMBER_NAME', NULL),
        IFF(LENGTH(member_name) > 255, 'MEMBER_NAME_TOO_LONG', NULL),
        IFF(member_id IS NULL, 'MISSING_MEMBER_ID', NULL),
        IFF(LENGTH(member_id) > 18, 'MEMBER_ID_TOO_LONG', NULL),
        IFF(enrollment_text IS NULL, 'MISSING_ENROLLMENT_DATE', NULL),
        IFF(enrollment_text IS NOT NULL AND enrollment_date IS NULL, 'INVALID_OR_AMBIGUOUS_ENROLLMENT_DATE', NULL),
        IFF(enrollment_date > $as_of_date, 'FUTURE_ENROLLMENT_DATE', NULL),
        IFF(country IS NULL OR country NOT IN ('AUS', 'IND', 'USA', 'CAN', 'PHL'), 'UNROUTABLE_COUNTRY', NULL),
        IFF(trusted_profile AND profile_version IS NULL, 'INVALID_PROFILE_VERSION', NULL),
        IFF(last_flight_date > $as_of_date, 'FUTURE_FLIGHT_DATE', NULL),
        IFF(dob > $as_of_date OR dob > enrollment_date, 'INVALID_DOB_CHRONOLOGY', NULL)
    ) AS errors,
    ARRAY_CONSTRUCT_COMPACT(
        IFF(NOT trusted_profile, 'UNVERIFIED_IDENTITY_OR_VERSION', NULL),
        IFF(dob_text IS NOT NULL AND dob IS NULL, 'INVALID_OR_AMBIGUOUS_DOB', NULL),
        IFF(flight_text IS NOT NULL AND last_flight_date IS NULL, 'INVALID_OR_AMBIGUOUS_FLIGHT_DATE', NULL),
        IFF(last_flight_date < enrollment_date, 'FLIGHT_BEFORE_ENROLLMENT', NULL),
        IFF(tier_code NOT IN ('GLD', 'SLV', 'PLT'), 'UNRECOGNIZED_TIER', NULL),
        IFF(member_type NOT IN ('I', 'C'), 'UNRECOGNIZED_MEMBER_TYPE', NULL)
    ) AS warnings
FROM typed;

CREATE OR REPLACE VIEW SKYPOINTS.STG.MEMBER_REJECTS AS
SELECT record_id, source_file, source_sheet, source_position, errors
FROM SKYPOINTS.STG.MEMBER_PROFILE
WHERE ARRAY_SIZE(errors) > 0;

CREATE OR REPLACE VIEW SKYPOINTS.STG.MEMBER_IDENTITY_WARNINGS AS
SELECT 'ID_WITH_MULTIPLE_NAMES' AS issue, member_id AS identity, COUNT(*) AS source_rows
FROM SKYPOINTS.STG.MEMBER_PROFILE
WHERE member_id IS NOT NULL
GROUP BY member_id
HAVING COUNT(DISTINCT UPPER(member_name)) > 1
UNION ALL
SELECT 'NAME_WITH_MULTIPLE_IDS', UPPER(member_name), COUNT(*)
FROM SKYPOINTS.STG.MEMBER_PROFILE
WHERE member_name IS NOT NULL
GROUP BY UPPER(member_name)
HAVING COUNT(DISTINCT member_id) > 1;
