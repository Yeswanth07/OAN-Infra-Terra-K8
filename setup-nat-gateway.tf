# Single EIP for the shared NAT Gateway
resource "aws_eip" "nat_gateway_eip" {
  domain = "vpc"
  tags = {
    Name = "EIP: For NAT Gateway"
  }
}

# Single shared NAT Gateway in the first public subnet (us-west-2a)
resource "aws_nat_gateway" "nat_gateway" {
  allocation_id = aws_eip.nat_gateway_eip.id
  subnet_id     = aws_subnet.Terra-public-subnet[0].id

  tags = {
    Name = "NAT GW: For ${var.proj_name}"
  }

  depends_on = [aws_internet_gateway.public_internet_gateway]
}

# Single route table shared by all private subnets
resource "aws_route_table" "private_route_table" {
  vpc_id = aws_vpc.VPC.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat_gateway.id
  }

  tags = {
    Name = "RT: Private Route Table"
  }
}

# Associate ALL private subnets with the single shared route table
resource "aws_route_table_association" "private_subnet_association" {
  count          = length(var.cidr_private_subnet)
  subnet_id      = aws_subnet.Terra-private-subnet[count.index].id
  route_table_id = aws_route_table.private_route_table.id
}
