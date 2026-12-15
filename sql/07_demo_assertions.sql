-- Run independently after loading the initial fixtures.
-- After uploading the move and late fixtures, set these to IND and 12.
SET expected_country = 'AUS';
SET expected_version = 10;

WITH demo_results AS (
    SELECT 'PROFILE_AND_ROUTE' AS assertion,
        COUNT(*) = 1 AND COUNT_IF(
            target_country = $expected_country AND profile_version = $expected_version
            AND age = 33 AND stale_member = ($expected_country = 'IND')
        ) = 1 AS passed
    FROM SKYPOINTS.CURATED.ALL_COUNTRY_MEMBERS WHERE member_id = 'P100'
    UNION ALL
    SELECT '91_DAYS_AND_UNKNOWN_DOB', COUNT(*) = 1 AND COUNT_IF(stale_member AND age IS NULL) = 1
    FROM SKYPOINTS.CURATED.MEMBER_CURRENT WHERE member_id = 'P200'
    UNION ALL
    SELECT 'UNKNOWN_LAST_FLIGHT', COUNT(*) = 1 AND COUNT_IF(stale_member IS NULL) = 1
    FROM SKYPOINTS.CURATED.MEMBER_CURRENT WHERE member_id = 'P300'
    UNION ALL
    SELECT 'TWO_MATCHED_REDEMPTIONS',
        COUNT(*) = 2 AND COUNT_IF(profile_matched AND current_country = $expected_country) = 2
    FROM SKYPOINTS.CURATED.REDEMPTION_WITH_CURRENT_MEMBER WHERE member_id = 'P100'
    UNION ALL
    SELECT 'UNMATCHED_REDEMPTION_PRESERVED', COUNT(*) = 1 AND COUNT_IF(NOT profile_matched) = 1
    FROM SKYPOINTS.CURATED.REDEMPTION_WITH_CURRENT_MEMBER WHERE member_id = 'P999'
    UNION ALL
    SELECT 'EMPTY_ENVELOPE_HAS_NO_FACT', COUNT(*) = 0
    FROM SKYPOINTS.CURATED.FACT_REDEMPTION WHERE member_id = 'P200'
)
SELECT assertion, COALESCE(passed, FALSE) AS passed
FROM demo_results;
