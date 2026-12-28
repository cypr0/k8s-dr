data "eoscloud_blocks" "all" {}
data "eoscloud_vm_products" "all" {}
data "eoscloud_vm_images" "all" {}

locals {
  block_id   = one([for b in data.eoscloud_blocks.all.blocks : b.id if b.name == var.block || b.identifier == var.block])
  product_id = one([for p in data.eoscloud_vm_products.all.products : p.id if p.name == var.product && contains(p.block_ids, local.block_id)])
  image_id   = one([for i in data.eoscloud_vm_images.all.vm_images : i.id if i.name == var.image && i.architecture == "amd64"])
  public_ip  = one([for ip in data.eoscloud_network_public_ips.dr.public_ips : ip if ip.default && ip.ip_family == 4])
}

resource "eoscloud_acl" "dr" {
  block_id    = local.block_id
  name        = "k8s-dr"
  description = "Talos and Kubernetes API from the admin addresses only"
}

resource "eoscloud_acl_rule" "admin" {
  acl_id            = eoscloud_acl.dr.id
  name              = "admin-api"
  action            = "allow"
  protocol          = "tcp"
  sources           = var.admin_cidrs
  destination_ports = ["6443", "50000"]
}

resource "eoscloud_network" "dr" {
  block_id  = local.block_id
  name      = "k8s-dr"
  v4_prefix = var.network_cidr
  acl_ids   = [eoscloud_acl.dr.id]
}

data "eoscloud_network_public_ips" "dr" {
  network_id = eoscloud_network.dr.id
}

resource "eoscloud_vm" "node" {
  block_id   = local.block_id
  product_id = local.product_id
  image_id   = local.image_id
  network_id = eoscloud_network.dr.id
  name       = "k8s-dr-0"
  disk_size  = var.disk_gb * 1000

  # eos has no Talos image and takes no uploads, so Debian loads the Talos
  # kernel and jumps into it. Talos then sits in maintenance mode until
  # `just talos-install` writes it to the disk.
  user_data = templatefile("${path.module}/../shared/user-data.yaml.tftpl", {
    base = "https://factory.talos.dev/image/${var.talos_schematic}/${var.talos_version}"
  })
}

resource "eoscloud_port_forward" "api" {
  for_each = { talos = "50000", kubernetes = "6443" }

  network_id        = eoscloud_network.dr.id
  name              = each.key
  listener_id       = local.public_ip.id
  protocol          = "tcp"
  source_ports      = [each.value]
  destination_ports = [each.value]
  target            = eoscloud_vm.node.ipv4
}
