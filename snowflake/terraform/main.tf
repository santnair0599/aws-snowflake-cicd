terraform {
  required_version = ">= 1.11"
  required_providers {
    snowflake = { source = "snowflakedb/snowflake", version = "~> 2.0" }
  }
  backend "s3" {} # values passed by scripts/deploy.sh
}

# Account, user and key come from SNOWFLAKE_* environment variables.
provider "snowflake" {
  alias                    = "sysadmin"
  role                     = "SYSADMIN"
  preview_features_enabled = ["snowflake_storage_integration_aws_resource"]
}

provider "snowflake" {
  alias = "securityadmin"
  role  = "SECURITYADMIN"
}

variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be dev, test or prod."
  }
}
variable "aws_role_arn" { type = string }
variable "curated_bucket" { type = string }

locals {
  env = upper(var.environment)
}

resource "snowflake_warehouse" "this" {
  provider            = snowflake.sysadmin
  name                = "${local.env}_ORDERS_WH"
  warehouse_size      = "XSMALL"
  auto_suspend        = 60
  auto_resume         = "true"
  initially_suspended = true
}

resource "snowflake_database" "this" {
  provider = snowflake.sysadmin
  name     = "${local.env}_ORDERS"
}

resource "snowflake_schema" "this" {
  provider = snowflake.sysadmin
  for_each = toset(["RAW", "STAGING", "MARTS"])
  database = snowflake_database.this.name
  name     = each.key
}

# Lets Snowflake read the curated S3 prefix through an IAM role, with no AWS keys.
resource "snowflake_storage_integration_aws" "s3" {
  provider                  = snowflake.sysadmin
  name                      = "${local.env}_S3_INT"
  enabled                   = true
  storage_provider          = "S3"
  storage_aws_role_arn      = var.aws_role_arn
  storage_allowed_locations = ["s3://${var.curated_bucket}/orders/"]
}

resource "snowflake_account_role" "analyst" {
  provider = snowflake.securityadmin
  name     = "${local.env}_ORDERS_ANALYST"
}

resource "snowflake_grant_account_role" "analyst_to_sysadmin" {
  provider         = snowflake.securityadmin
  role_name        = snowflake_account_role.analyst.name
  parent_role_name = "SYSADMIN"
}

resource "snowflake_grant_privileges_to_account_role" "warehouse" {
  provider          = snowflake.securityadmin
  account_role_name = snowflake_account_role.analyst.name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.this.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "database" {
  provider          = snowflake.securityadmin
  account_role_name = snowflake_account_role.analyst.name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.this.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "schema" {
  provider          = snowflake.securityadmin
  for_each          = toset(["STAGING", "MARTS"])
  account_role_name = snowflake_account_role.analyst.name
  privileges        = ["USAGE"]
  on_schema {
    schema_name = snowflake_schema.this[each.key].fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "future_views" {
  provider          = snowflake.securityadmin
  for_each          = toset(["STAGING", "MARTS"])
  account_role_name = snowflake_account_role.analyst.name
  privileges        = ["SELECT"]
  on_schema_object {
    future {
      object_type_plural = "VIEWS"
      in_schema          = snowflake_schema.this[each.key].fully_qualified_name
    }
  }
}

output "iam_user_arn" {
  value     = snowflake_storage_integration_aws.s3.describe_output[0].iam_user_arn
  sensitive = true
}
output "external_id" {
  value     = snowflake_storage_integration_aws.s3.describe_output[0].external_id
  sensitive = true
}
