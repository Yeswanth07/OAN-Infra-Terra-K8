# ==================================
# EKS Cluster IAM Roles
# ==================================


# --- Cluster Role ---
resource "aws_iam_role" "eks_cluster_role" {
  name = "eks-${var.proj_name}-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "eks.amazonaws.com"
      }
    }]
  })

  tags = {
    Name = "IAM: EKS Cluster Role"
  }
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
  role       = aws_iam_role.eks_cluster_role.name
}

resource "aws_iam_role_policy_attachment" "eks_vpc_resource_controller" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSVPCResourceController"
  role       = aws_iam_role.eks_cluster_role.name
}

# --- Node Group Role ---
resource "aws_iam_role" "eks_node_role" {
  name = "eks-${var.proj_name}-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
    }]
  })

  tags = {
    Name = "IAM: EKS Node Group Role"
  }
}

resource "aws_iam_role_policy_attachment" "eks_worker_node_policy" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
  role       = aws_iam_role.eks_node_role.name
}

resource "aws_iam_role_policy_attachment" "eks_cni_policy" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
  role       = aws_iam_role.eks_node_role.name
}

resource "aws_iam_role_policy_attachment" "eks_ecr_read_policy" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
  role       = aws_iam_role.eks_node_role.name
}

# ==================================
# EKS Security Groups
# ==================================

# Cluster / control-plane SG
resource "aws_security_group" "eks_cluster_sg" {
  name        = "${var.proj_name}-eks-cluster-sg"
  description = "Security group for EKS cluster"
  vpc_id      = aws_vpc.VPC.id

  ingress {
    description = "Allow all traffic from VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "SG: EKS Cluster ${var.proj_name}"
  }
}

# Node SG — allows NodePort range from within VPC (needed for Nginx → EKS)
resource "aws_security_group" "eks_node_sg" {
  name        = "${var.proj_name}-eks-node-sg"
  description = "Additional SG for EKS worker nodes - allows NodePort access from VPC"
  vpc_id      = aws_vpc.VPC.id

  # Allow NodePort range from VPC (Nginx → EKS NodePort services)
  ingress {
    description = "NodePort services from VPC"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Allow all intra-VPC traffic (between nodes, from control plane)
  ingress {
    description = "All traffic from VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "SG: EKS Node ${var.proj_name}"
  }
}

# Launch template to attach the node SG to managed node group instances
resource "aws_launch_template" "eks_node_lt" {
  name_prefix = "${var.proj_name}-eks-node-"
  description = "Launch template for EKS nodes with NodePort SG"

  vpc_security_group_ids = [
    aws_security_group.eks_node_sg.id
  ]

  tags = {
    Name = "LT: EKS Node ${var.proj_name}"
  }
}

# ==================================
# EKS Cluster
# ==================================

resource "aws_eks_cluster" "oan_cluster" {
  name     = var.eks_cluster_name
  role_arn = aws_iam_role.eks_cluster_role.arn
  version  = var.eks_cluster_version

  vpc_config {
    subnet_ids = concat(
      aws_subnet.Terra-public-subnet[*].id,
      aws_subnet.Terra-private-subnet[*].id
    )
    security_group_ids      = [aws_security_group.eks_cluster_sg.id]
    endpoint_private_access = true
    endpoint_public_access  = true
  }

  depends_on = [
    aws_iam_role_policy_attachment.eks_cluster_policy,
    aws_iam_role_policy_attachment.eks_vpc_resource_controller,
    aws_internet_gateway.public_internet_gateway,
    aws_nat_gateway.nat_gateway
  ]

  tags = {
    Name = "EKS: ${var.proj_name}"
  }
}

# ==================================
# EKS Managed Node Group (Single Node)
# ==================================

resource "aws_eks_node_group" "oan_nodes" {
  cluster_name    = aws_eks_cluster.oan_cluster.name
  node_group_name = "${var.proj_name}-node-group"
  node_role_arn   = aws_iam_role.eks_node_role.arn
  subnet_ids      = aws_subnet.Terra-private-subnet[*].id

  instance_types = [var.eks_node_instance_type]

  scaling_config {
    desired_size = 2
    max_size     = 4
    min_size     = 1
  }

  # Attach the launch template so nodes get the node SG with NodePort access
  launch_template {
    id      = aws_launch_template.eks_node_lt.id
    version = aws_launch_template.eks_node_lt.latest_version
  }

  # Ensure nodes can pull from ECR
  depends_on = [
    aws_iam_role_policy_attachment.eks_worker_node_policy,
    aws_iam_role_policy_attachment.eks_cni_policy,
    aws_iam_role_policy_attachment.eks_ecr_read_policy,
    aws_nat_gateway.nat_gateway
  ]

  tags = {
    Name = "EKS Node: ${var.proj_name}"
  }
}
