# SkyPoints source contract

The daily profile feed and daily redemption feed arrive independently. Landing preserves source values and their location. Country publishing uses profile identity and version supplied by an authoritative upstream producer.

| Source | Observed format | Handling |
|---|---|---|
| AUS workbook | Native Excel dates, the literal `NULL` for one DOB, and one invalid mandatory enrollment date | Keep all three rows in landing. Serialize native dates as ISO text. Preserve the two source strings for quality checks. |
| IND workbook | Native Excel dates and `Individual or Corporate` | Keep the extra attribute as `member_type` downstream. |
| USA workbook | Numeric dates and no DOB column | Keep integers as provided. For seven-digit dates consider both missing-zero positions. Reject ambiguous mandatory dates. Missing DOB becomes a null age. |
| PDF pipe layout | Header and detail records marked `H` and `D`. Postal code appears in the dictionary and may be absent in the actual header. | Use header names. Accept a leading pipe. A positional shape error aborts export for that file. |
| Verified profile CSV | `member_id`, `member_name`, `country`, `enrollment_date`, `profile_version`; optional `last_flight_date`, `dob`, `tier_code`, `agent_name`, `state`, `post_code`, `is_active`, `member_type` | ISO dates. Global IDs are strings. An integer, nonnegative source profile version increases for changes to the same member, even across countries. A trusted feed is an explicit operator configuration. |
| Redemption input | JSON object per envelope, JSON array of envelopes, or newline-delimited JSON; each envelope contains `member_id`, `feed_date` and `redemptions` | Preserve the object and flatten in SQL. The demo assumes transaction IDs are scoped to a partner and feeds are dated in `YYYYMMDD`. |

The three supplied workbooks have nine records. Every ID appears in all three workbooks with different names and the workbooks contain no authoritative profile update version. The country hint comes from the file name. No supplied workbook is marked trusted for publication. The sample's redemption member ID has no match in the supplied workbooks. Public fixtures use invented data.

The PDF marks member name as a key and uses member ID in the redemption feed. Report names shared by different IDs and IDs shared by different names as diagnostic checks. For verified feeds, a member ID is the current-profile key and a name correction may occur at a higher version. Resolve local source IDs through a verified crosswalk upstream.

Landing uses file name, content SHA-256, source sheet and source row as provenance. The record ID is stable across repeated exports with the same settings. This demo treats a byte-identical delivery with the same name and settings as a retry. Production should also carry the upstream delivery ID and schema version so identical files can represent separate logical deliveries.
