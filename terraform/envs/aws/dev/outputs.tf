output "vpc_id" {
  value       = module.network.vpc_id
  description = "VPC ID for the dev Kubernetes lab."
}

output "public_subnet_id" {
  value       = module.network.public_subnet_id
  description = "Public subnet ID."
}

output "node_instance_ids" {
  value       = module.k8s_nodes.instance_ids
  description = "EC2 instance IDs keyed by node name."
}

output "node_private_ips" {
  value       = module.k8s_nodes.private_ips
  description = "Private IPs keyed by node name."
}

output "node_public_ips" {
  value       = module.k8s_nodes.public_ips
  description = "Public IPs keyed by node name."
}