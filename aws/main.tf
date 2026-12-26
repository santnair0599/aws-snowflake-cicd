terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  backend "s3" {} # values passed by scripts/deploy.sh
}

provider "aws" {
  region = var.region
  default_tags { tags = { project = "orders-cicd", environment = var.environment, managed_by = "terraform" } }
}

variable "region" { type = string }
variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be dev, test or prod."
  }
}
# The next three come from Snowflake. They are empty on the very first deployment.
variable "snowflake_iam_user_arn" {
  type    = string
  default = ""
}
variable "snowflake_external_id" {
  type      = string
  sensitive = true # keeps it out of the public run logs
  default   = ""
}
variable "pipe_queue_arn" {
  type    = string
  default = ""
}

data "aws_caller_identity" "current" {}

locals {
  account  = data.aws_caller_identity.current.account_id
  prefix   = "orders-${var.environment}"
  boundary = "arn:aws:iam::${local.account}:policy/${local.prefix}-boundary"
  buckets  = toset(["landing", "curated"])
}

resource "aws_s3_bucket" "this" {
  for_each      = local.buckets
  bucket        = "${local.prefix}-${each.key}-${local.account}"
  force_destroy = true # lab only; remove for real data
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each                = aws_s3_bucket.this
  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "script" {
  bucket      = aws_s3_bucket.this["curated"].id
  key         = "code/transform.py"
  source      = "${path.module}/../glue/transform.py"
  source_hash = filemd5("${path.module}/../glue/transform.py")
}
