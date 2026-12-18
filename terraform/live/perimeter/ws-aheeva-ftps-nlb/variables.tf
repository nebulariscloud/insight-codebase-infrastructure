variable "account_name" {
  description = "Spoke account label used in tags and session names."
  type        = string
}

variable "account_id" {
  description = "12-digit AWS account ID for the Perimeter spoke."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "stack_name" {
  description = "Short stack name."
  type        = string
}

variable "region" {
  description = "AWS region the NLB lives in."
  type        = string
  default     = "us-east-2"
}

# ----------------------------------------------------------------------------
# Inputs the leaf needs
# ----------------------------------------------------------------------------
variable "ingress_vpc_id" {
  description = "Perimeter ingress VPC ID. Same VPC the IngressALB / sftp NLBs live in."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnets in the perimeter ingress VPC, one per AZ. Same subnets the sftp NLBs use."
  type        = list(string)
  validation {
    condition     = length(var.public_subnet_ids) >= 2
    error_message = "An NLB requires at least two subnets in different AZs."
  }
}

variable "ftps_server_private_ip" {
  description = "Private IP of WS Aheeva in shared-prod (pinned in the production/ws-aheeva leaf)."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}$", var.ftps_server_private_ip))
    error_message = "ftps_server_private_ip must be a dotted-quad IPv4 address."
  }
}

variable "ftps_control_port" {
  description = "Implicit-TLS FTPS control port. Must match the IIS FTP site binding and production/ws-aheeva."
  type        = number
  default     = 990
}

variable "ftps_passive_from" {
  description = "First FTPS passive data port. Must match IIS lowDataChannelPort and production/ws-aheeva."
  type        = number
  default     = 40000
}

variable "ftps_passive_to" {
  description = <<-EOT
    Last FTPS passive data port. Must match IIS highDataChannelPort and
    production/ws-aheeva. Each port is its own NLB listener + target group
    (NLB listeners take a single port), so keep the range small; NLBs allow
    50 listeners and this leaf uses (to - from + 1) + 1.
  EOT
  type        = number
  default     = 40019
  validation {
    condition     = var.ftps_passive_to >= var.ftps_passive_from && var.ftps_passive_to - var.ftps_passive_from < 40
    error_message = "Passive range must be ascending and at most 40 ports (NLB listener limit is 50)."
  }
}

variable "allowed_source_cidrs" {
  description = <<-EOT
    FTPS client source CIDRs, allowed on the control port and the passive
    range. The NLB SG is the allowlist enforcement point: the NLB SNATs, so WS
    Aheeva only ever sees NLB private IPs.
  EOT
  type        = list(string)
  validation {
    condition     = !contains(var.allowed_source_cidrs, "0.0.0.0/0")
    error_message = "FTPS must not be open to the internet; list the client CIDRs."
  }
}
