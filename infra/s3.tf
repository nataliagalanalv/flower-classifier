resource "aws_s3_bucket" "model" {
  bucket = "flower-classifier-model-resnet18"

  #checkov:skip=CKV_AWS_145:SSE-S3 (AES-256) is enough for now; a customer-managed KMS key adds cost and key-policy maintenance.
  #checkov:skip=CKV_AWS_18:Single non-personal artifact read once at startup; a log bucket adds cost. Revisit with monitoring.
  #checkov:skip=CKV_AWS_144:Local backup of the model exists; replication adds a second bucket and cost.
  #checkov:skip=CKV2_AWS_62:Nothing consumes bucket events.

}

resource "aws_s3_bucket_public_access_block" "model" {
  bucket = aws_s3_bucket.model.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "model" {
  bucket = aws_s3_bucket.model.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "model" {
  bucket = aws_s3_bucket.model.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "model" {
  bucket = aws_s3_bucket.model.id

  # Versioning must be enabled before noncurrent-version rules are created.
  depends_on = [aws_s3_bucket_versioning.model]

  rule {
    id     = "expire-old-model-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 90
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}