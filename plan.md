# OAN-v4 Terraform Infrastructure Plan

## Architecture Overview

```mermaid
graph TB
    subgraph INTERNET["🌐 Internet"]
        USER["Users"]
    end

    subgraph VPC["VPC: 10.0.0.0/16 (us-west-2)"]
        subgraph PUB_A["Public Subnet A - 10.0.1.0/24 (us-west-2a)"]
            IGW["Internet Gateway"]
            BASTION["Bastion Host (t2.micro)"]
            NGINX["Nginx Proxy (t2.micro)"]
            NAT["NAT Gateway + EIP"]
        end

        subgraph PUB_B["Public Subnet B - 10.0.3.0/24 (us-west-2b)"]
            PUB_B_NOTE["(EKS control plane endpoint)"]
        end

        subgraph PRIV_A["Private Subnet A - 10.0.2.0/24 (us-west-2a)"]
            DB["Database (t3.xlarge)\nPostgres + Redis + OpenSearch + Marqo"]
            KC["Key-cloak (t3.small)"]
            NOM["Nominatim (t3.small)"]
            EKS_NODE_A["EKS Worker Node (t3.large)"]
        end

        subgraph PRIV_B["Private Subnet B - 10.0.4.0/24 (us-west-2b)"]
            EKS_NODE_B["EKS Worker Node (t3.large)"]
        end

        EKS_CTRL["EKS Control Plane (OAN-cluster, K8s v1.31)"]
    end

    USER --> IGW --> NGINX
    USER --> IGW --> BASTION
    NGINX --> EKS_NODE_A
    NGINX --> KC
    BASTION -.SSH.-> DB & KC & NOM & EKS_NODE_A
    PRIV_A & PRIV_B --> NAT --> IGW
    EKS_CTRL --> EKS_NODE_A & EKS_NODE_B
```

---

## What Happens During `terraform apply`

Resources are created in **dependency order**. Terraform resolves this automatically, but here's the logical flow:

---

### Phase 1: Networking Foundation

| # | Resource | Type | Details |
|---|----------|------|---------|
| 1 | **VPC** | `aws_vpc.VPC` | CIDR: `10.0.0.0/16`, DNS hostnames enabled |
| 2 | **Public Subnet A** | `aws_subnet.Terra-public-subnet[0]` | `10.0.1.0/24` in `us-west-2a` |
| 3 | **Public Subnet B** | `aws_subnet.Terra-public-subnet[1]` | `10.0.3.0/24` in `us-west-2b` |
| 4 | **Private Subnet A** | `aws_subnet.Terra-private-subnet[0]` | `10.0.2.0/24` in `us-west-2a` |
| 5 | **Private Subnet B** | `aws_subnet.Terra-private-subnet[1]` | `10.0.4.0/24` in `us-west-2b` |
| 6 | **Internet Gateway** | `aws_internet_gateway.public_internet_gateway` | Attached to VPC |

> **What this does:** Creates the virtual network with 4 subnets across 2 AZs. Public subnets face the internet; private subnets are isolated.

---

### Phase 2: Routing

| # | Resource | Type | Details |
|---|----------|------|---------|
| 7 | **Public Route Table** | `aws_route_table.public_route_table` | Routes `0.0.0.0/0` → Internet Gateway |
| 8 | **Public RT Association (AZ-a)** | `aws_route_table_association.public_subnet_association[0]` | Links public subnet A → public RT |
| 9 | **Public RT Association (AZ-b)** | `aws_route_table_association.public_subnet_association[1]` | Links public subnet B → public RT |
| 10 | **NAT EIP** | `aws_eip.nat_gateway_eip` | Static public IP for NAT |
| 11 | **NAT Gateway** | `aws_nat_gateway.nat_gateway` | In public subnet A, shared by both private subnets |
| 12 | **Private Route Table** | `aws_route_table.private_route_table` | Routes `0.0.0.0/0` → NAT Gateway |
| 13 | **Private RT Association (AZ-a)** | `aws_route_table_association.private_subnet_association[0]` | Links private subnet A → private RT |
| 14 | **Private RT Association (AZ-b)** | `aws_route_table_association.private_subnet_association[1]` | Links private subnet B → private RT |

