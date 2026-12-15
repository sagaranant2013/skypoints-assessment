# SkyPoints loyalty data pipeline

Use local Python for file adaptation and Snowflake SQL for typed staging, quality checks, member routing, and redemption processing. The public fixtures contain invented data.

## 1. Land the source records

Open this folder in VS Code and run these commands in its PowerShell terminal.

```powershell
py -3 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
New-Item -ItemType Directory -Force private\input
```

Put the three supplied workbooks in `private/input/` and run:

```powershell
.\.venv\Scripts\python.exe prepare_landing.py --input-dir private/input --output-dir output/workbooks
```

On macOS or Linux, use `python3 -m venv .venv`, `mkdir -p private/input`, and use `.venv/bin/python`. The converter writes one newline-delimited JSON file per workbook. It preserves source values with the file, sheet, row position, and a stable row ID. Original files and generated outputs are ignored by Git.

1. Open [Snowsight](https://app.snowflake.com/) and create a SQL worksheet or SQL workspace file. Use a role with access to create a database and warehouse, such as SYSADMIN if granted.
2. Run `sql/01_setup.sql`. It creates an extra-small warehouse that auto-suspends after 60 seconds, the database and schemas, a JSON format, a stage, and the raw table. Warehouse usage is charged to your account.
3. In Snowsight, choose **Ingestion → Add Data → Load files into a Stage**. Select database `SKYPOINTS`, schema `RAW`, and stage `INBOUND`. Upload the generated files from `output/workbooks/` to the stage root. You can also navigate to the named stage and upload through its details page.
4. Run `sql/02_load_raw.sql`. `COPY INTO` loads the stage files into `SKYPOINTS.RAW.RAW_EVENTS`. Inspect the COPY result and the grouped counts. Expect three rows per workbook and nine in total. Rerunning should leave the deduplicated raw view with the same count.

## 2. Type and validate profiles

Run `sql/03_stage_profiles.sql`. Use the same explicit business date when replaying a run. The demo date is May 1, 2024. Age uses completed years and treats March 1 as the birthday transition for a February 29 DOB in a non-leap year. Unknown DOB or flight date produces an unknown age or stale flag. Staleness changes at 91 days.

Query `SKYPOINTS.STG.MEMBER_REJECTS` for blocking field errors and `SKYPOINTS.STG.MEMBER_IDENTITY_WARNINGS` for key issues. The original workbook profiles have unverified IDs and versions, so the publisher holds them. See the [source contract](docs/source-contract.md).

## 3. Publish the latest profiles

Run all of `sql/04_publish_members.sql` in one Snowflake session. It selects the newest verified version globally, collapses repeats, and holds conflicting or invalid newest versions. It retains an existing current row for a held version. The global current table and physical country tables are updated in one transaction. Use one active writer. Source omissions do not delete profiles.

## 4. Flatten redemptions

Run `sql/05_redemptions.sql` to flatten each array and merge on normalized partner and transaction ID. The latest feed date orders updates. Same-date conflicts are held. Verify that this key scope and ordering match the partner contract before production.

The left join in `REDEMPTION_WITH_CURRENT_MEMBER` shows the current member and country, and keeps unmatched facts. For country at transaction time, join transaction date to a member history with effective start and end dates.

## 5. Reproduce the demo

Create the uploads with the commands below. In PowerShell, use the virtual environment Python path shown in Step 1 if needed.

```bash
python prepare_landing.py --input-dir fixtures/initial --output-dir output/initial --trusted-profile-file profiles_initial.csv
python prepare_landing.py --input-dir fixtures/move --output-dir output/move --trusted-profile-file profiles_move.csv
python prepare_landing.py --input-dir fixtures/late --output-dir output/late --trusted-profile-file profiles_late.csv
```

1. Upload `output/initial/` files to the stage root and run SQL files 02 through 07. Every assertion in file 07 should return true. Member P100 is in AUS at version 10. Two redemptions match P100 and one unmatched redemption remains queryable.
2. Upload `output/move/` files and rerun 02 through 07. Change file 07's expected country and version to IND and 12. P100 now appears once in IND and zero times in AUS. The joined redemptions show the current country as IND.
3. Upload `output/late/` files and rerun with the same expectations. Version 11 has a later flight date and arrives late. P100 stays in IND at version 12. A rerun should give the same result.
4. Review `06_validate.sql`. Target uniqueness and reconciliation should have zero violations. Rejections, identity warnings, and redemption orphans are separate reported outcomes.

## Production scale

The demo rebuilds typed staging from raw history. At billion-row daily volumes, bulk-load parallel compressed chunks from cloud object storage, checkpoint upstream delivery IDs, and transform new deliveries and affected keys only. Keep the latest published source version per key, serialize overlapping publishers, and commit the removal and insertion together. Track run throughput, cost, file count, source lag, reject counts, unmatched counts, and reconciliation. Recompute age and staleness for date-driven changes, or calculate them as of query time. Measure those SLOs with a workload representative of the real file sizes, skew, correction rate, and daily processing window.

See [AI usage](docs/ai-usage.md) for the development record.
