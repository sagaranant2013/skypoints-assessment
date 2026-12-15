# AI usage

I used ChatGPT to profile the supplied workbooks and draft the initial Python loader, Snowflake SQL, tests, and demo fixtures.

I ran the pipeline end to end in Snowflake and checked the results at each stage. In the country-move demo, I verified that member P100 moved from Australia to India and stayed there when an older Australian profile arrived later. I also checked that the redemption join preserved a transaction with no matching member profile. The final results are recorded in [validation-results.md](validation-results.md).
