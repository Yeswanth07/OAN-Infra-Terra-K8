output "vpc_id" {
  description = "The ID of the VPC"
  value       = aws_vpc.VPC.id
}

output "nginx_public_ip" {
  value = aws_eip.nginx_eip.public_ip
}

output "bastion_public_ip" {
  value = aws_instance.bastion.public_ip
}

# ==================================
# EKS Outputs
# ==================================

output "eks_cluster_endpoint" {
  description = "EKS API server endpoint"
  value       = aws_eks_cluster.oan_cluster.endpoint
}

output "eks_cluster_name" {
  description = "EKS cluster name"
  value       = aws_eks_cluster.oan_cluster.name
}

output "eks_kubeconfig_command" {
  description = "Command to update kubeconfig"
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.oan_cluster.name} --region ${var.aws_region}"
}

output "eks_node_private_ip" {
  description = "Private IP of the EKS worker node"
  value       = data.aws_instances.eks_nodes.private_ips
}
