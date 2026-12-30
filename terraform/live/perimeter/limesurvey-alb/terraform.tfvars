###############################################################################
# LimeSurvey ALB (Perimeter). Endpoint for the icc-limesurvey box in shared-prod.
#
# INTERIM: HTTP-only (enable_https=false, no cert). LimeSurvey is reachable at
# the ALB's own AWS DNS name (alb_dns_name output) — no domain needed yet. When
# the domain is ready, add an ACM cert + flip enable_https (mirror osticket-alb).
###############################################################################

account_name = "Perimeter"
account_id   = "713939170920"
stack_name   = "limesurvey-alb"
region       = "us-east-2"

# Same ingress VPC + public subnets as osticket-alb / crm-alb.
ingress_vpc_id = "vpc-0f8cbc901a195b148"
public_subnet_ids = [
  "subnet-0e4b51e5c27c3ffbf",
  "subnet-079c23a68151cc828",
]

# The icc-limesurvey box in shared-prod (over TGW), pinned by
# terraform/live/production/icc-limesurvey.
backend_private_ip = "10.12.1.83"
backend_port       = 80

# LimeSurvey's / usually 200s or 302s.
health_check_path    = "/"
health_check_matcher = "200,301,302"

# Stage 1: HTTP-only, ACM cert for limesurvey_host created PENDING. Publish the
# acm_validation_records CNAME at the DNS provider; once the cert is ISSUED, set
# this to true (stage 2). See the SG rule limit note in main.tf before flipping.
enable_https = false

# allowed_source_cidrs defaults to the partner allowlist in variables.tf
# (carried from the source webserver SG's :443 rule). Override here to change it.

# Hostname requested by the client. Lowercase on purpose (ACM normalises the
# domain; mixed case causes a perpetual diff on acm_validation_records).
limesurvey_host     = "lime.insightgrouppr.com"
cert_request_serial = 1

# Step 1 of 2: false. Set true (with enable_https = true) in step 2, after the
# module-managed :80 rules are destroyed and the ACM cert is ISSUED.
open_https_ingress = false
