-- Run in a Snowsight SQL worksheet using a role that can create these objects.
-- The warehouse starts suspended and resumes when you run a query that needs it.
CREATE WAREHOUSE IF NOT EXISTS SKYPOINTS_WH
    WAREHOUSE_SIZE = 'XSMALL'
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

CREATE DATABASE IF NOT EXISTS SKYPOINTS;
CREATE SCHEMA IF NOT EXISTS SKYPOINTS.RAW;
CREATE SCHEMA IF NOT EXISTS SKYPOINTS.STG;
CREATE SCHEMA IF NOT EXISTS SKYPOINTS.CURATED;

CREATE FILE FORMAT IF NOT EXISTS SKYPOINTS.RAW.NDJSON_FORMAT TYPE = JSON;
CREATE STAGE IF NOT EXISTS SKYPOINTS.RAW.INBOUND
    FILE_FORMAT = SKYPOINTS.RAW.NDJSON_FORMAT;

CREATE TABLE IF NOT EXISTS SKYPOINTS.RAW.RAW_EVENTS (
    envelope VARIANT NOT NULL,
    staged_file VARCHAR NOT NULL,
    staged_row_number NUMBER NOT NULL,
    loaded_at TIMESTAMP_LTZ NOT NULL DEFAULT CURRENT_TIMESTAMP()
);

-- Stable record IDs protect downstream consumers even if a staged file is renamed
-- or deliberately reloaded after Snowflake's load history expires.
CREATE OR REPLACE VIEW SKYPOINTS.RAW.EVENTS AS
SELECT
    envelope:record_id::VARCHAR AS record_id,
    envelope:record_type::VARCHAR AS record_type,
    envelope:contract_version::NUMBER AS contract_version,
    envelope:source_file::VARCHAR AS source_file,
    envelope:source_sha256::VARCHAR AS source_sha256,
    envelope:source_format::VARCHAR AS source_format,
    IFF(IS_NULL_VALUE(envelope:source_sheet), NULL, envelope:source_sheet::VARCHAR) AS source_sheet,
    envelope:source_position::NUMBER AS source_position,
    IFF(IS_NULL_VALUE(envelope:source_country), NULL, envelope:source_country::VARCHAR) AS source_country,
    envelope:trusted_profile::BOOLEAN AS trusted_profile,
    envelope:payload AS payload,
    staged_file,
    staged_row_number,
    loaded_at
FROM SKYPOINTS.RAW.RAW_EVENTS
WHERE envelope:record_id IS NOT NULL AND NOT IS_NULL_VALUE(envelope:record_id)
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY envelope:record_id::VARCHAR
    ORDER BY loaded_at, staged_file, staged_row_number
) = 1;
