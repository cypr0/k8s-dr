output "public_ip" {
  value = local.public_ip.ip
}

output "node_ip" {
  value = eoscloud_vm.node.ipv4
}
