#!/usr/bin/env bash
# deploy.sh <dev|test|prod> : AWS -> Snowflake -> ingest objects -> connect the two
set -euo pipefail
env=$1
cd "$(dirname "$0")/.."

init() { # $1 = folder, $2 = state prefix
  terraform -chdir="$1" init -input=false -reconfigure \
    -backend-config="bucket=$TF_STATE_BUCKET" -backend-config="key=$2/$env/terraform.tfstate" \
    -backend-config="region=$AWS_REGION" -backend-config="use_lockfile=true"
}
out() { terraform -chdir="$1" output -json | jq -r ".$2.value // \"\""; }

apply_aws() {
  terraform -chdir=aws plan -input=false -out=tfplan \
    -var "environment=$env" -var "region=$AWS_REGION" \
    -var "snowflake_iam_user_arn=$(out snowflake/terraform iam_user_arn)" \
    -var "snowflake_external_id=$(out snowflake/terraform external_id)" \
    -var "pipe_queue_arn=$(python scripts/ingest_sql.py queue "$env")"
  terraform -chdir=aws apply -input=false tfplan
}

init aws aws
init snowflake/terraform snowflake

echo "::group::1. AWS resources"
apply_aws
echo "::endgroup::"

echo "::group::2. Snowflake platform"
terraform -chdir=snowflake/terraform plan -input=false -out=tfplan \
  -var "environment=$env" \
  -var "aws_role_arn=$(out aws snowflake_role_arn)" \
  -var "curated_bucket=$(out aws curated_bucket)"
terraform -chdir=snowflake/terraform apply -input=false tfplan
echo "::endgroup::"

echo "::group::3. Snowflake table, stage and pipe"
python scripts/ingest_sql.py apply "$env" "$(out aws curated_bucket)"
echo "::endgroup::"

echo "::group::4. Connect S3 and Snowflake (trust policy and event notification)"
apply_aws
sleep 20 # IAM changes take a few seconds to take effect
echo "::endgroup::"

echo "LANDING_BUCKET=$(out aws landing_bucket)" >> "${GITHUB_ENV:-/dev/null}"
echo "CURATED_BUCKET=$(out aws curated_bucket)" >> "${GITHUB_ENV:-/dev/null}"
