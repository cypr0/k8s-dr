terraform {
  required_version = ">= 1.6"
  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "1.72.0"
    }
  }
}

# The token comes from HCLOUD_TOKEN. Never put it in a file in this repository.
provider "hcloud" {}
