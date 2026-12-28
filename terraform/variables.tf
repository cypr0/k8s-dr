variable "admin_cidrs" {
  description = "Addresses allowed to reach the Talos and Kubernetes API, e.g. [\"203.0.113.7/32\"]."
  type        = list(string)

  validation {
    condition     = length(var.admin_cidrs) > 0 && !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "Name your own address; the APIs must not be open to the internet."
  }
}

variable "block" {
  description = "Identifier or name of the eos block."
  type        = string
  default     = "at-vie1-db"
}

variable "product" {
  description = "VM size. M4-16 (4 vCPU, 16 GB) is enough; S8-16 is faster at OCR."
  type        = string
  default     = "M4-16"
}

variable "image" {
  description = "Image that boots Talos through kexec. Talos then overwrites the disk."
  type        = string
  default     = "Debian 13"
}

variable "disk_gb" {
  description = "Root disk in GB. eos cannot grow it later; 100 is the maximum."
  type        = number
  default     = 100
}

variable "network_cidr" {
  description = "Private network. The VM must get node_ip from talos/talenv.yaml."
  type        = string
  default     = "172.31.60.0/24"
}

variable "talos_version" {
  type    = string
  default = "v1.14.9"
}

variable "talos_schematic" {
  description = "Same image factory schematic as k8s-ops (iscsi-tools, qemu-guest-agent, util-linux-tools)."
  type        = string
  default     = "88d1f7a5c4f1d3aba7df787c448c1d3d008ed29cfb34af53fa0df4336a56040b"
}
