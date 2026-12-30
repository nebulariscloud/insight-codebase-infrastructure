###############################################################################
# Security group
###############################################################################

resource "aws_security_group" "alb" {
  name        = "${var.name}-sg"
  description = "Security group for ALB ${var.name}"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, { Name = "${var.name}-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

# Gated on open_http_ingress (default true, so a no-op for every existing
# caller). Set false on an HTTPS-only ALB with a large allowlist to stay under
# the 60-rules-per-SG limit; the :80 listener still exists but is unreachable.
resource "aws_vpc_security_group_ingress_rule" "http" {
  for_each          = var.open_http_ingress ? toset(var.ingress_cidrs) : toset([])
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
  description       = "HTTP from ${each.value}"
}

# The :443 ingress rules are gated on open_https_ingress (default true, so this
# is a no-op for every existing caller). Set it false on an HTTP-only ALB with a
# large ingress_cidrs allowlist: opening both 80 and 443 for N CIDRs is 2N SG
# rules and can blow past the 60-rules-per-SG limit
# (RulesPerSecurityGroupLimitExceeded). With no HTTPS listener yet, the :443
# rules serve no traffic anyway. Flip back to true when a cert is added.
resource "aws_vpc_security_group_ingress_rule" "https" {
  for_each          = var.open_https_ingress ? toset(var.ingress_cidrs) : toset([])
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
  description       = "HTTPS from ${each.value}"
}

resource "aws_vpc_security_group_egress_rule" "to_targets" {
  for_each          = toset(var.egress_cidrs)
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = each.value
  from_port         = var.target_port
  to_port           = var.target_port
  ip_protocol       = "tcp"
  description       = "To backend targets ${each.value}:${var.target_port}"
}

###############################################################################
# Load balancer
###############################################################################

resource "aws_lb" "this" {
  name               = var.name
  internal           = var.scheme == "internal"
  load_balancer_type = "application"
  ip_address_type    = "ipv4"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.subnet_ids

  drop_invalid_header_fields       = var.drop_invalid_header_fields
  enable_cross_zone_load_balancing = var.cross_zone_load_balancing
  enable_deletion_protection       = var.deletion_protection
  desync_mitigation_mode           = var.desync_mitigation_mode
  idle_timeout                     = var.idle_timeout

  dynamic "access_logs" {
    for_each = var.access_logs_bucket == "" ? [] : [1]
    content {
      bucket  = var.access_logs_bucket
      prefix  = var.access_logs_prefix
      enabled = true
    }
  }

  tags = merge(var.tags, { Name = var.name })
}

###############################################################################
# Target group
###############################################################################

resource "aws_lb_target_group" "this" {
  name        = "${var.name}-tg"
  port        = var.target_port
  protocol    = var.target_protocol
  vpc_id      = var.vpc_id
  target_type = var.target_type

  deregistration_delay = var.deregistration_delay

  health_check {
    enabled             = true
    protocol            = var.target_protocol
    path                = var.health_check_path
    matcher             = var.health_check_matcher
    interval            = var.health_check_interval
    timeout             = var.health_check_timeout
    healthy_threshold   = var.healthy_threshold
    unhealthy_threshold = var.unhealthy_threshold
  }

  tags = merge(var.tags, { Name = "${var.name}-tg" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_target_group_attachment" "this" {
  for_each         = toset(var.target_ids)
  target_group_arn = aws_lb_target_group.this.arn
  target_id        = each.value
  port             = var.target_port
}

###############################################################################
# Listeners
###############################################################################

# HTTP: redirects to HTTPS when a cert is present, otherwise forwards.
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = var.certificate_arn == "" ? [1] : []
    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.this.arn
    }
  }

  dynamic "default_action" {
    for_each = var.certificate_arn == "" ? [] : [1]
    content {
      type = "redirect"
      redirect {
        protocol    = "HTTPS"
        port        = "443"
        status_code = "HTTP_301"
      }
    }
  }

  tags = var.tags
}

resource "aws_lb_listener" "https" {
  count             = var.certificate_arn == "" ? 0 : 1
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  tags = var.tags
}

###############################################################################
# Optional WAF association
#
# count is driven by var.enable_waf (a plain bool, always known at plan time)
# and NOT by inspecting var.waf_web_acl_arn.
#
# WHY: the original version used `count = var.waf_web_acl_arn == "" ? 0 : 1`.
# That works only when the ARN comes from tfvars. The moment a caller wires it
# to a Web ACL created in the same apply — the documented pattern in
# live/_template/main.tf, `waf_web_acl_arn = module.waf.web_acl_arn` — the ARN
# is unknown at plan time and Terraform cannot evaluate count:
#
#   Error: Invalid count argument
#   The "count" value depends on resource attributes that cannot be determined
#   until apply, so Terraform cannot predict how many instances will be created.
#
# That broke the plan for crm-alb and osticket-alb in PR #60 (2026-08-10).
# A bool separates "should this exist" (known now) from "what is its value"
# (resolved at apply), which is the standard shape for this.
###############################################################################

resource "aws_wafv2_web_acl_association" "this" {
  count        = var.enable_waf ? 1 : 0
  resource_arn = aws_lb.this.arn
  web_acl_arn  = var.waf_web_acl_arn

  lifecycle {
    # Catches enable_waf = true with no ARN supplied. Deferred to apply when the
    # ARN is unknown at plan time, which is the normal case.
    precondition {
      condition     = var.waf_web_acl_arn != ""
      error_message = "enable_waf is true but waf_web_acl_arn is empty. Pass the Web ACL ARN, e.g. waf_web_acl_arn = module.waf.web_acl_arn."
    }
  }
}