> **What this does:** Public subnets route directly to the internet. Private subnets route outbound traffic through a single shared NAT gateway (for downloading packages, pulling Docker images, etc.) but cannot be reached from the internet.

---

### Phase 3: Security Groups

| # | Resource | Type | Details |
|---|----------|------|---------|
| 15 | **Bastion SG** | `aws_security_group.bastion_sg` | Inbound: SSH (22) from anywhere. Outbound: all |
| 16 | **Nginx SG** | `aws_security_group.nginx_sg` | Inbound: HTTP (80) + SSH (22) from anywhere. Outbound: all |
| 17 | **Private SG** | `aws_security_group.private_sg` | Inbound: all from VPC CIDR + SSH from Bastion SG. Outbound: all |
| 18 | **EKS Cluster SG** | `aws_security_group.eks_cluster_sg` | Inbound: all from VPC CIDR. Outbound: all |

> **What this does:** Defines firewall rules. Bastion and Nginx are publicly accessible. Private instances and EKS nodes only accept traffic from within the VPC.

---

### Phase 4: IAM Roles (for EKS)

| # | Resource | Type | Details |
|---|----------|------|---------|
| 19 | **EKS Cluster Role** | `aws_iam_role.eks_cluster_role` | Name: `eks-OAN-cluster-role`. Trust: `eks.amazonaws.com` |
| 20 | **Attach: EKSClusterPolicy** | `aws_iam_role_policy_attachment.eks_cluster_policy` | Lets EKS manage cluster resources |
| 21 | **Attach: VPCResourceController** | `aws_iam_role_policy_attachment.eks_vpc_resource_controller` | Lets EKS manage VPC networking |
| 22 | **EKS Node Role** | `aws_iam_role.eks_node_role` | Name: `eks-OAN-node-role`. Trust: `ec2.amazonaws.com` |
| 23 | **Attach: WorkerNodePolicy** | `aws_iam_role_policy_attachment.eks_worker_node_policy` | Lets nodes register with cluster |
| 24 | **Attach: CNI Policy** | `aws_iam_role_policy_attachment.eks_cni_policy` | Lets VPC CNI manage pod networking |
| 25 | **Attach: ECR ReadOnly** | `aws_iam_role_policy_attachment.eks_ecr_read_policy` | Lets nodes pull container images from ECR |

> **What this does:** Creates IAM roles so that EKS can manage infrastructure and worker nodes can join the cluster + pull Docker images.

---

### Phase 5: EC2 Instances (Non-EKS)

| # | Resource | Type | Details |
|---|----------|------|---------|
| 26 | **AMI Lookup** | `data.aws_ami.ubuntu` | Finds latest Ubuntu 22.04 AMI |
| 27 | **Bastion Host** | `aws_instance.bastion` | `t2.micro` in public subnet A. SSH jump box |
| 28 | **Database Instance** | `aws_instance.private_instances["database"]` | `t3.xlarge` at `10.0.2.13`. Runs Postgres, Redis, OpenSearch, Marqo containers |
| 29 | **Key-cloak Instance** | `aws_instance.private_instances["Key-cloak"]` | `t3.small` at `10.0.2.17`. Authentication server |
| 30 | **Nominatim Instance** | `aws_instance.private_instances["nominatim"]` | `t3.small` at `10.0.2.18`. Map/geocoding server |

> **What this does:** Launches 4 EC2 instances. Bastion in public subnet for SSH access. Database, Keycloak, and Nominatim in private subnet with static IPs, each running Docker containers via `user_data.sh.tpl`.

---

### Phase 6: EKS Cluster & Nodes ⏱️ ~10-15 minutes

| # | Resource | Type | Details |
|---|----------|------|---------|
| 31 | **EKS Cluster** | `aws_eks_cluster.oan_cluster` | Name: `OAN-cluster`, K8s v1.31. Spans all 4 subnets. **Takes ~10 min** |
| 32 | **EKS Node Group** | `aws_eks_node_group.oan_nodes` | Name: `OAN-node-group`. 2 × `t3.large` nodes (min: 1, max: 4). Deployed in private subnets. **Takes ~5 min** |

