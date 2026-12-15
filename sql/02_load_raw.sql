USE WAREHOUSE SKYPOINTS_WH;

LIST @SKYPOINTS.RAW.INBOUND;

COPY INTO SKYPOINTS.RAW.RAW_EVENTS (envelope, staged_file, staged_row_number)
FROM (
    SELECT $1, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER
    FROM @SKYPOINTS.RAW.INBOUND
)
ON_ERROR = ABORT_STATEMENT;

SELECT source_file, source_country, record_type, COUNT(*) AS landed_records
FROM SKYPOINTS.RAW.EVENTS
GROUP BY source_file, source_country, record_type
ORDER BY source_file;

SELECT source_file, source_sheet, source_position, payload
FROM SKYPOINTS.RAW.EVENTS
WHERE record_type = 'member_profile'
ORDER BY source_file, source_sheet, source_position
LIMIT 20;
