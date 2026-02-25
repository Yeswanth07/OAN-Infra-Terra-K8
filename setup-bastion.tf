resource "aws_security_group" "bastion_sg" {
  name        = "${var.proj_name}-bastion-sg"
  description = "Security group for Bastion Host"
  vpc_id      = aws_vpc.VPC.id

  ingress {
    description = "Allow SSH from anywhere"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "SG: Bastion ${var.proj_name}"
  }
}

resource "aws_instance" "bastion" {
  ami           = data.aws_ami.ubuntu.id
  instance_type = "t2.micro"
  key_name      = var.key_pair_name

  # Deploy in the first public subnet
  subnet_id = aws_subnet.Terra-public-subnet[0].id

  vpc_security_group_ids = [aws_security_group.bastion_sg.id]

  associate_public_ip_address = true

  tags = {
    Name = "${var.proj_name} - Bastion"
    Role = "bastion"
  }
}
