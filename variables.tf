variable "aws_region" {
  type        = string
  description = "AWS region for all resources"
  default     = "us-west-2"
}

variable "us_availability_zone" {
  type        = list(string)
  description = "Availability Zones"
  default     = ["us-west-2a", "us-west-2b"] # EKS requires at least 2 AZs
}

variable "proj_name" {
  description = "Name tag for the project"
  type        = string
  default     = "OAN"
}

variable "key_pair_name" {
  type        = string
  description = "Name of the AWS key pair for SSH access to EC2 instances"
  default     = "batman"
}

variable "vpc_cidr" {
  type        = string
  description = "Public Subnet CIDR values"
  default     = "10.0.0.0/16"
}

variable "cidr_public_subnet" {
  type        = list(string)
  description = "Public Subnet CIDR values"
  default     = ["10.0.1.0/24", "10.0.3.0/24"]
}

variable "cidr_private_subnet" {
  type        = list(string)
  description = "Private Subnet CIDR values"
  default     = ["10.0.2.0/24", "10.0.4.0/24"]
}





variable "nginx_instance_type" {
  type        = string
  description = "Instance type for Nginx"
  default     = "t2.micro"
}



variable "ec2_roles" {
  type        = list(string)
  description = "Roles for the EC2 instances in private subnets (non-EKS services only)"
  default     = ["database", "Key-cloak", "nominatim"]
}

# variable "ec2_instance_types" {
#   type        = map(string)
#   description = "Instance types for each role"
#   default = {
#     "frontend"   = "t3.xlarge"
#     "LLM"        = "t3.xlarge"
#     "Telemetry-UI" = "t3.xlarge"
#     "Telemetry-process" = "t3.xlarge"
#     "Telemetry-backend" = "t3.xlarge"
#     "postgresql" = "t3.xlarge"
#     "redis"      = "t3.xlarge"
#     "opensearch" = "t3.xlarge"
#     "vectordb"   = "t3.xlarge"
#     "mock"       = "t3.xlarge"
#     "Key-cloak"  = "t3.xlarge"
#     "nominatim"  = "t3.xlarge"
#   }
# }

variable "ec2_instance_types" {
  type        = map(string)
  description = "Instance types for each role (EC2 only, non-EKS)"
  default = {
    "database"  = "t3.xlarge" # Consolidated: Postgres + Redis + OpenSearch + Marqo (needs 16GB RAM)
    "Key-cloak" = "t3.small"  # Java App
    "nominatim" = "t3.small"  # Map Server
  }
}




# ECR image URIs are now used only by Kubernetes manifests.
# Kept here for reference; actual URIs are in k8s/ deployment YAMLs.
variable "ecr_image_uris" {
  type        = map(string)
  description = "ECR image URIs for EC2-based services only (EKS services use k8s manifests)"
  default     = {}
}

variable "service_ports" {
  type        = map(number)
  description = "Port each service listens on (EC2-based services only)"
  default = {
    "database"  = 5432 # Primary port (PostgreSQL), other DB ports hardcoded in user_data
    "Key-cloak" = 8080
    "nominatim" = 8084
  }
}

variable "container_ports" {
  type        = map(number)
  description = "Internal container port (EC2-based services only)"
  default = {
    "database"  = 5432
    "Key-cloak" = 8080
    "nominatim" = 8084
  }
}

variable "service_env_files" {
  type        = map(string)
  description = "Map of role name to .env file path (EC2-based services only)"
  default = {
    "Key-cloak" = "Env-path-file/keycloak-realm.json"
  }
}

variable "private_ips" {
  type        = map(string)
  description = "Static private IPs for services in the private subnet (10.0.2.x)"
  default = {
    # --- Consolidated Database Instance ---
    # All DB containers run on this single instance (10.0.2.13)
    # Each container listens on its own port: Postgres=5432, Redis=6379, OpenSearch=9200, Marqo=8882
    "database" = "10.0.2.13" # The actual EC2 instance IP

    # These aliases all point to the same database IP (10.0.2.13)
    # so that __REDIS_HOST__, __POSTGRESQL_HOST__, etc. in env files resolve correctly
    "redis"      = "10.0.2.13"
    "postgresql" = "10.0.2.13"
    "opensearch" = "10.0.2.13"
    "marqo"      = "10.0.2.13"

    # --- Application Instances ---
    "frontend"            = "10.0.2.10"
    "LLM"                 = "10.0.2.11"
    "mock"                = "10.0.2.16"
    "Key-cloak"           = "10.0.2.17"
    "nominatim"           = "10.0.2.18"
    "Telemetry-dashboard" = "10.0.2.19"
    "Telemetry-process"   = "10.0.2.20"
    "Telemetry-service"   = "10.0.2.21"
  }
}

variable "ecr_region" {
  type        = string
  description = "AWS Region for ECR"
  default     = "ap-south-1"
}

variable "ecr_registry_url" {
  type        = string
  description = "ECR Registry URL"
  default     = "379220350808.dkr.ecr.ap-south-1.amazonaws.com"
}

variable "postgres_user" {
  type        = string
  description = "PostgreSQL User"
  default     = "OAN"
}

variable "postgres_password" {
  type        = string
  description = "PostgreSQL Password"
  sensitive   = true
}

variable "postgres_db" {
  type        = string
  description = "PostgreSQL Database Name"
  default     = "telemetry"
}

variable "opensearch_initial_admin_password" {
  type        = string
  description = "OpenSearch Initial Admin Password"
  sensitive   = true
}

variable "keycloak_admin" {
  type        = string
  description = "Keycloak Admin User"
  default     = "admin"
}

variable "keycloak_admin_password" {
  type        = string
  description = "Keycloak Admin Password"
  sensitive   = true
}

# ==================================
# EKS Variables
# ==================================

variable "eks_cluster_name" {
  type        = string
  description = "Name of the EKS cluster"
  default     = "OAN-cluster"
}

variable "eks_cluster_version" {
  type        = string
  description = "Kubernetes version for EKS"
  default     = "1.31"
}

variable "eks_node_instance_type" {
  type        = string
  description = "Instance type for EKS worker nodes"
  default     = "t3.large"
}
