###############################################################################
# WS Aheeva FTPS NLB (Perimeter ingress)
#
# Internet-facing NLB fronting WS Aheeva (Windows, IIS FTP) which lives
# privately in shared-prod. Clients drop daily files over implicit FTPS:
# control on 990 + a passive data range. Same pattern as the sftp NLBs:
# raw TCP, IP target across the perimeter <-> shared-prod TGW, SNAT on.
#
# FTP passive mode needs one listener + target group per passive port: an NLB
# listener takes a single port and forwards to the same port on the target.
#
# Static IPs: no EIPs (SCP denies ec2:AllocateAddress). The AWS-managed per-AZ
# IPs are stable for the life of the NLB and exported as nlb_public_ips.
#
# IIS must advertise ONE of those IPs in PASV replies (externalIp4Address).
# Clients must connect the control channel to that same IP, not the DNS name:
# IIS checks that the data connection comes from the same address as the
# control connection, and with SNAT each NLB node has its own source IP. Both
# channels through the same node keeps that check passing.
###############################################################################

locals {
  passive_ports = range(var.ftps_passive_from, var.ftps_passive_to + 1)
  # Every port the NLB forwards: control first, then each passive port.
  ports = concat([var.ftps_control_port], local.passive_ports)
}

###############################################################################
# Security group on the NLB (the client allowlist)
###############################################################################
resource "aws_security_group" "nlb" {
  name        = "${var.stack_name}-sg"
  description = "Security group for the WS Aheeva FTPS NLB"
  vpc_id      = var.ingress_vpc_id

  tags = { Name = "${var.stack_name}-sg" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "control" {
  for_each          = toset(var.allowed_source_cidrs)
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = each.value
  from_port         = var.ftps_control_port
  to_port           = var.ftps_control_port
  ip_protocol       = "tcp"
  description       = "FTPS control from ${each.value}"
}

resource "aws_vpc_security_group_ingress_rule" "passive" {
  for_each          = toset(var.allowed_source_cidrs)
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = each.value
  from_port         = var.ftps_passive_from
  to_port           = var.ftps_passive_to
  ip_protocol       = "tcp"
  description       = "FTPS passive from ${each.value}"
}

resource "aws_vpc_security_group_egress_rule" "to_control" {
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = "${var.ftps_server_private_ip}/32"
  from_port         = var.ftps_control_port
  to_port           = var.ftps_control_port
  ip_protocol       = "tcp"
  description       = "To WS Aheeva FTPS control"
}

resource "aws_vpc_security_group_egress_rule" "to_passive" {
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = "${var.ftps_server_private_ip}/32"
  from_port         = var.ftps_passive_from
  to_port           = var.ftps_passive_to
  ip_protocol       = "tcp"
  description       = "To WS Aheeva FTPS passive"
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

  # Off, as in the sftp NLBs. Each NLB node forwards to the single IP target
  # regardless (availability_zone = "all").
  cross_zone_load_balancing = false

  deletion_protection = true

  security_group_ids = [aws_security_group.nlb.id]
}

###############################################################################
# One target group + listener per port
###############################################################################
resource "aws_lb_target_group" "ftps" {
  for_each = toset([for p in local.ports : tostring(p)])

  # NLB target group names max 32 chars: "ws-aheeva-ftps-40019" fits.
  name        = "ws-aheeva-ftps-${each.key}"
  target_type = "ip"
  port        = tonumber(each.key)
  protocol    = "TCP"
  vpc_id      = var.ingress_vpc_id

  # Off for the same return-path reason as the sftp NLBs: with SNAT the reply
  # stays perimeter <-> shared-prod over the TGW instead of leaving via the
  # server's default route.
  preserve_client_ip = "false"

  # Passive ports only listen while a transfer is open, so every target group
  # health-checks the control port. Health is "is the FTP service up".
  health_check {
    enabled             = true
    protocol            = "TCP"
    port                = tostring(var.ftps_control_port)
    interval            = 30
    healthy_threshold   = 3
    unhealthy_threshold = 3
  }

  tags = { Name = "ws-aheeva-ftps-${each.key}" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_target_group_attachment" "ftps" {
  for_each = aws_lb_target_group.ftps

  target_group_arn  = each.value.arn
  target_id         = var.ftps_server_private_ip
  port              = tonumber(each.key)
  availability_zone = "all"
}

resource "aws_lb_listener" "ftps" {
  for_each = aws_lb_target_group.ftps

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
  description = "DNS name of the NLB. Clients should use one IP (see nlb_public_ips), not this name."
  value       = module.nlb.nlb_dns_name
}

output "nlb_arn" {
  description = "NLB ARN."
  value       = module.nlb.nlb_arn
}

output "nlb_public_ips" {
  description = <<-EOT
    Per-AZ public IPs of the NLB. Stable for the life of the NLB. Pick ONE for
    IIS externalIp4Address and give clients that same IP to connect to. Clients
    should allowlist both for their outbound traffic.
  EOT
  value = sort([
    for eni in data.aws_network_interface.nlb_eni :
    eni.association[0].public_ip
    if length(eni.association) > 0 && eni.association[0].public_ip != ""
  ])
}
