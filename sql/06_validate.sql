-- Every row should show zero violations on a clean, successfully published run.
SELECT 'DUPLICATE_CURRENT_MEMBER' AS assertion, COUNT(*) AS violations FROM (
    SELECT member_id FROM SKYPOINTS.CURATED.MEMBER_CURRENT GROUP BY member_id HAVING COUNT(*) > 1
)
UNION ALL
SELECT 'DUPLICATE_ACROSS_COUNTRY_TABLES', COUNT(*) FROM (
    SELECT member_id FROM SKYPOINTS.CURATED.ALL_COUNTRY_MEMBERS GROUP BY member_id HAVING COUNT(*) > 1
)
UNION ALL
SELECT 'CURRENT_AND_COUNTRY_TARGETS_DISAGREE', COUNT(*) FROM (
    SELECT c.member_id
    FROM SKYPOINTS.CURATED.MEMBER_CURRENT AS c
    FULL OUTER JOIN SKYPOINTS.CURATED.ALL_COUNTRY_MEMBERS AS r ON c.member_id = r.member_id
    WHERE c.member_id IS NULL OR r.member_id IS NULL OR c.country <> r.target_country
       OR r.country <> r.target_country OR c.profile_hash <> r.profile_hash
       OR c.profile_version <> r.profile_version OR c.record_id <> r.record_id
       OR c.as_of_date <> r.as_of_date OR c.age IS DISTINCT FROM r.age
       OR c.stale_member IS DISTINCT FROM r.stale_member
)
UNION ALL
SELECT 'PROFILE_LANDING_TO_STAGE_COUNT', ABS(
    (SELECT COUNT(*) FROM SKYPOINTS.RAW.EVENTS WHERE record_type = 'member_profile' AND contract_version = 1)
    - (SELECT COUNT(*) FROM SKYPOINTS.STG.MEMBER_PROFILE)
)
UNION ALL
SELECT 'DUPLICATE_REDEMPTION', COUNT(*) FROM (
    SELECT partner, txn_id FROM SKYPOINTS.CURATED.FACT_REDEMPTION
    GROUP BY partner, txn_id HAVING COUNT(*) > 1
)
UNION ALL
SELECT 'REDEMPTION_JOIN_CHANGED_FACT_COUNT', ABS(
    (SELECT COUNT(*) FROM SKYPOINTS.CURATED.FACT_REDEMPTION)
    - (SELECT COUNT(*) FROM SKYPOINTS.CURATED.REDEMPTION_WITH_CURRENT_MEMBER)
);

-- Rejections and unmatched facts are recorded outcomes. Inspect their counts by reason.
SELECT 'members_with_errors' AS outcome, COUNT(*) AS records FROM SKYPOINTS.STG.MEMBER_REJECTS
UNION ALL
SELECT 'blocked_profile_versions', COUNT(*) FROM SKYPOINTS.STG.BLOCKED_PROFILE_VERSIONS
UNION ALL
SELECT 'redemptions_with_errors', COUNT(*) FROM SKYPOINTS.STG.REDEMPTION_REJECTS
UNION ALL
SELECT 'blocked_redemptions', COUNT(*) FROM SKYPOINTS.STG.BLOCKED_REDEMPTIONS
UNION ALL
SELECT 'redemptions_without_a_current_profile', COUNT(*)
FROM SKYPOINTS.CURATED.REDEMPTION_WITH_CURRENT_MEMBER WHERE NOT profile_matched;

SELECT * FROM SKYPOINTS.STG.MEMBER_IDENTITY_WARNINGS ORDER BY issue, identity;
