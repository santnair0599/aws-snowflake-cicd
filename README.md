# orders pipeline: AWS + Snowflake with CI/CD

S3 landing -> EventBridge -> Step Functions -> Glue (validate) -> S3 curated -> Snowpipe -> RAW -> dbt views.
Terraform builds both platforms; GitHub Actions releases dev -> test -> prod with approvals.
A learning project: all environments share one AWS account and one Snowflake account.
