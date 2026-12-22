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

variable "ingress_vpc_id" {
  description = "Perimeter ingress VPC ID (same VPC as osticket-alb)."
  type        = string
}

variable "ingress_vpc_cidr" {
  description = "Perimeter ingress VPC CIDR. The NLB SG allows egress to the ALB within it."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnets in the ingress VPC, one per AZ. Same subnets as osticket-alb."
  type        = list(string)
  validation {
    condition     = length(var.public_subnet_ids) >= 2
    error_message = "An NLB requires at least two subnets in different AZs."
  }
}

variable "osticket_alb_name" {
  description = "Name of the existing osTicket ALB (perimeter/osticket-alb) to register as the target."
  type        = string
}

variable "listener_ports" {
  description = "Ports forwarded to the ALB. Each must have a matching listener on the ALB."
  type        = list(number)
  default     = [80, 443]
}

variable "allowed_source_cidrs" {
  description = "Source CIDRs allowed on the listener ports. Matches the ALB's own allowlist (public portal)."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
