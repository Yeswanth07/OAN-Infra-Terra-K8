resource "aws_security_group" "private_sg" {
  name        = "${var.proj_name}-private-sg"
  description = "Security group for private instances"
  vpc_id      = aws_vpc.VPC.id

  ingress {
    description = "Allow internal VPC traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description     = "Allow SSH from Bastion"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "SG: Private ${var.proj_name}"
  }
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_instance" "private_instances" {
  for_each = toset(var.ec2_roles)

  ami           = data.aws_ami.ubuntu.id
  instance_type = var.ec2_instance_types[each.key]
  key_name      = var.key_pair_name

  # Using existing IAM Role (Instance Profile) from the account
  iam_instance_profile = "EC2-ECR-Read-Role"

  # Deploy in the first private subnet
  subnet_id = aws_subnet.Terra-private-subnet[0].id

  vpc_security_group_ids = [aws_security_group.private_sg.id]

  # Assign Static Private IP
  private_ip = var.private_ips[each.key]

  user_data = templatefile("user_data.sh.tpl", {
    role           = each.key
    service_port   = var.service_ports[each.key]
    container_port = var.container_ports[each.key]
    ecr_image_uri  = lookup(var.ecr_image_uris, each.key, "")
    env_content    = lookup(var.service_env_files, each.key, "") != "" ? file("${path.module}/${var.service_env_files[each.key]}") : ""

    # Pass all IPs for service discovery
    private_ips = var.private_ips

    # AWS & ECR
    ecr_region       = var.ecr_region
    ecr_registry_url = var.ecr_registry_url

    # Credentials
    postgres_user                     = var.postgres_user
    postgres_password                 = var.postgres_password
    postgres_db                       = var.postgres_db
    opensearch_initial_admin_password = var.opensearch_initial_admin_password
    keycloak_admin                    = var.keycloak_admin
    keycloak_admin_password           = var.keycloak_admin_password
  })

  tags = {
    Name = "${var.proj_name} - ${title(each.key)}"
    Role = each.key
  }

  depends_on = [aws_route_table_association.private_subnet_association]
}

