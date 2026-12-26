# The connection to Snowflake: a read-only role, and the event that wakes Snowpipe.
resource "aws_iam_role" "snowflake" {
  name                 = "${local.prefix}-snowflake-read"
  permissions_boundary = local.boundary
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = var.snowflake_iam_user_arn != "" ? var.snowflake_iam_user_arn : "arn:aws:iam::${local.account}:root" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "sts:ExternalId" = var.snowflake_external_id != "" ? var.snowflake_external_id : "not-connected-yet" } }
    }]
  })
}

resource "aws_iam_role_policy" "snowflake" {
  name = "read-curated"
  role = aws_iam_role.snowflake.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = "${aws_s3_bucket.this["curated"].arn}/orders/*" },
      { Effect = "Allow", Action = ["s3:ListBucket", "s3:GetBucketLocation"], Resource = aws_s3_bucket.this["curated"].arn }
    ]
  })
}

resource "aws_s3_bucket_notification" "curated" {
  count  = var.pipe_queue_arn != "" ? 1 : 0
  bucket = aws_s3_bucket.this["curated"].id
  queue {
    queue_arn     = var.pipe_queue_arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "orders/"
  }
}

output "landing_bucket" { value = aws_s3_bucket.this["landing"].id }
output "curated_bucket" { value = aws_s3_bucket.this["curated"].id }
output "snowflake_role_arn" { value = aws_iam_role.snowflake.arn }
