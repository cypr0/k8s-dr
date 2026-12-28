terraform {
  required_version = ">= 1.6"
  required_providers {
    eoscloud = {
      source  = "eoscloud/eoscloud"
      version = "0.16.5"
    }
  }
}

# Credentials come from EOS_CLIENT_ID / EOS_CLIENT_SECRET (or an existing
# `eosctl login`). Never put them in a file in this repository.
provider "eoscloud" {}
