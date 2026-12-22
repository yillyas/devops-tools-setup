output "instance_ids" {
  value       = { for k, inst in aws_instance.node : k => inst.id }
  description = "Map of node key to EC2 instance ID."
}

output "private_ips" {
  value       = { for k, inst in aws_instance.node : k => inst.private_ip }
  description = "Map of node key to private IPv4 address."
}

output "public_ips" {
  value       = { for k, inst in aws_instance.node : k => inst.public_ip }
  description = "Map of node key to public IPv4 address."
}