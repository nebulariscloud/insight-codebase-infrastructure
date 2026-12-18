###############################################################################
# WS Aheeva FTPS NLB. Same VPC and public subnets as the sftp NLB leaves.
###############################################################################
account_name = "Perimeter"
account_id   = "713939170920"
stack_name   = "ws-aheeva-ftps-nlb"
region       = "us-east-2"

ingress_vpc_id = "vpc-0f8cbc901a195b148"
public_subnet_ids = [
  "subnet-0e4b51e5c27c3ffbf",
  "subnet-079c23a68151cc828",
]

# Pinned in the production/ws-aheeva leaf.
ftps_server_private_ip = "10.12.1.66"

# Must match IIS on WS Aheeva (ftp site *:990, firewallSupport 40000-40019)
# and the production/ws-aheeva instance SG.
ftps_control_port = 990
ftps_passive_from = 40000
ftps_passive_to   = 40019

# The 8 FTPS client IPs carried over from the source WS Aheeva SG (990 and the
# passive range). See production/ws-aheeva/README.md "Source security group".
allowed_source_cidrs = [
  "64.89.2.20/32",      # Insight WNet
  "64.89.2.21/32",      # QNAP217
  "154.64.223.34/32",   # Insight FiberX
  "24.139.143.242/32",  # Insight Liberty
  "162.246.173.122/32", # HCS
  "20.75.27.51/32",     # Accepta PY
  "104.209.183.94/32",  # Accepta PY
  "97.102.155.98/32",   # Gonzalo
]
