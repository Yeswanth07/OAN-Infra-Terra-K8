resource "aws_subnet" "Terra-public-subnet" {
  count             = length(var.cidr_public_subnet)
  vpc_id            = aws_vpc.VPC.id
  cidr_block        = element(var.cidr_public_subnet, count.index)
  availability_zone = element(var.us_availability_zone, count.index)
  tags = {
    Name = "Subnet-public: public subnet ${count.index + 1}"

  }
}


resource "aws_subnet" "Terra-private-subnet" {
  count             = length(var.cidr_private_subnet)
  vpc_id            = aws_vpc.VPC.id
  cidr_block        = element(var.cidr_private_subnet, count.index)
  availability_zone = element(var.us_availability_zone, count.index)
  tags = {
    Name = "Subnet-private: private subnet ${count.index + 1}"

  }
}