> **What this does:** Creates a managed Kubernetes cluster. The control plane is AWS-managed (no EC2 charge for it). Worker nodes are `t3.large` instances auto-managed by EKS in the private subnets. This is the **longest step** (~15 min total).

---

### Phase 7: Nginx Proxy (depends on EKS)

| # | Resource | Type | Details |
|---|----------|------|---------|
| 33 | **EKS Node Lookup** | `data.aws_instances.eks_nodes` | Discovers running EKS worker node IPs |
| 34 | **Nginx Instance** | `aws_instance.nginx` | `t2.micro` in public subnet. Proxies traffic to EKS NodePorts and Keycloak |
| 35 | **Nginx EIP** | `aws_eip.nginx_eip` | Static public IP for Nginx |

> **What this does:** After EKS nodes are ready, Nginx is configured as a reverse proxy. It routes external HTTP traffic to Kubernetes services via NodePort (frontend:30080, LLM:30081, etc.) and to Keycloak on its static IP.

---

### NodePort Routing (configured in Nginx)

| Service | NodePort | Target |
|---------|----------|--------|
| Frontend | 30080 | EKS worker node IP |
| LLM | 30081 | EKS worker node IP |
| Telemetry Service | 30082 | EKS worker node IP |
| Mock | 30083 | EKS worker node IP |
| Telemetry Dashboard | 30084 | EKS worker node IP |
| Keycloak | 8080 | `10.0.2.17` (EC2 direct) |

---

### Outputs After Apply

| Output | Value |
|--------|-------|
| `vpc_id` | VPC resource ID |
| `nginx_public_ip` | Nginx's static public IP (entry point) |
| `bastion_public_ip` | Bastion's public IP (for SSH) |
| `eks_cluster_endpoint` | EKS API server URL |
| `eks_cluster_name` | `OAN-cluster` |
| `eks_kubeconfig_command` | `aws eks update-kubeconfig --name OAN-cluster --region us-west-2` |
| `eks_node_private_ip` | Private IPs of EKS worker nodes |

---

## Kubernetes Manifests (Post-Apply Manual Step)

After `terraform apply`, you need to deploy K8s manifests manually:

```bash
# 1. Configure kubectl
aws eks update-kubeconfig --name OAN-cluster --region us-west-2

# 2. Apply manifests
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/secrets.yaml
kubectl apply -f k8s/configmap-frontend.yaml
kubectl apply -f k8s/configmap-llm.yaml
kubectl apply -f k8s/configmap-mock.yaml
kubectl apply -f k8s/configmap-telemetry.yaml
kubectl apply -f k8s/deployment-frontend.yaml
kubectl apply -f k8s/deployment-llm.yaml
kubectl apply -f k8s/deployment-mock.yaml
kubectl apply -f k8s/deployment-telemetry-dashboard.yaml
kubectl apply -f k8s/deployment-telemetry-process.yaml
kubectl apply -f k8s/deployment-telemetry-service.yaml
```

---

## What Happens During `terraform destroy`

Resources are destroyed in **reverse dependency order**. Terraform resolves this automatically:

---

### Phase 1: Nginx & EIP (first to go — depends on EKS)

| # | Resource | What happens |
|---|----------|-------------|
| 1 | `aws_eip.nginx_eip` | Elastic IP released back to AWS pool |
| 2 | `aws_instance.nginx` | Nginx EC2 instance terminated |

> ⚠️ **Nginx's public IP is gone.** Any DNS records or bookmarks pointing to it will break.

---

### Phase 2: EKS Cluster & Nodes ⏱️ ~10-15 minutes

| # | Resource | What happens |
|---|----------|-------------|
| 3 | `aws_eks_node_group.oan_nodes` | All worker nodes terminated, ASG deleted. **~5 min** |
| 4 | `aws_eks_cluster.oan_cluster` | Control plane deleted. **~10 min.** |

