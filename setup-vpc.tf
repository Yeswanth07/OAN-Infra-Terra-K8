resource "aws_vpc" "VPC" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  tags = {
    Name = "VPC: ${var.proj_name}-${var.aws_region}"
  }

}
