resource "aws_internet_gateway" "public_internet_gateway" {
  vpc_id = aws_vpc.VPC.id
  tags = {
    Name = "IGW: For ${var.proj_name} ${var.aws_region} Project"
  }
}

resource "aws_route_table" "public_route_table" {
  vpc_id = aws_vpc.VPC.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.public_internet_gateway.id
  }

  tags = {
    Name = "RT: Public Route Table"
  }
}

resource "aws_route_table_association" "public_subnet_association" {
  count          = length(var.cidr_public_subnet)
  subnet_id      = aws_subnet.Terra-public-subnet[count.index].id
  route_table_id = aws_route_table.public_route_table.id
}

