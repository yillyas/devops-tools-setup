output "vpc_id" {
  value       = aws_vpc.this.id
  description = "ID of the created VPC."
}

output "public_subnet_id" {
  value       = aws_subnet.public.id
  description = "ID of the public subnet."
}

output "security_group_id" {
  value       = aws_security_group.k8s_nodes.id
  description = "ID of the Kubernetes node security group."
}