# Run once from a laptop with admin credentials: state bucket and the roles GitHub assumes.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region = var.region
  default_tags { tags = { project = "orders-cicd", managed_by = "terraform" } }
}

variable "region" { type = string }
variable "github_subjects" {
  type        = list(string)
  description = "Repository part of the OIDC subject, both formats GitHub uses"
}
variable "create_oidc_provider" { type = bool }

data "aws_caller_identity" "current" {}

locals {
  account = data.aws_caller_identity.current.account_id
  envs    = toset(["dev", "test", "prod"])
  oidc    = "arn:aws:iam::${local.account}:oidc-provider/token.actions.githubusercontent.com"
}

resource "aws_s3_bucket" "state" {
  bucket        = "tfstate-orders-cicd-${local.account}"
  force_destroy = true # lab only
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# Upper limit for every role the pipeline creates
resource "aws_iam_policy" "boundary" {
  for_each = local.envs
  name     = "orders-${each.key}-boundary"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:ListBucket", "s3:GetBucketLocation"], Resource = "arn:aws:s3:::orders-${each.key}-*" },
      { Effect = "Allow", Action = ["glue:StartJobRun", "glue:GetJobRun", "glue:GetJobRuns", "glue:BatchStopJobRun"], Resource = "arn:aws:glue:${var.region}:${local.account}:job/orders-${each.key}-*" },
      { Effect = "Allow", Action = "states:StartExecution", Resource = "arn:aws:states:${var.region}:${local.account}:stateMachine:orders-${each.key}-*" },
      { Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"], Resource = "*" }
    ]
  })
}

resource "aws_iam_role" "deploy" {
  for_each = local.envs
  name     = "gh-orders-${each.key}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = local.oidc }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = [for s in var.github_subjects : "${s}:environment:${each.key}"]
        }
      }
    }]
  })
  depends_on = [aws_iam_openid_connect_provider.github]
}

resource "aws_iam_role_policy" "deploy" {
  for_each = local.envs
  name     = "deploy"
  role     = aws_iam_role.deploy[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "s3:ListBucket", Resource = aws_s3_bucket.state.arn },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"], Resource = ["${aws_s3_bucket.state.arn}/aws/${each.key}/*", "${aws_s3_bucket.state.arn}/snowflake/${each.key}/*"] },
      { Effect = "Allow", Action = "s3:*", Resource = ["arn:aws:s3:::orders-${each.key}-*", "arn:aws:s3:::orders-${each.key}-*/*"] },
      { Effect = "Allow", Action = "glue:*", Resource = "arn:aws:glue:${var.region}:${local.account}:job/orders-${each.key}-*" },
      { Effect = "Allow", Action = "states:*", Resource = "arn:aws:states:${var.region}:${local.account}:*:orders-${each.key}-*" },
      { Effect = "Allow", Action = "states:ValidateStateMachineDefinition", Resource = "*" },
      { Effect = "Allow", Action = "events:*", Resource = "arn:aws:events:${var.region}:${local.account}:rule/orders-${each.key}-*" },
      { Effect = "Allow", Action = ["iam:GetRole", "iam:ListRolePolicies", "iam:GetRolePolicy", "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole", "iam:DeleteRole", "iam:DeleteRolePolicy", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole"], Resource = "arn:aws:iam::${local.account}:role/orders-${each.key}-*" },
      {
        Effect    = "Allow"
        Action    = ["iam:CreateRole", "iam:PutRolePolicy"]
        Resource  = "arn:aws:iam::${local.account}:role/orders-${each.key}-*"
        Condition = { StringEquals = { "iam:PermissionsBoundary" = aws_iam_policy.boundary[each.key].arn } }
      },
      {
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = "arn:aws:iam::${local.account}:role/orders-${each.key}-*"
        Condition = { StringEquals = { "iam:PassedToService" = ["glue.amazonaws.com", "states.amazonaws.com", "events.amazonaws.com"] } }
      }
    ]
  })
}

output "state_bucket" { value = aws_s3_bucket.state.bucket }
output "role_arns" { value = { for k, r in aws_iam_role.deploy : k => r.arn } }
