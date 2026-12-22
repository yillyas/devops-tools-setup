module "network" {
  source = "../../../modules/aws/network"

  name_prefix        = var.name_prefix
  vpc_cidr           = var.vpc_cidr
  public_subnet_cidr = var.public_subnet_cidr
  az                 = var.az
  ssh_allowed_cidrs  = var.ssh_allowed_cidrs
}

module "k8s_nodes" {
  source = "../../../modules/aws/k8s-nodes"

  name_prefix        = var.name_prefix
  ami_id             = var.ami_id
  subnet_id          = module.network.public_subnet_id
  security_group_ids = [module.network.security_group_id]
  key_name           = var.key_name
  nodes              = var.nodes
}