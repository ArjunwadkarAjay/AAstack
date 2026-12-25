# Root module: a bucket and a network.
variable "region" {
  default = "eu-west-1"
}

locals {
  name = "shop"
}

provider "aws" {
  region = var.region
}

module "vpc" {
  source = "./modules/vpc"
  cidr   = "10.0.0.0/16"
}

module "db" {
  source  = "terraform-aws-modules/rds/aws"
  version = "6.0.0"
}

resource "aws_s3_bucket" "logs" {
  bucket = "${local.name}-logs"
}

output "bucket" {
  value = aws_s3_bucket.logs.id
}
