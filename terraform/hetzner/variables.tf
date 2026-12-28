variable "admin_cidrs" {
  description = "Addresses allowed to reach the Talos and Kubernetes API, e.g. [\"203.0.113.7/32\"]."
  type        = list(string)

  validation {
    condition     = length(var.admin_cidrs) > 0 && !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "Name your own address; the APIs must not be open to the internet."
  }
}

variable "location" {
  description = "hel1 (Helsinki): away from the German sites, and cheaper for this size. Otherwise nbg1 or fsn1."
  type        = string
  default     = "hel1"
}

variable "server_type" {
  description = "8 vCPU, 16 GB, x86. The cheaper cx43 also works but is often sold out. Not cax (Arm)."
  type        = string
  default     = "cpx42"

  validation {
    condition     = !startswith(var.server_type, "cax")
    error_message = "The Talos image and the backups' apps are amd64; cax servers are Arm."
  }
}

variable "image" {
  description = "Image that boots Talos through kexec. Talos then overwrites the disk."
  type        = string
  default     = "debian-13"
}

variable "talos_version" {
  type    = string
  default = "v1.15.0"
}

variable "talos_schematic" {
  description = "Same image factory schematic as k8s-ops (iscsi-tools, qemu-guest-agent, util-linux-tools)."
  type        = string
  default     = "88d1f7a5c4f1d3aba7df787c448c1d3d008ed29cfb34af53fa0df4336a56040b"
}
