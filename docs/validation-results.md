# Snowflake validation results

- Loaded 9 raw member records from the three source workbooks.
- Verified that member P100 moved from AUS at version 10 to IND at version 12.
- Verified that the late AUS update at version 11 did not replace the current IND profile.
- Verified 3 redemption transactions, including 1 retained without a matching member profile.

## Final Snowflake validation

### 06_validate.sql — Integrity checks

All six integrity checks returned `0` violations.

| Reported outcome | Count |
|---|---:|
| Member rows with errors | 2 |
| Blocked profile versions | 0 |
| Redemptions with errors | 0 |
| Blocked redemptions | 0 |
| Redemptions without a current profile | 1 |

The two member errors came from invalid or ambiguous enrollment dates in the source workbooks. The unmatched redemption was retained for analysis.

### 07_demo_assertions.sql — Demo checks

Ran the assertions with expected country `IND` and profile version `12`.
All six assertions returned `TRUE`. Member `P100` stayed in India after the older Australian profile arrived.