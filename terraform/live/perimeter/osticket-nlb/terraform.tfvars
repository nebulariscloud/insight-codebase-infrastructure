###############################################################################
# osTicket NLB: fixed IPs in front of osticket-alb. Same VPC and public
# subnets as the ALB and the other perimeter NLBs.
###############################################################################
account_name = "Perimeter"
account_id   = "713939170920"
stack_name   = "osticket-nlb"
region       = "us-east-2"

ingress_vpc_id   = "vpc-0f8cbc901a195b148"
ingress_vpc_cidr = "10.0.0.0/20"
public_subnet_ids = [
  "subnet-0e4b51e5c27c3ffbf",
  "subnet-079c23a68151cc828",
]

osticket_alb_name = "osticket-alb"

listener_ports = [80, 443]

# Same exposure as the ALB today (public ticket portal). The ALB's WAF still
# filters every request. Tighten here and on the ALB if it should be partners-only.
allowed_source_cidrs = ["0.0.0.0/0"]
