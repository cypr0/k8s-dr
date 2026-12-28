# The server has its public address on its own interface, so this firewall is
# the only thing between the internet and the cluster. Inbound traffic that no
# rule allows is dropped.
resource "hcloud_firewall" "dr" {
  name = "k8s-dr"

  dynamic "rule" {
    for_each = { talos = "50000", kubernetes = "6443" }
    content {
      description = rule.key
      direction   = "in"
      protocol    = "tcp"
      port        = rule.value
      source_ips  = var.admin_cidrs
    }
  }
}

resource "hcloud_server" "node" {
  name         = "k8s-dr-0"
  location     = var.location
  server_type  = var.server_type
  image        = var.image
  firewall_ids = [hcloud_firewall.dr.id]

  # Same way into Talos as on eos, so there is only one to maintain
  user_data = templatefile("${path.module}/../shared/user-data.yaml.tftpl", {
    base = "https://factory.talos.dev/image/${var.talos_schematic}/${var.talos_version}"
  })
}
