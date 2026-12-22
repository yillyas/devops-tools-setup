variable "aws_region" {
  type        = string
  description = "AWS region for the dev lab."
  default     = "us-east-1"
}

variable "az" {
  type        = string
  description = "Availability zone for the public subnet."
  default     = "us-east-1a"
}

variable "name_prefix" {
  type        = string
  description = "Prefix for VPC, security group, and node names."
  default     = "dev-k8s"
}

variable "vpc_cidr" {
  type        = string
  description = "CIDR block for the dev VPC."
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  type        = string
  description = "CIDR block for the public subnet."
  default     = "10.20.1.0/24"
}

variable "ssh_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to SSH (22) and reach kube-apiserver (6443)."
}

variable "ami_id" {
  type        = string
  description = "AMI ID for the control-plane and worker EC2 instances."
}

variable "key_name" {
  type        = string
  description = "Existing EC2 key pair name."
}

variable "nodes" {
  type = map(object({
    role           = string
    instance_type  = string
    root_volume_gb = number
  }))
  description = "Node definitions for the self-hosted Kubernetes cluster."
  default = {
    "cp-1" = {
      role           = "control-plane"
      instance_type  = "m7i-flex.large"
      root_volume_gb = 30
    }
    "worker-1" = {
      role           = "worker"
      instance_type  = "m7i-flex.large"
      root_volume_gb = 40
    }
  }
}