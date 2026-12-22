variable "name_prefix" {
  type        = string
  description = "Prefix applied to VPC, subnet, route table, and security group names."
}

variable "vpc_cidr" {
  type        = string
  description = "IPv4 CIDR block for the VPC."
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  type        = string
  description = "IPv4 CIDR block for the public subnet hosting the 2-node cluster."
  default     = "10.20.1.0/24"
}

variable "az" {
  type        = string
  description = "Availability zone for the public subnet (e.g., us-east-1a)."
}

variable "ssh_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks permitted to SSH into the nodes."
}

variable "tags" {
  type        = map(string)
  description = "Common tags applied to all network resources."
  default     = {}
}