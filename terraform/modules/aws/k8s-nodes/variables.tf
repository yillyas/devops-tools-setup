variable "name_prefix" {
  type        = string
  description = "Prefix applied to EC2 instance Name tags."
}

variable "ami_id" {
  type        = string
  description = "AMI ID for the Kubernetes nodes (e.g., Ubuntu 24.04 LTS AMI)."
}

variable "subnet_id" {
  type        = string
  description = "Subnet ID where the instances will launch."
}

variable "security_group_ids" {
  type        = list(string)
  description = "Security group IDs attached to the node network interfaces."
}

variable "key_name" {
  type        = string
  description = "Existing EC2 key pair name for SSH access."
}

variable "nodes" {
  type = map(object({
    role          = string
    instance_type = string
    root_volume_gb = number
  }))
  description = "Map of node definitions keyed by logical name (e.g., control-plane, worker)."
}

variable "tags" {
  type        = map(string)
  description = "Common tags applied to all EC2 instances."
  default     = {}
}