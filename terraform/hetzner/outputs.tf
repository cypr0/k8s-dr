output "public_ip" {
  value = hcloud_server.node.ipv4_address
}

# No private network: the node knows itself by its public address
output "node_ip" {
  value = hcloud_server.node.ipv4_address
}

output "install_disk" {
  value = "/dev/sda"
}
