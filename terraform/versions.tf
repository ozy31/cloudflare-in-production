terraform {
  required_version = ">= 1.10"
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.28"
    }
  }
}

# Token comes from CLOUDFLARE_API_TOKEN (scoped to this one test zone).
provider "cloudflare" {}

variable "zone_name" {
  description = "The test zone to manage, e.g. example.com. Set it in terraform.tfvars."
  type        = string
}

data "cloudflare_zone" "this" {
  filter = { name = var.zone_name }
}

locals {
  zone_id = data.cloudflare_zone.this.zone_id
}
