provider "aws" {
  region = "eu-south-2"

  default_tags {
    tags = {
      Project   = "flower-classifier"
      ManagedBy = "terraform"
    }
  }
}