> ⚠️ **All Kubernetes workloads are destroyed.** Pods, services, deployments — everything on the cluster is gone. Any data not persisted outside the cluster (e.g., in EBS volumes or S3) is **permanently lost**.

---

### Phase 3: EC2 Instances

| # | Resource | What happens |
|---|----------|-------------|
| 5 | `aws_instance.private_instances["database"]` | Database instance terminated. **All data in Postgres, Redis, OpenSearch, Marqo is lost** |
| 6 | `aws_instance.private_instances["Key-cloak"]` | Keycloak instance terminated. Auth config lost |
| 7 | `aws_instance.private_instances["nominatim"]` | Nominatim instance terminated |
| 8 | `aws_instance.bastion` | Bastion host terminated. SSH access gone |

> ⚠️ **CRITICAL: Database instance uses ephemeral storage.** Unless you've set up EBS volumes or external backups, destroying this instance means **permanent data loss** for PostgreSQL, Redis, OpenSearch, and Marqo.

---

### Phase 4: IAM Roles

| # | Resource | What happens |
|---|----------|-------------|
| 9-13 | Policy attachments | All 5 policy attachments detached |
| 14 | `aws_iam_role.eks_node_role` | Node role deleted |
| 15 | `aws_iam_role.eks_cluster_role` | Cluster role deleted |

> IAM roles are global (not regional). Deleting them won't break anything unless other resources reference them.

---

### Phase 5: Security Groups

| # | Resource | What happens |
|---|----------|-------------|
| 16 | `aws_security_group.eks_cluster_sg` | EKS SG deleted |
| 17 | `aws_security_group.private_sg` | Private SG deleted |
| 18 | `aws_security_group.nginx_sg` | Nginx SG deleted |
| 19 | `aws_security_group.bastion_sg` | Bastion SG deleted |

---

### Phase 6: NAT & Routing

| # | Resource | What happens |
|---|----------|-------------|
| 20-21 | Private RT associations (×2) | Subnets disassociated from route table |
| 22 | `aws_route_table.private_route_table` | Private route table deleted |
| 23 | `aws_nat_gateway.nat_gateway` | NAT gateway deleted (takes ~1-2 min) |
| 24 | `aws_eip.nat_gateway_eip` | NAT EIP released |
| 25-26 | Public RT associations (×2) | Subnets disassociated |
| 27 | `aws_route_table.public_route_table` | Public route table deleted |

---

### Phase 7: Networking Foundation (last to go)

| # | Resource | What happens |
|---|----------|-------------|
| 28 | `aws_internet_gateway.public_internet_gateway` | Internet gateway detached and deleted |
| 29-32 | All 4 subnets | Subnets deleted |
| 33 | `aws_vpc.VPC` | VPC deleted |

> The entire network is gone. Nothing remains in AWS.

---

## Cost Estimate (Monthly, while running)

| Resource | Count | Approx. Monthly Cost |
|----------|-------|---------------------|
| NAT Gateway | 1 | ~$32 |
| Elastic IPs | 2 (NAT + Nginx) | ~$7.30 each (if unattached) |
| Bastion (t2.micro) | 1 | ~$8.50 |
| Nginx (t2.micro) | 1 | ~$8.50 |
| Database (t3.xlarge) | 1 | ~$121 |
| Key-cloak (t3.small) | 1 | ~$15 |
| Nominatim (t3.small) | 1 | ~$15 |
| EKS Control Plane | 1 | ~$73 |
| EKS Nodes (t3.large) | 2 | ~$60 each = $120 |
| **Total** | | **~$400-420/month** |

---

## Total Resource Count

| Category | Count |
|----------|-------|
| Networking (VPC, subnets, gateways, routes) | 14 |
| Security Groups | 4 |
| IAM (roles + attachments) | 7 |
| EC2 Instances | 4 |
| EKS (cluster + node group) | 2 |
| Elastic IPs | 2 |
| Data sources | 2 |
| **Total managed resources** | **~35** |
