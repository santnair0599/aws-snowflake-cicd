#!/usr/bin/env bash
# destroy.sh <dev|test|prod> : removes one environment (lab clean-up)
set -euo pipefail
env=$1
cd "$(dirname "$0")/.."
init() {
  terraform -chdir="$1" init -input=false -reconfigure \
    -backend-config="bucket=$TF_STATE_BUCKET" -backend-config="key=$2/$env/terraform.tfstate" \
    -backend-config="region=$AWS_REGION" -backend-config="use_lockfile=true"
}
init aws aws
init snowflake/terraform snowflake
role=$(terraform -chdir=aws output -raw snowflake_role_arn)
bucket=$(terraform -chdir=aws output -raw curated_bucket)
terraform -chdir=snowflake/terraform destroy -input=false -auto-approve \
  -var "environment=$env" -var "aws_role_arn=$role" -var "curated_bucket=$bucket"
terraform -chdir=aws destroy -input=false -auto-approve -var "environment=$env" -var "region=$AWS_REGION"
