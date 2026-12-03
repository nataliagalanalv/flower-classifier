resource "aws_ecr_repository" "app" {
  name                 = "flower-classifier"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  #checkov:skip=CKV_AWS_136:AES-256 encryption is enough for now; a customer-managed KMS key adds cost and key-policy maintenance.

}