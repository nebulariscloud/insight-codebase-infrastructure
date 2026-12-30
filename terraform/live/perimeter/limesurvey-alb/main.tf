###############################################################################
# LimeSurvey ALB (Perimeter ingress) — endpoint for the ICC LimeSurvey box
#
# A dedicated internet-facing ALB fronting the migrated icc-limesurvey instance
# in shared-prod (Production account), reached cross-VPC over the
# perimeter <-> shared-prod TGW (same mechanism as osticket-alb / crm-alb).
#
#   <alb_dns_name>  ->  10.12.1.83:80   (Apache)
#
# INTERIM STATE — HTTP only, no domain yet:
#   There is no ACM cert here. With certificate_arn = "" the alb module's HTTP
#   listener FORWARDS to the target (it only redirects-to-HTTPS when a cert is
#   present). So LimeSurvey is reachable today over HTTP at the ALB's own AWS
#   DNS name (alb_dns_name output) with zero external DNS setup.
#
#   When the domain is ready, add an aws_acm_certificate for the hostname, set
#   certificate_arn + enable_https on the module, and re-apply — HTTP then
#   301-redirects to HTTPS. Mirror osticket-alb's cert block at that point.
#   Survey traffic is UNENCRYPTED until then; acceptable only as an interim
#   state (access is already restricted to the partner allowlist below).
#
# Access is locked to the partner allowlist (var.allowed_source_cidrs), carried
# over from the source webserver SG's :443 rule — LimeSurvey is not a public
# portal.
###############################################################################

module "waf" {
  source = "../../../modules/waf-managed"

  name  = "${var.stack_name}-waf"
  scope = "REGIONAL"

  rate_limit = var.waf_rate_limit

  tags = {
    Role = "limesurvey-alb-waf"
  }
}

module "alb" {
  source = "../../../modules/alb"

  name       = var.stack_name
  vpc_id     = var.ingress_vpc_id
  subnet_ids = var.public_subnet_ids

  scheme        = "internet-facing"
  ingress_cidrs = var.allowed_source_cidrs

  # ~34-CIDR partner allowlist: opening both :80 and :443 would be ~68 SG rules,
  # over the 60-per-SG limit (RulesPerSecurityGroupLimitExceeded, hit
  # 2026-09-24). So only :443 is opened; the :80 listener (301 to HTTPS) stays
  # but is unreachable. Clients must use https://.
  open_http_ingress = false
  # Step 1 of 2: drop :80 first. :443 rules are added in the next PR together
  # with enable_https, so the SG never holds both sets (68 > 60).
  open_https_ingress = false

  # LimeSurvey speaks plain HTTP on the instance; the ALB terminates client
  # traffic. No cert yet -> HTTP listener forwards (see the header note).
  target_port     = var.backend_port
  target_protocol = "HTTP"
  target_type     = "ip"
  # Attachment created below — needs availability_zone = "all" (target is in
  # shared-prod, outside this VPC, over TGW).
  target_ids = []

  health_check_path    = var.health_check_path
  health_check_matcher = var.health_check_matcher

  # Two-stage TLS: empty = HTTP-only until enable_https is set (cert ISSUED).
  certificate_arn = var.enable_https ? local.limesurvey_cert.arn : ""
  enable_waf      = true
  waf_web_acl_arn = module.waf.web_acl_arn

  # Backend is cross-VPC over TGW; disable cross-zone to avoid extra cross-AZ
  # transfer (same call as osticket-alb / crm-alb).
  cross_zone_load_balancing = false
  deletion_protection       = true

  tags = {
    Role = "limesurvey-alb"
  }
}

###############################################################################
# ACM certificate, DNS validation (mirrors osticket-alb).
#
# The zone is external, so Terraform cannot create the validation record; it is
# emitted via the acm_validation_records output for the DNS admin to add once.
# Deliberately no aws_acm_certificate_validation resource - it would block the
# apply waiting on a record Terraform does not control.
#
# for_each on a single-element set keyed by cert_request_serial: an ACM request
# not validated within 72 hours goes VALIDATION_TIMED_OUT (terminal) and shows
# no plan diff. Bumping cert_request_serial changes the resource address and
# forces a fresh request. See osticket-alb/main.tf for the full rationale.
###############################################################################
resource "aws_acm_certificate" "limesurvey" {
  for_each = toset([tostring(var.cert_request_serial)])

  domain_name       = var.limesurvey_host
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Role = "limesurvey-alb-cert"
  }
}

locals {
  limesurvey_cert = aws_acm_certificate.limesurvey[tostring(var.cert_request_serial)]
}

###############################################################################
# Target attachment. availability_zone = "all" is required for an IP target
# outside the ALB's own VPC (shared-prod via TGW).
###############################################################################

resource "aws_lb_target_group_attachment" "limesurvey" {
  target_group_arn  = module.alb.target_group_arn
  target_id         = var.backend_private_ip
  port              = var.backend_port
  availability_zone = "all"
}

###############################################################################
# Outputs
###############################################################################

output "alb_dns_name" {
  description = "ALB DNS name — hit LimeSurvey here over HTTP today (http://<alb_dns_name>). Point the real hostname (CNAME) here once the domain + cert are set up."
  value       = module.alb.alb_dns_name
}

output "alb_zone_id" {
  description = "ALB hosted zone ID (for alias records if the zone moves to Route53)."
  value       = module.alb.alb_zone_id
}

output "alb_arn" {
  description = "ALB ARN."
  value       = module.alb.alb_arn
}

output "target_group_arn" {
  description = "Target group ARN (the icc-limesurvey box is registered here)."
  value       = module.alb.target_group_arn
}

output "certificate_arn" {
  description = "ACM cert ARN. Set enable_https = true once it is ISSUED."
  value       = local.limesurvey_cert.arn
}

output "acm_validation_records" {
  description = <<-EOT
    DNS validation record to add to the external DNS as a CNAME (name -> value).
    Once added the cert moves to ISSUED; then set enable_https = true and
    re-apply.
  EOT
  value = {
    for dvo in local.limesurvey_cert.domain_validation_options :
    dvo.domain_name => {
      name  = dvo.resource_record_name
      type  = dvo.resource_record_type
      value = dvo.resource_record_value
    }
  }
}
