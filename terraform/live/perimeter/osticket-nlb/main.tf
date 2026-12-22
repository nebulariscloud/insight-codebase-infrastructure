###############################################################################
# osTicket NLB (Perimeter ingress) - fixed public IPs in front of osticket-alb
#
# An ALB cannot hold Elastic IPs and its public IPs change over time, so
# partners cannot allowlist it. This NLB sits in front of the existing
# osticket-alb (ALB-as-target, same pattern as wazuh-nlb :443):
#
#   client -> NLB :80/:443 (stable IPs) -> osticket-alb (WAF + TLS) -> osTicket
#
# The ALB keeps doing all the work (WAF, HTTPS, HTTP->HTTPS redirect). This
# stack does NOT manage the ALB; it looks it up by name.
#
# Static IPs: no EIPs (SCP denies ec2:AllocateAddress). The AWS-managed per-AZ
# IPs are stable for the life of the NLB (deletion protection on) and are
# exported as nlb_public_ips.
#
# DNS: point osticket.insightgrouppr.com at the NLB (A records to
# nlb_public_ips, or CNAME to nlb_dns_name) instead of the ALB.
###############################################################################

data "aws_lb" "osticket_alb" {
  name = var.osticket_alb_name
}

###############################################################################
# Security group on the NLB
###############################################################################
resource "aws_security_group" "nlb" {
  name        = "${var.stack_name}-sg"
  description = "Security group for the osTicket NLB - inbound 80/443 to osticket-alb"
  vpc_id      = var.ingress_vpc_id

  tags = { Name = "${var.stack_name}-sg" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "web" {
  for_each = {
    for pair in setproduct(var.listener_ports, var.allowed_source_cidrs) :
    "${pair[0]}-${pair[1]}" => { port = pair[0], cidr = pair[1] }
  }

  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = each.value.cidr
  from_port         = each.value.port
  to_port           = each.value.port
  ip_protocol       = "tcp"
  description       = "osTicket ${each.value.port} from ${each.value.cidr}"
}

resource "aws_vpc_security_group_egress_rule" "to_alb" {
  for_each = toset([for p in var.listener_ports : tostring(p)])

  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = var.ingress_vpc_cidr
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)
  ip_protocol       = "tcp"
  description       = "To osticket-alb ${each.key}"
}

###############################################################################
# NLB
###############################################################################
module "nlb" {
  source = "../../../modules/nlb"

  name       = var.stack_name
  vpc_id     = var.ingress_vpc_id
  subnet_ids = var.public_subnet_ids

  # SCP-blocked. NLB still gets stable AWS-managed IPs per AZ.
  allocate_eips = false

  # Same VPC and AZs as the ALB; each NLB node forwards to the ALB.
  cross_zone_load_balancing = false

  deletion_protection = true

  security_group_ids = [aws_security_group.nlb.id]
}

###############################################################################
# One ALB-type target group + listener per port. An ALB target group's port
# must match a listener on the ALB, so 80 and 443 each get their own.
###############################################################################
resource "aws_lb_target_group" "to_alb" {
  for_each = toset([for p in var.listener_ports : tostring(p)])

  name        = "${var.stack_name}-alb-${each.key}"
  target_type = "alb"
  port        = tonumber(each.key)
  protocol    = "TCP"
  vpc_id      = var.ingress_vpc_id

  # 200-499: the ALB redirects (301) on 80 and may 302 to the login page.
  health_check {
    enabled             = true
    protocol            = each.key == "443" ? "HTTPS" : "HTTP"
    port                = each.key
    path                = "/"
    matcher             = "200-499"
    interval            = 30
    timeout             = 10
    healthy_threshold   = 3
    unhealthy_threshold = 3
  }

  tags = { Name = "${var.stack_name}-alb-${each.key}" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_target_group_attachment" "to_alb" {
  for_each = aws_lb_target_group.to_alb

  target_group_arn = each.value.arn
  target_id        = data.aws_lb.osticket_alb.arn
  port             = tonumber(each.key)
}

resource "aws_lb_listener" "web" {
  for_each = aws_lb_target_group.to_alb

  load_balancer_arn = module.nlb.nlb_arn
  port              = tonumber(each.key)
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = each.value.arn
  }
}

###############################################################################
# The AWS-managed public IPs the NLB picked (one per AZ).
###############################################################################
data "aws_network_interface" "nlb_eni" {
  count = length(var.public_subnet_ids)

  filter {
    name   = "description"
    values = ["ELB net/${var.stack_name}/*"]
  }
  filter {
    name   = "subnet-id"
    values = [var.public_subnet_ids[count.index]]
  }

  depends_on = [module.nlb]
}

###############################################################################
# Outputs
###############################################################################
output "nlb_dns_name" {
  description = "DNS name of the NLB. CNAME osticket.insightgrouppr.com here, or use nlb_public_ips as A records."
  value       = module.nlb.nlb_dns_name
}

output "nlb_arn" {
  description = "NLB ARN."
  value       = module.nlb.nlb_arn
}

output "nlb_public_ips" {
  description = "Per-AZ public IPs of the NLB. Stable for the life of the NLB; give these to partners to allowlist."
  value = sort([
    for eni in data.aws_network_interface.nlb_eni :
    eni.association[0].public_ip
    if length(eni.association) > 0 && eni.association[0].public_ip != ""
  ])
}
