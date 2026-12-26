# Landing file -> EventBridge -> Step Functions -> Glue -> curated bucket
resource "aws_iam_role" "glue" {
  name                 = "${local.prefix}-glue"
  permissions_boundary = local.boundary
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "glue.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "glue" {
  name = "data"
  role = aws_iam_role.glue.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "s3:GetObject", Resource = ["${aws_s3_bucket.this["landing"].arn}/*", "${aws_s3_bucket.this["curated"].arn}/code/*"] },
      { Effect = "Allow", Action = "s3:PutObject", Resource = ["${aws_s3_bucket.this["curated"].arn}/orders/*", "${aws_s3_bucket.this["curated"].arn}/rejected/*"] },
      { Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws-glue/*" }
    ]
  })
}

resource "aws_glue_job" "transform" {
  name         = "${local.prefix}-transform"
  role_arn     = aws_iam_role.glue.arn
  max_capacity = 0.0625 # smallest Python shell size
  timeout      = 10
  command {
    name            = "pythonshell"
    python_version  = "3.9"
    script_location = "s3://${aws_s3_bucket.this["curated"].id}/${aws_s3_object.script.key}"
  }
  execution_property { max_concurrent_runs = 3 }
}

resource "aws_iam_role" "states" {
  name                 = "${local.prefix}-states"
  permissions_boundary = local.boundary
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "states.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "states" {
  name = "run-glue"
  role = aws_iam_role.states.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["glue:StartJobRun", "glue:GetJobRun", "glue:GetJobRuns", "glue:BatchStopJobRun"], Resource = aws_glue_job.transform.arn }]
  })
}

resource "aws_sfn_state_machine" "ingest" {
  name     = "${local.prefix}-ingest"
  role_arn = aws_iam_role.states.arn
  definition = jsonencode({
    StartAt = "Transform"
    States = {
      Transform = {
        Type     = "Task"
        Resource = "arn:aws:states:::glue:startJobRun.sync"
        Parameters = {
          JobName = aws_glue_job.transform.name
          Arguments = {
            "--BUCKET.$"       = "$.detail.bucket.name"
            "--KEY.$"          = "$.detail.object.key"
            "--CURATED_BUCKET" = aws_s3_bucket.this["curated"].id
          }
        }
        Retry = [{ ErrorEquals = ["Glue.ConcurrentRunsExceededException"], IntervalSeconds = 30, MaxAttempts = 3, BackoffRate = 2 }]
        End   = true
      }
    }
  })
  depends_on = [aws_iam_role_policy.states]
}

resource "aws_s3_bucket_notification" "landing" {
  bucket      = aws_s3_bucket.this["landing"].id
  eventbridge = true
}

resource "aws_cloudwatch_event_rule" "landing" {
  name = "${local.prefix}-new-file"
  event_pattern = jsonencode({
    source      = ["aws.s3"]
    detail-type = ["Object Created"]
    detail      = { bucket = { name = [aws_s3_bucket.this["landing"].id] }, object = { key = [{ prefix = "incoming/" }] } }
  })
}

resource "aws_iam_role" "events" {
  name                 = "${local.prefix}-events"
  permissions_boundary = local.boundary
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "events.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "events" {
  name = "start"
  role = aws_iam_role.events.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "states:StartExecution", Resource = aws_sfn_state_machine.ingest.arn }]
  })
}

resource "aws_cloudwatch_event_target" "ingest" {
  rule     = aws_cloudwatch_event_rule.landing.name
  arn      = aws_sfn_state_machine.ingest.arn
  role_arn = aws_iam_role.events.arn
}
