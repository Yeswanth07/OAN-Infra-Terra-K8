# ==================================
# Nginx Security Group
# ==================================

resource "aws_security_group" "nginx_sg" {
  name        = "${var.proj_name}-nginx-sg"
  description = "Security group for Nginx reverse proxy"
  vpc_id      = aws_vpc.VPC.id

  # Allow HTTP from anywhere
  ingress {
    description = "HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Allow SSH (for management)
  ingress {
    description = "SSH access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] # Restrict this in production!
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "SG: Nginx ${var.proj_name}"
  }
}

# ==================================
# Data source: Get EKS node group instances
# After EKS node group is created, we look up the private IP
# of the single worker node to use as upstream for Nginx.
# ==================================

data "aws_instances" "eks_nodes" {
  filter {
    name   = "tag:eks:nodegroup-name"
    values = [aws_eks_node_group.oan_nodes.node_group_name]
  }

  filter {
    name   = "instance-state-name"
    values = ["running"]
  }

  depends_on = [aws_eks_node_group.oan_nodes]
}

# ==================================
# Nginx EC2 Instance (Public Subnet)
# ==================================

resource "aws_instance" "nginx" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.nginx_instance_type
  key_name                    = var.key_pair_name
  subnet_id                   = aws_subnet.Terra-public-subnet[0].id
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.nginx_sg.id]

  # Point to the EKS worker node via NodePort services
  user_data = templatefile("nginx_user_data.sh.tpl", {
    eks_node_ip = data.aws_instances.eks_nodes.private_ips[0]

    # NodePort mappings (must match k8s Service definitions)
    frontend_nodeport            = 30080
    llm_nodeport                 = 30081
    telemetry_service_nodeport   = 30082
    mock_nodeport                = 30083
    telemetry_dashboard_nodeport = 30084

    # EC2-based services (still on static IPs)
    keycloak_ip   = var.private_ips["Key-cloak"]
    keycloak_port = 8080
  })

  tags = {
    Name = "${var.proj_name} - Nginx Proxy"
    Role = "nginx"
  }

  depends_on = [
    aws_internet_gateway.public_internet_gateway,
    aws_eks_node_group.oan_nodes
  ]
}

# ==================================
# Elastic IP for Nginx
# ==================================

resource "aws_eip" "nginx_eip" {
  instance = aws_instance.nginx.id
  domain   = "vpc"

  tags = {
    Name = "EIP: Nginx"
  }

  depends_on = [aws_internet_gateway.public_internet_gateway]
}
